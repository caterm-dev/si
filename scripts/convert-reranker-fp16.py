#!/usr/bin/env python3
"""Derive a single FP16 inference bundle from a verified FP32 scorer export."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import shutil
import struct
import tempfile


def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def convert(source, output, compute_precision='fp16'):
    source, output = Path(source), Path(output)
    if output.exists() or output.is_symlink():
        raise ValueError('Choose a new output directory')
    if compute_precision not in ('fp16', 'fp32'):
        raise ValueError('Unsupported compute precision')
    manifest = json.loads((source / 'manifest.json').read_text())
    files = manifest.get('files', {})
    if not {'model.json', 'weights.f32'}.issubset(files):
        raise ValueError('Expected a verified FP32 resource manifest')
    for name, expected in files.items():
        relative = Path(name)
        if relative.is_absolute() or '..' in relative.parts or digest(source / relative) != expected:
            raise ValueError(f'Invalid source resource: {name}')
    model = json.loads((source / 'model.json').read_text())
    if model.get('kind') != 'reranker' or model.get('weight_format', 'f32') != 'f32':
        raise ValueError('Expected an FP32 reranker export')
    expected_bytes = sum(math.prod(shape) for shape in model['tensors'].values()) * 4
    if expected_bytes <= 0 or expected_bytes > 512 * 1024 * 1024 or (source / 'weights.f32').stat().st_size != expected_bytes:
        raise ValueError('Source tensor sizes do not match weights')
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent, prefix='.si-fp16-') as temporary:
        staged = Path(temporary) / 'bundle'
        staged.mkdir()
        for name in files:
            if name in ('model.json', 'weights.f32'):
                continue
            target = staged / name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source / name, target)
        pack = struct.Struct('<e').pack
        with (source / 'weights.f32').open('rb') as reader, (staged / 'weights.f16').open('wb') as writer:
            while block := reader.read(256 * 1024):
                values = [value for (value,) in struct.iter_unpack('<f', block)]
                if not all(math.isfinite(value) for value in values):
                    raise ValueError('Nonfinite source weights')
                try:
                    writer.write(b''.join(pack(value) for value in values))
                except OverflowError as error:
                    raise ValueError('Source weights exceed finite FP16 range') from error
        # Revalidate after conversion before publishing a result.
        for name, expected in files.items():
            if digest(source / name) != expected:
                raise ValueError('Source changed during conversion')
        model.update(weight_format='f16', compute_precision=compute_precision)
        (staged / 'model.json').write_text(json.dumps(model, ensure_ascii=False, allow_nan=False) + '\n')
        manifest['precision_conversion'] = {
            'method': 'IEEE-754 binary32 to binary16, round-to-nearest ties-to-even; no retraining',
            'source_weights_sha256': files['weights.f32'],
            'source_model_sha256': files['model.json'],
            'source_manifest_sha256': digest(source / 'manifest.json'),
            'compute_precision': compute_precision,
        }
        if 'validation' in manifest:
            manifest['source_precision_validation'] = manifest.pop('validation')
        if isinstance(manifest.get('evaluation'), dict):
            manifest['evaluation']['note'] = manifest['evaluation'].get('note', '') + ' Historical FP32 export results; not validation of this FP16 conversion.'
        manifest['validation'] = {'resource_manifest': 'passed', 'ranking_comparison': 'not run', 'native_host_checks': 'not run'}
        manifest['files'] = {str(path.relative_to(staged)): digest(path) for path in sorted(staged.rglob('*')) if path.is_file()}
        (staged / 'manifest.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2, allow_nan=False) + '\n')
        staged.rename(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--compute-precision', choices=('fp16', 'fp32'), default='fp16')
    args = parser.parse_args()
    try:
        convert(args.source, args.output, args.compute_precision)
    except (OSError, ValueError, KeyError, TypeError) as error:
        parser.exit(1, f'FP16 conversion: {error}\n')


if __name__ == '__main__':
    main()
