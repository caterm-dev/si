"""Cumulative batch, split isolation and frozen-data identity regressions."""
import copy
import json
from pathlib import Path
import tempfile
import unittest
import subprocess
import shutil
import sys

from llm.pinyin_to_text.common import file_hash, fingerprint, write_json
from llm.reranker_large.scripts.retention import catalog
from llm.reranker_large.scripts.retention.prepare import verify, runtime_sources, training_steps
from llm.reranker_large.scripts.retention.runtime import REPO
from llm.reranker_large.scripts.retention.runtime import ranked


class RetentionCatalogTests(unittest.TestCase):
    def test_training_budget_grows_and_each_epoch_visits_all_examples(self):
        import random
        from llm.reranker_large.scripts.retention.train import epoch_order
        config=dict(steps=120,new_epochs=3,new_batch=4)
        self.assertEqual(training_steps(config,140),120)
        self.assertEqual(training_steps(config,10000),7500)
        rng=random.Random(42)
        order=epoch_order(rng,[1.,4.,1.,4.,1.])
        self.assertEqual(sorted(order),list(range(5)))
        state=rng.getstate();expected=epoch_order(rng,[1.,4.,1.,4.,1.])
        restored=random.Random();restored.setstate(state)
        self.assertEqual(epoch_order(restored,[1.,4.,1.,4.,1.]),expected)

    def example(self, index, split='train'):
        return dict(id=f'example-{index}',family=f'family-{index}',split=split,
                    input=f'word{index}',context='',target=f'output{index}',language='en',
                    label_status='agent-authored-intention')

    def fixture(self, root, rows):
        batches=[]
        for i,row in enumerate(rows):
            path=root/f'batch-{i}.jsonl';path.write_text(json.dumps(row)+'\n')
            batches.append(dict(id=f'batch-{i}',path=path.name,sha256=file_hash(path),origin='Synthetic unit fixture',human_reviewed=False))
        path=root/'catalog.json';write_json(path,dict(schema_version=1,kind='si-authored-retention-catalog',batches=batches))
        return path

    def test_one_hundred_batches_all_contribute_without_rewriting_earlier_batches(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp);path=self.fixture(root,[self.example(i) for i in range(100)])
            identity,rows=catalog.load(path)
            self.assertEqual(len(rows),100)
            self.assertEqual(identity['counts']['train'],100)
            self.assertEqual({r['batch_id'] for r in rows},{f'batch-{i}' for i in range(100)})

    def test_registration_accumulates_and_changes_identity_preserving_old_source(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp);path=self.fixture(root,[self.example(0)])
            before,_=catalog.load(path);old=(root/'batch-0.jsonl').read_bytes()
            new=root/'next.jsonl';new.write_text(json.dumps(self.example(1))+'\n')
            catalog.register(path,'next',new,'Synthetic authored addition')
            after,rows=catalog.load(path)
            self.assertNotEqual(before['dataset_id'],after['dataset_id'])
            self.assertEqual(len(rows),2);self.assertEqual((root/'batch-0.jsonl').read_bytes(),old)

    def test_conflicting_addition_does_not_replace_catalog(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp);path=self.fixture(root,[self.example(0)]);before=path.read_bytes()
            row=self.example(1);row['input']='word0';row['target']='different'
            new=root/'conflict.jsonl';new.write_text(json.dumps(row)+'\n')
            with self.assertRaisesRegex(ValueError,'conflicting'):
                catalog.register(path,'conflict',new,'Synthetic conflict')
            self.assertEqual(path.read_bytes(),before)

    def test_family_cannot_leak_between_train_and_test_across_batches(self):
        with tempfile.TemporaryDirectory() as tmp:
            one,two=self.example(0),self.example(1,'test');two['family']=one['family']
            path=self.fixture(Path(tmp),[one,two])
            with self.assertRaisesRegex(ValueError,'family crosses splits'):catalog.load(path)

    def test_source_mutation_requires_explicit_checksum_update(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp);path=self.fixture(root,[self.example(0)])
            (root/'batch-0.jsonl').write_text(json.dumps(self.example(1))+'\n')
            with self.assertRaisesRegex(ValueError,'checksum'):catalog.load(path)

    def test_private_external_path_and_false_human_review_are_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp);path=self.fixture(root,[self.example(0)])
            data=json.loads(path.read_text());data['batches'][0]['path']='../outside.jsonl';write_json(path,data)
            with self.assertRaisesRegex(ValueError,'inside'):catalog.load(path)
            row=self.example(0);row['label_status']='human-reviewed';path=self.fixture(root,[row])
            with self.assertRaisesRegex(ValueError,'provenance'):catalog.load(path)

    def test_prepared_snapshot_does_not_depend_on_later_catalog_edits(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp);catalog_path=self.fixture(root,[self.example(0)])
            identity,rows=catalog.load(catalog_path)
            prepared=root/'prepared';prepared.mkdir()
            frozen=prepared/'sources.json';write_json(frozen,rows)
            body=dict(kind='si-cumulative-retention-v1',catalog_identity=identity['dataset_id'],files={'sources.json':file_hash(frozen)})
            write_json(prepared/'manifest.json',dict(body,dataset_id=fingerprint(body)))
            before=verify(prepared)['dataset_id']
            addition=root/'next.jsonl';addition.write_text(json.dumps(self.example(1))+'\n')
            catalog.register(catalog_path,'next',addition,'Another authored fixture')
            self.assertEqual(verify(prepared)['dataset_id'],before)
            frozen.write_text('[]\n')
            with self.assertRaisesRegex(ValueError,'Frozen'):verify(prepared)

    def test_fusion_keeps_english_cap_and_language_identity(self):
        row=dict(context='',candidates=[dict(text='same',language='en'),dict(text='same',language='zh-Hans')],
                 base_scores_bits=[0.,0.],model_adjustment_mask=[True,True])
        settings=dict(weight=.8,context_gap_bits=8,bos_gap_bits=8,english_gap_bits=4)
        _,final=ranked(row,['same','better'],[-20.,0.],settings)
        self.assertEqual(final,('same','en'))

    def test_frozen_runtime_can_import_without_live_repository_modules(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            for source in runtime_sources():
                destination=root/source.relative_to(REPO)
                destination.parent.mkdir(parents=True,exist_ok=True);shutil.copyfile(source,destination)
            result=subprocess.run([sys.executable,str(root/'llm/reranker_large/scripts/retention/cli.py'),'--help'],
                                  cwd=root,text=True,capture_output=True)
            self.assertEqual(result.returncode,0,result.stderr)
            self.assertIn('register',result.stdout)


if __name__=='__main__':unittest.main()
