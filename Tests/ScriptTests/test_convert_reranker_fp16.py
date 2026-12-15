import hashlib
import importlib.util
import json
from pathlib import Path
import struct
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location('convert_half', ROOT / 'scripts/convert-reranker-fp16.py')
conversion = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(conversion)


class ConvertRerankerFP16Tests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.source = self.root / 'source'
        self.source.mkdir()
        self.output = self.root / 'converted'
        self.make_source([0.0, -0.0, 1.0003, 2**-24, 65504.0, -2.0])

    def make_source(self, values):
        (self.source / 'weights.f32').write_bytes(struct.pack('<6f', *values))
        model = dict(kind='reranker', checkpoint_sha256='selected-checkpoint', tensors={'weight': [2, 3]})
        (self.source / 'model.json').write_text(json.dumps(model))
        (self.source / 'NOTICE.md').write_text('Synthetic source notice')
        files = {p.name: conversion.digest(p) for p in self.source.iterdir() if p.name != 'manifest.json'}
        manifest = dict(files=files, checkpoint_sha256='selected-checkpoint', validation={'original': True}, evaluation={'note': 'FP32 baseline.'})
        (self.source / 'manifest.json').write_text(json.dumps(manifest))

    def test_conversion_preserves_identity_notices_and_source_bytes(self):
        before = {p.name: p.read_bytes() for p in self.source.iterdir()}
        conversion.convert(self.source, self.output)
        self.assertEqual(before, {p.name: p.read_bytes() for p in self.source.iterdir()})
        bits = struct.unpack('<6H', (self.output / 'weights.f16').read_bytes())
        self.assertEqual(bits, (0, 0x8000, 0x3c00, 1, 0x7bff, 0xc000))
        self.assertFalse((self.output / 'weights.f32').exists())
        model = json.loads((self.output / 'model.json').read_text())
        self.assertEqual((model['weight_format'], model['compute_precision']), ('f16', 'fp16'))
        self.assertEqual(model['checkpoint_sha256'], 'selected-checkpoint')
        manifest = json.loads((self.output / 'manifest.json').read_text())
        self.assertEqual(manifest['source_precision_validation'], {'original': True})
        self.assertEqual(manifest['validation']['ranking_comparison'], 'not run')
        self.assertEqual(manifest['precision_conversion']['source_weights_sha256'], hashlib.sha256(before['weights.f32']).hexdigest())
        for name, expected in manifest['files'].items():
            self.assertEqual(conversion.digest(self.output / name), expected)
        self.assertEqual((self.output / 'NOTICE.md').read_bytes(), before['NOTICE.md'])

    def test_invalid_or_unrepresentable_source_never_publishes_partial_bundle(self):
        for bad in [float('nan'), float('inf'), 70000.0]:
            with self.subTest(value=bad):
                self.make_source([bad, 0, 0, 0, 0, 0])
                with self.assertRaises(ValueError):
                    conversion.convert(self.source, self.output)
                self.assertFalse(self.output.exists())
        self.make_source([0]*6)
        (self.source / 'weights.f32').write_bytes(b'changed')
        with self.assertRaises(ValueError):
            conversion.convert(self.source, self.output)
        self.assertFalse(self.output.exists())

    def test_existing_destination_is_preserved_and_fp32_compute_can_isolate_storage_rounding(self):
        conversion.convert(self.source, self.output, 'fp32')
        model = json.loads((self.output / 'model.json').read_text())
        self.assertEqual(model['compute_precision'], 'fp32')
        before = (self.output / 'weights.f16').read_bytes()
        with self.assertRaises(ValueError):
            conversion.convert(self.source, self.output)
        self.assertEqual((self.output / 'weights.f16').read_bytes(), before)
