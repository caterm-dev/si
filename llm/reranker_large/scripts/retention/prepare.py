"""Freeze all catalog batches, a base model and independent old-score pools."""
import json
from pathlib import Path
import random
import shutil
import subprocess
import tempfile
import tomllib

from llm.pinyin_to_text.common import file_hash, fingerprint, read_json, read_jsonl, write_json, write_jsonl
from llm.reranker_large.data import Pools, checked_file, manifest_at
from llm.reranker_large.settings import code_files
from llm.reranker_large.scripts.distillation_data import unescape
from .catalog import load, SPLITS
from .runtime import REPO, NativeScores, load_model, measure, ranked, texts


class NativePools:
    def __init__(self, binary, config, lexicon, grams, contextual):
        args = [str(binary), '--config', str(config), 'candidates', str(lexicon),
                '--grams', str(grams), '--pinyin-correction', 'on', '--output-format', 'model-tsv']
        args += ['--request-format', 'context-tsv'] if contextual else ['--preceding', '']
        self.child = subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        self.contextual = contextual

    def query(self, row):
        p = self.child
        p.stdin.write(row['input'] + ('\t' + row['context'] if self.contextual else '') + '\n')
        p.stdin.flush()
        header = p.stdout.readline().rstrip('\n').split('\t', 1)
        if header[0] != 'context':
            raise RuntimeError('Native candidate exporter exited')
        candidates, bases, mask, adjusted = [], [], [], []
        while True:
            line = p.stdout.readline()
            if not line:
                raise RuntimeError('Native candidate exporter exited')
            if line == '\n':
                break
            selected, adjust, base, language, _, _, _, text = line.rstrip('\n').split('\t', 7)
            candidates.append(dict(text=unescape(text), language=language))
            bases.append(float(base)); mask.append(selected == '1'); adjusted.append(adjust == '1')
        return dict(row, field_context=row['context'], context=unescape(header[1]),
                    observed_text=row['target'], candidates=candidates, base_scores_bits=bases,
                    model_mask=mask, model_adjustment_mask=adjusted)

    def close(self):
        self.child.stdin.close(); self.child.stdout.close()
        if self.child.wait(timeout=30):
            raise RuntimeError('Native candidate exporter failed')


def settings_from(config):
    values = tomllib.loads(Path(config).read_text())['local_model_ranking']
    return dict(context_tokens=values['model_context_token_limit'], candidate_tokens=values['model_candidate_token_limit'],
                weight=values['model_score_weight'], context_gap_bits=values['model_score_gap_limit_bits'],
                bos_gap_bits=values['model_sentence_reward_cap_bits'], english_gap_bits=values.get('model_english_score_gap_limit_bits',4))


def verify(directory):
    directory = Path(directory)
    manifest = read_json(directory / 'manifest.json')
    if manifest.get('kind') != 'si-cumulative-retention-v1' or fingerprint({k:v for k,v in manifest.items() if k != 'dataset_id'}) != manifest['dataset_id']:
        raise ValueError('Invalid frozen retention dataset identity')
    for name, expected in manifest['files'].items():
        relative = Path(name)
        if relative.is_absolute() or '..' in relative.parts or file_hash(directory / relative) != expected:
            raise ValueError('Frozen dataset/runtime changed: ' + name)
    return manifest


def runtime_sources():
    source_root = Path(__file__).resolve().parent
    paths=[*code_files(),*source_root.glob('*.py'),source_root/'native.rs',
           REPO/'llm/__init__.py',REPO/'llm/reranker_large/scripts/distillation_data.py']
    if (REPO/'corpus/__init__.py').exists():paths.append(REPO/'corpus/__init__.py')
    return sorted(set(paths))


