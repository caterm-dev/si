"""Package the explicitly promoted top-two-layer score-retention checkpoint."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import sys
import tempfile

import numpy as np
import torch

REPO = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(REPO))
from llm.export_rust import export

CHECKPOINT_SHA = '7e0de60b207a5d8c4b1e8f4cdee02193234affe2ff8909f112ff1d74ed44b2c3'
PARENT_WEIGHTS_SHA = '79a762bbe1adbe5cad3d7eae70a68ac84a78de767f6491b243e48097c0cbe0da'
PARENT_MANIFEST_SHA = 'eb1fb962694dca340515614e00bac4b4018c63f3a9368ed2cc221b1a93d35087'
SELECTED_WEIGHTS_SHA = '9fc9ac685dd3d776f3d4e418525d358035d2c058ad655b52575641cf2eab7d87'
EXPERIMENT_FILES = {
    'manifest.json': 'c32a0fa5c7a0f5c875802ab6014b9ca1cd0f361e52187630956211900526c6ab',
    'run.json': '206852c02d3c6389e9dd4813536791fed3b5b89b51ab441b203a5c927e76358b',
    'top-two-final-diagnostic.json': '06d1d40721eb84375fb15fe9b7b4ddeb0308745e8b532a74095f645198f95cc1',
    'runtime-seal.json': 'df7a7fcba9fa1feb39d4c0354e3616aa4ac0b5556387fca82d2a9763bbc62ab5',
}


def checksum(path):
    with Path(path).open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def write_json(path, value):
    Path(path).write_text(json.dumps(value, ensure_ascii=False, indent=2, allow_nan=False) + '\n')


def package(experiment, parent, output):
    experiment, parent, output = map(Path, (experiment, parent, output))
    if output.exists() or output.is_symlink():
        raise FileExistsError('Choose a fresh output directory')
    checkpoint = experiment / 'top-two-best.pt'
    if checksum(checkpoint) != CHECKPOINT_SHA:
        raise ValueError('Expected the reviewed top-two-layer step-60 checkpoint')
    for name, expected in EXPERIMENT_FILES.items():
        if checksum(experiment / name) != expected:
            raise ValueError('Experiment identity changed: ' + name)
    dataset = json.loads((experiment / 'manifest.json').read_text())
    for name, expected in dataset['files'].items():
        relative = Path(name)
        if relative.is_absolute() or '..' in relative.parts or checksum(experiment / relative) != expected:
            raise ValueError('Experiment data changed or unsafe: ' + name)
    origin = parent / 'metadata/lineage/weight-edit-v1'
    if not origin.exists():
        origin = parent
    if checksum(origin / 'manifest.json') != PARENT_MANIFEST_SHA:
        raise ValueError('Unexpected parent model manifest')
    parent_manifest = json.loads((origin / 'manifest.json').read_text())
    baseline_weights = experiment / 'initial-fp16/weights.f16'
    if checksum(baseline_weights) != PARENT_WEIGHTS_SHA:
        raise ValueError('Unexpected initialization weight bytes')
    retained_metadata = {'manifest.json', 'model.json', 'NOTICE.md', 'source-lock.json'}
    for name, expected in parent_manifest['files'].items():
        relative = Path(name)
        if relative.is_absolute() or '..' in relative.parts:
            raise ValueError('Unsafe parent resource path')
        path = baseline_weights if name == 'weights.f16' else (origin if name in retained_metadata else parent) / relative
        if checksum(path) != expected:
            raise ValueError('Parent attribution or metadata changed: ' + name)
    payload = torch.load(checkpoint, map_location='cpu', weights_only=True)
    if (payload.get('step') != 60 or payload['retention_experiment']['arm'] != 'top-two'
            or payload['source_packaged_weights_sha256'] != PARENT_WEIGHTS_SHA):
        raise ValueError('Checkpoint does not identify the selected retention arm')
    parent_model = json.loads((origin / 'model.json').read_text())
    if payload['config']['model'] != parent_model['model'] or payload['tokenizer']['characters'] != parent_model['characters']:
        raise ValueError('Architecture or tokenizer differs from the parent')
    values = np.fromfile(baseline_weights, dtype='<f2')
    offset = frozen = 0
    for name, shape in sorted(parent_model['tensors'].items()):
        count = int(np.prod(shape))
        base = values[offset:offset + count].astype('float32').reshape(shape)
        selected = payload['model'][name].numpy()
        if not name.startswith(('blocks.5.', 'blocks.6.')):
            if not np.array_equal(base, selected):
                raise ValueError('A frozen tensor changed: ' + name)
            frozen += count
        offset += count
    if offset != len(values):
        raise ValueError('Parent tensor layout does not consume its weight file')
    training = json.loads((experiment / 'run.json').read_text())
    evaluation = json.loads((experiment / 'top-two-final-diagnostic.json').read_text())
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent, prefix='.retention-package-') as temporary:
        work = Path(temporary)
        export('reranker', checkpoint, work / 'fp32')
        staged = work / 'bundle'
        staged.mkdir()
        converted = np.fromfile(work / 'fp32/weights.f32', dtype='<f4').astype('<f2')
        if not np.isfinite(converted).all():
            raise ValueError('FP16 conversion overflow')
        converted.tofile(staged / 'weights.f16')
        if checksum(staged / 'weights.f16') != SELECTED_WEIGHTS_SHA:
            raise ValueError('Export differs from the native FP16 evaluated weights')
        description = json.loads((work / 'fp32/model.json').read_text())
        description.update(weight_format='f16', compute_precision='fp16',
                           adaptation_dataset_sha256=EXPERIMENT_FILES['manifest.json'])
        write_json(staged / 'model.json', description)
        shutil.copytree(parent / 'notices', staged / 'notices')
        lineage = staged / 'metadata/lineage/weight-edit-v1'
        lineage.mkdir(parents=True)
        for name in sorted(retained_metadata):
            shutil.copyfile(origin / name, lineage / name)
        metadata = staged / 'metadata/score-retention-v1'
        metadata.mkdir(parents=True)
        write_json(metadata / 'training.json', dict(
            selected_arm='top-two', selected_step=60, updated_parameters=3548928,
            frozen_parameter_values_verified=frozen, configuration=training,
            original_runtime_sha256=json.loads((experiment / 'runtime-seal.json').read_text()),
            checkpoint_sha256=CHECKPOINT_SHA))
        write_json(metadata / 'data.json', {key: dataset[key] for key in [
            'kind', 'seed', 'old_pool_manifest_sha256', 'old_pool_source_files',
            'historical_regression_used_for_training', 'old_test_scored_during_preparation',
            'source', 'label_status', 'counts', 'exclusions', 'files']})
        metrics = {key: value for key, value in evaluation.items()
                   if key not in {'selected_for_release', 'selection_unchanged', 'note'}}
        metrics.update(role='Final alternate-arm diagnostic, reviewed before explicit user promotion',
                       independent_human_gold=False, broad_accuracy_improvement_established=False,
                       host_ui_verified=False)
        write_json(metadata / 'evaluation.json', metrics)
        sources = json.loads((origin / 'source-lock.json').read_text())
        sources['score_retention'] = dict(
            parent_weights_sha256=PARENT_WEIGHTS_SHA, checkpoint_sha256=CHECKPOINT_SHA,
            dataset_manifest_sha256=EXPERIMENT_FILES['manifest.json'],
            new_data='140 agent-authored synthetic intentions; not independent human gold',
            old_data='1024 existing attributed candidate pools plus existing train-only LM replay',
            new_teacher_inference=False, personal_history_used=False,
            metadata='metadata/score-retention-v1/data.json')
        write_json(staged / 'source-lock.json', sources)
        (staged / 'NOTICE.md').write_text(
            '# SI large character reranker\n\n'
            '15,592,320 parameters. The selected score-retention checkpoint updates only '
            'Transformer blocks 5 and 6 (zero-based), at step 60 of the December 10, 2026 experiment. '
            'Other parameter values, the tokenizer and inference policy are unchanged. '
            'Its initialization is the previous FP16 weight edit: 25% continued step 19,167 '
            'plus 75% replay step 100, with final LayerNorm scaled by 1.2.\n\n'
            'The app stores IEEE binary16 weights and uses FP16 matrix operands with FP32 outputs '
            'on Apple Silicon. See source-lock.json, metadata/ and notices/ for inherited corpus '
            'provenance, local inventory identities and Qwen2.5-0.5B Base teacher terms. '
            'The new examples are agent-authored synthetic intentions; source-specific terms '
            'continue to apply. No blanket model-weight license is assigned.\n')
        (staged / 'README.md').write_text(
            '# Selected Large ranking model\n\n'
            'The packaged 15.6M model is the score-retention top-two-layer checkpoint at step 60. '
            'It retains the seven-block, width-384 architecture, tokenizer, FP16 precision and '
            'current statistical fusion. Small remains the application default.\n\n'
            'The final native FP16 diagnostic repairs the seen `zhenjitiaoshi` example: '
            '`真机调试` leads its strongest model competitor by 0.525402 bits. '
            'The 985 historical supplied pools retain their original per-case correctness '
            '(764 first-choice hits). New authored test accuracy remains 44/48 after native '
            'conversion. Across 428 old preservation pools, two raw and two fused first choices '
            'change; mean relative-score drift is 0.043910 bits. These are limited offline '
            'measurements, not representative quality or live host verification.\n\n'
            'The experiment originally selected the full-parameter arm from validation. '
            'This alternate arm was explicitly promoted by the user after reviewing its final '
            'diagnostic; those test metrics are retrospective and were not blind promotion evidence.\n\n'
            'Recreate the inference bundle from the preserved local experiment in a fresh directory:\n\n'
            '```sh\n'
            'llm/.venv/bin/python llm/reranker_large/scripts/package_retention_fp16.py \\\n'
            '  .build/reranker-retention-20261210-v2 /tmp/SI-RerankerLarge\n'
            '```\n\n'
            'The packager verifies checkpoint/data identities, inherited attribution, frozen '
            'parameter values and the exact FP16 bytes used for the diagnostic. Generated '
            'training pools and checkpoints remain local and ignored. The parent manifest and '
            'notices are retained under `metadata/lineage/weight-edit-v1/`.\n')
        files = {str(p.relative_to(staged)): checksum(p) for p in sorted(staged.rglob('*')) if p.is_file()}
        write_json(staged / 'manifest.json', dict(
            schema_version=1, kind='si-character-lm-rust-inference', checkpoint_sha256=CHECKPOINT_SHA,
            weight_edit=parent_manifest['weight_edit'],
            score_retention=dict(arm='top-two', step=60, parent_manifest_sha256=PARENT_MANIFEST_SHA,
                                 parent_weights_sha256=PARENT_WEIGHTS_SHA,
                                 experiment_files=EXPERIMENT_FILES, selected_weights_sha256=SELECTED_WEIGHTS_SHA),
            promotion=dict(reason='Explicit user request after alternate-arm final diagnostic review',
                           original_validation_winner='full step 60', selected_for_packaging='top-two step 60',
                           broad_accuracy_improvement_established=False), files=files))
        if checksum(checkpoint) != CHECKPOINT_SHA:
            raise ValueError('Checkpoint changed during packaging')
        staged.rename(output)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('experiment', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--parent', type=Path, default=REPO / 'Data/RerankerLarge')
    args = parser.parse_args()
    package(args.experiment, args.parent, args.output)
