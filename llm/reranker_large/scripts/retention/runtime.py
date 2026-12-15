"""Model initialization, native scoring and score-preservation measurements."""
import json
import math
from pathlib import Path
import subprocess

import numpy as np
import torch

from llm.pinyin_to_text.common import file_hash, read_json, write_json
from llm.reranker_small.model import CharacterLM
from llm.reranker_small.tokenizer import Tokenizer
from llm.reranker_large.app_scoring import forward_app_sequences

REPO = Path(__file__).resolve().parents[4]


def load_model(bundle):
    bundle = Path(bundle)
    manifest = read_json(bundle / 'manifest.json')
    for name, expected in manifest['files'].items():
        relative = Path(name)
        if relative.is_absolute() or '..' in relative.parts or file_hash(bundle / relative) != expected:
            raise ValueError('Model resource checksum differs: ' + name)
    metadata = read_json(bundle / 'model.json')
    tokenizer = Tokenizer(metadata['model']['vocab_size'], metadata['characters'])
    model = CharacterLM(metadata['model'], tokenizer.active_ids)
    half = metadata.get('weight_format', 'f32') == 'f16'
    values = np.fromfile(bundle / ('weights.f16' if half else 'weights.f32'), dtype='<f2' if half else '<f4')
    if not np.isfinite(values).all():
        raise ValueError('Base model has nonfinite weights')
    state, offset = {}, 0
    for name, shape in sorted(metadata['tensors'].items()):
        count = math.prod(shape)
        state[name] = torch.from_numpy(values[offset:offset + count].astype('float32').reshape(shape).copy())
        offset += count
    if offset != len(values):
        raise ValueError('Base weight size differs from tensor layout')
    state['output.weight'] = state['embedding.weight']
    model.load_state_dict(state)
    return model.eval(), tokenizer, metadata


def texts(row, tokenizer, settings):
    selected = list(dict.fromkeys(c['text'] for c, flag in zip(row['candidates'], row['model_mask'], strict=True) if flag))
    if len(selected) < 2 or any(len(tokenizer.encode(t)) - 2 > settings['candidate_tokens'] for t in selected):
        return []
    return selected


def score(model, tokenizer, row, device, settings):
    selected, logp, _ = forward_app_sequences(model, tokenizer, row, device, settings)
    return logp / math.log(2), selected


class NativeScores:
    def __init__(self, binary, bundle, settings):
        self.child = subprocess.Popen([str(binary), str(bundle), str(settings['context_tokens']),
                                       str(settings['candidate_tokens'])],
                                      stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)

    def query(self, context, candidates):
        if any(c in value for value in [context, *candidates] for c in '\t\r\n'):
            raise ValueError('Native score requests must be single-line TSV')
        self.child.stdin.write(context + '\t' + '\t'.join(candidates) + '\n')
        self.child.stdin.flush()
        line = self.child.stdout.readline().strip()
        if line == 'abstained':
            return None
        if not line:
            raise RuntimeError('Native scorer exited')
        values = list(map(float, line.split('\t')))
        if len(values) != len(candidates) or not all(math.isfinite(v) for v in values):
            raise ValueError('Invalid native scores')
        return values

    def close(self):
        self.child.stdin.close()
        self.child.stdout.close()
        if self.child.wait(timeout=30):
            raise RuntimeError('Native scorer failed')


def ranked(row, selected, values, settings):
    raw = dict(zip(selected, values, strict=True))
    order = sorted(raw, key=lambda t: (-raw[t], t))
    cap = settings['context_gap_bits'] if row['context'] else settings['bos_gap_bits']
    bonus = {t: settings['weight'] * max(v - max(raw.values()), -cap) for t, v in raw.items()} if raw else {}
    worst = min(bonus.values(), default=0.)
    languages = {'zh-Hans': 0, 'en': 1, 'mixed': 2}
    full = []
    for c, base, adjusted in zip(row['candidates'], row['base_scores_bits'], row['model_adjustment_mask'], strict=True):
        adjustment = bonus.get(c['text'], worst) if adjusted else 0.
        if c['language'] == 'en':
            adjustment = max(adjustment, -settings['weight'] * settings['english_gap_bits'])
        full.append((base + adjustment, languages[c['language']], c['text'], c['language']))
    full.sort(key=lambda v: (-v[0], v[1], v[2]))
    return order, (full[0][2], full[0][3]) if full else None


def measure(binary, bundle, rows, tokenizer, settings, retention=False):
    client = NativeScores(binary, bundle, settings)
    details = []
    try:
        for row in rows:
            selected = texts(row, tokenizer, settings)
            values = client.query(row['context'], selected) if selected else None
            selected, values = (selected, values) if values is not None else ([], [])
            order, final = ranked(row, selected, values, settings)
            raw = dict(zip(selected, values))
            detail = dict(id=row['id'], raw_first=order[0] if order else None, final_first=final, scores=raw)
            if retention:
                reference = row['baseline_raw_first']
                if reference not in raw:
                    raise ValueError('Previously scored retention pool became unscorable')
                deltas = [abs((raw[t] - raw[reference]) - (row['baseline_scores'][t] - row['baseline_scores'][reference]))
                          for t in selected if t != reference]
                detail.update(raw_flipped=detail['raw_first'] != reference,
                              final_flipped=list(final) != row['baseline_final_first'],
                              gap_drift=sum(deltas) / len(deltas))
            else:
                target = (row['target'], row['language'])
                detail.update(raw_top1=detail['raw_first'] == row['target'], final_top1=final == target,
                              margin=(raw[row['target']] - max(v for t, v in raw.items() if t != row['target']))
                                     if row['target'] in raw else None)
            details.append(detail)
    finally:
        client.close()
    if retention:
        metrics = dict(rows=len(details), raw_flips=sum(d['raw_flipped'] for d in details),
                       final_flips=sum(d['final_flipped'] for d in details),
                       gap_drift=sum(d['gap_drift'] for d in details) / max(1, len(details)))
    else:
        metrics = dict(rows=len(details), raw_top1=sum(d['raw_top1'] for d in details),
                       final_top1=sum(d['final_top1'] for d in details))
    return metrics, details


def export_half(model, metadata, output):
    output = Path(output)
    output.mkdir(parents=True)
    with (output / 'weights.f16').open('wb') as stream:
        for name, shape in sorted(metadata['tensors'].items()):
            values = model.state_dict()[name].detach().cpu().numpy().astype('<f2')
            if list(values.shape) != shape or not np.isfinite(values).all():
                raise ValueError('Nonfinite or invalid exported weights')
            stream.write(values.tobytes())
    description = dict(metadata, weight_format='f16', compute_precision='fp16',
                       checkpoint_sha256=file_hash(output / 'weights.f16'))
    write_json(output / 'model.json', description)
    return output