def training_steps(configuration, count):
    """Scale the frozen schedule to cover every authored row each epoch."""
    epochs = configuration.get('new_epochs', 3)
    if type(epochs) is not int or epochs <= 0:
        raise ValueError('new_epochs must be a positive integer')
    return max(configuration['steps'], epochs * ((count + configuration['new_batch'] - 1) // configuration['new_batch']))


def prepare(catalog, base, old_pools, config, output, engine_config=None, binary=None):
    output = Path(output).resolve()
    if output.exists():
        raise FileExistsError('Prepare into a fresh directory; existing datasets are immutable')
    spec, additions = load(catalog)
    configuration = read_json(config)
    if configuration.get('schema_version')!=1 or type(configuration.get('seed')) is not int:
        raise ValueError('Expected schema-1 configuration and integer seed')
    for key in ('steps','warmup','check_every','top_layers','new_batch','old_batch','old_train_pools','old_validation_pools'):
        if type(configuration.get(key)) is not int or configuration[key] <= 0:
            raise ValueError('Positive integer required: ' + key)
    if configuration['warmup'] >= configuration['steps']:
        raise ValueError('Warmup must be shorter than the frozen schedule')
    for key in ('learning_rate','new_rank_weight','old_gap_weight','old_order_weight','margin_bits','hard_sampling_weight','huber_beta_bits','gap_drift_limit_bits'):
        import math
        value=configuration.get(key)
        if type(value) not in (int,float) or not math.isfinite(value) or value <= 0:
            raise ValueError('Positive finite setting required: ' + key)
    if type(configuration.get('old_flip_budget')) is not int or configuration['old_flip_budget'] < 0:
        raise ValueError('Old flip budget must be a nonnegative integer')
    configuration['steps'] = training_steps(configuration, spec['counts']['train'])
    engine_config = Path(engine_config or REPO / 'config/si.conf').resolve()
    binary = Path(binary or REPO / 'target/release/si-cli').resolve()
    source_root = Path(__file__).resolve().parent
    subprocess.run(['cargo','build','--release','--locked','-p','si-engine','-p','si-neural','-p','si-cli'], cwd=REPO, check=True)
    model, tokenizer, model_metadata = load_model(base)
    del model
    pool_manifest = manifest_at(old_pools, 'si-student-pools')
    for split in SPLITS:
        for suffix in ('jsonl','index.bin'):
            checked_file(old_pools, pool_manifest, f'{split}.{suffix}')
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent, prefix='.retention-') as temporary:
        staged = Path(temporary) / 'data'; staged.mkdir()
        shutil.copytree(base, staged / 'base')
        write_json(staged / 'config.json', configuration)
        write_json(staged / 'catalog.json', spec)
        write_jsonl(staged / 'authored-sources.jsonl', additions)
        (staged / 'bin').mkdir()
        subprocess.run(['rustc','--edition=2024',str(source_root/'native.rs'),
            '--extern',f'si_neural={REPO}/target/release/libsi_neural.rlib',
            '--extern',f'si_engine={REPO}/target/release/libsi_engine.rlib',
            '-L',f'dependency={REPO}/target/release/deps','-C','opt-level=3','-o',str(staged/'bin/scorer')],check=True)
        settings = settings_from(engine_config)
        if settings['context_tokens']+settings['candidate_tokens']>model_metadata['model']['context']:
            raise ValueError('Training token budgets must fit the base model window')
        native = {flag:NativePools(binary,engine_config,REPO/'Data/Engine/main.silex',REPO/'Data/Engine/words.sigram',flag) for flag in [False,True]}
        new_rows=[]
        try:
            for row in additions:
                result=native[bool(row['context'])].query(row)
                selected=texts(result,tokenizer,settings)
                if row['split']=='train' and not any(c['text']==row['target'] and c['language']==row['language'] and flag
                    for c,flag in zip(result['candidates'],result['model_mask'],strict=True)):
                    raise ValueError('Training target is absent from the native model pool: '+row['id'])
                if row['split']=='train' and not selected:
                    raise ValueError('Training candidate pool exceeds model limits: '+row['id'])
                new_rows.append(result)
        finally:
            for child in native.values():child.close()
        for split in SPLITS:
            rows=[r for r in new_rows if r['split']==split]
            if not rows:raise ValueError('Catalog needs explicit examples in each split')
            write_jsonl(staged/f'{split}.jsonl',rows)
        forbidden={r['target'] for r in additions}
        queries={r['input'] for r in additions}
        old_rows={};scorer=NativeScores(staged/'bin/scorer',staged/'base',settings)
        try:
            for split in SPLITS:
                source=Pools(old_pools,pool_manifest,split)
                order=list(range(len(source)));random.Random(configuration['seed']+SPLITS.index(split)).shuffle(order)
                limit=configuration['old_train_pools'] if split=='train' else configuration['old_validation_pools']
                rows=[]
                for index in order:
                    row=source[index]
                    if row['input'] in queries or any(t in row['context']+''.join(c['text'] for c in row['candidates']) for t in forbidden):continue
                    if any(c in value for value in [row['context'],*(c['text'] for c in row['candidates'])] for c in '\t\r\n'):continue
                    selected=texts(row,tokenizer,settings)
                    if not selected:continue
                    if split!='test':
                        values=scorer.query(row['context'],selected)
                        if values is None:continue
                        raw,final=ranked(row,selected,values,settings)
                        row=dict(row,baseline_scores=dict(zip(selected,values)),baseline_raw_first=raw[0],baseline_final_first=list(final))
                    rows.append(row)
                    if split!='test' and len(rows)>=limit:break
                if split!='test' and len(rows)<limit:raise ValueError('Insufficient non-overlapping old pools for '+split)
                old_rows[split]=rows
                write_jsonl(staged/f'old-{split}.jsonl',rows)
        finally:scorer.close()
        for a in SPLITS:
            for b in SPLITS:
                if a!=b and {r['document_id'] for r in old_rows[a]} & {r['document_id'] for r in old_rows[b]}:
                    raise ValueError('Old source documents cross splits')
        for path in runtime_sources():
            destination=staged/'runtime'/path.relative_to(REPO)
            destination.parent.mkdir(parents=True,exist_ok=True);shutil.copyfile(path,destination)
        body=dict(kind='si-cumulative-retention-v1',schema_version=1,settings=settings,
                  catalog_identity=spec['dataset_id'],batches=spec['batches'],
                  old_pool_dataset_id=pool_manifest['dataset_id'],test_scored_during_preparation=False,
                  counts={s:sum(r['split']==s for r in additions) for s in SPLITS},
                  old_counts={s:len(old_rows[s]) for s in SPLITS},
                  resources={p.name:file_hash(p) for p in [engine_config,binary,REPO/'Data/Engine/main.silex',REPO/'Data/Engine/words.sigram']},
                  files={str(p.relative_to(staged)):file_hash(p) for p in sorted(staged.rglob('*')) if p.is_file()})
        write_json(staged/'manifest.json',dict(body,dataset_id=fingerprint(body)))
        staged.rename(output)
    return verify(output)
