"""Cumulative explicit example batches; preserve exact source/output bytes."""
import json
from pathlib import Path

from llm.pinyin_to_text.common import file_hash, fingerprint, read_json, read_jsonl, write_json

SPLITS = ('train', 'validation', 'test')


def load(path):
    path = Path(path).resolve()
    catalog = read_json(path)
    if catalog.get('schema_version') != 1 or catalog.get('kind') != 'si-authored-retention-catalog':
        raise ValueError('Expected an authored retention catalog')
    if not isinstance(catalog.get('batches'), list) or not catalog['batches']:
        raise ValueError('Catalog must explicitly list its batches')
    rows, sources, ids, families, queries = [], {}, set(), {}, {}
    batch_ids = set()
    for batch in catalog['batches']:
        if not isinstance(batch.get('id'), str) or not batch['id'] or batch['id'] in batch_ids:
            raise ValueError('Batch IDs must be unique nonempty strings')
        batch_ids.add(batch['id'])
        relative = Path(batch['path'])
        source = (path.parent / relative).resolve()
        if relative.is_absolute() or not source.is_relative_to(path.parent):
            raise ValueError('Batch files must stay inside the catalog directory')
        if not batch.get('origin') or type(batch.get('human_reviewed')) is not bool:
            raise ValueError('Each batch needs origin and explicit human-review status')
        if file_hash(source) != batch.get('sha256'):
            raise ValueError('Batch changed; explicitly update its catalog checksum: ' + batch['id'])
        sources[str(relative)] = batch['sha256']
        for row in read_jsonl(source):
            if not isinstance(row, dict):
                raise ValueError('Examples must be objects')
            for key in ('id', 'family', 'input', 'target'):
                if not isinstance(row.get(key), str) or not row[key]:
                    raise ValueError('Example needs a nonempty ' + key)
            if row['id'] in ids:
                raise ValueError('Example ID is repeated across batches: ' + row['id'])
            ids.add(row['id'])
            if row.get('split') not in SPLITS or row.get('language') not in ('zh-Hans', 'en', 'mixed'):
                raise ValueError('Example needs explicit split and candidate language')
            if row.get('label_status') not in ('agent-authored-intention', 'human-reviewed'):
                raise ValueError('Explicit label provenance is required; observed text is not a label')
            if row['label_status'] == 'human-reviewed' and not batch['human_reviewed']:
                raise ValueError('Human-reviewed label conflicts with batch provenance')
            context = row.get('context', '')
            if not isinstance(context, str) or any(c in row['input'] + context + row['target'] for c in '\t\r\n'):
                raise ValueError('Examples must fit the single-line native request protocol')
            if max(len(v.encode('utf-8')) for v in (row['input'], context, row['target'])) > 8192:
                raise ValueError('Example exceeds the explicit 8192-byte input bound')
            family = row['family']
            if family in families and families[family] != row['split']:
                raise ValueError('A family crosses splits: ' + family)
            families[family] = row['split']
            # The same spelling/context must not receive conflicting preferences
            # or appear in both training and held-out data under a different ID.
            query = (row['input'], context)
            if query in queries:
                raise ValueError('Duplicate or conflicting spelling/context: ' + row['id'])
            queries[query] = row['id']
            rows.append(dict(row, context=context, batch_id=batch['id']))
    identity = dict(catalog_sha256=file_hash(path), batch_files=sources)
    return dict(dataset_id=fingerprint(identity), **identity, batches=catalog['batches'],
                counts={split: sum(r['split'] == split for r in rows) for split in SPLITS}), rows


def register(catalog_path, batch_id, source, origin, human_reviewed=False):
    """Register an already authored file atomically, after validating the union."""
    catalog_path, source = Path(catalog_path).resolve(), Path(source).resolve()
    if not source.is_relative_to(catalog_path.parent):
        raise ValueError('Copy the authored batch inside the catalog directory first')
    existing = read_json(catalog_path)
    candidate = dict(existing, batches=[*existing['batches'], dict(
        id=batch_id, path=str(source.relative_to(catalog_path.parent)), sha256=file_hash(source),
        origin=origin, human_reviewed=human_reviewed)])
    temporary = catalog_path.with_name('.' + catalog_path.name + '.validation.json')
    if temporary.exists():
        raise FileExistsError('Catalog validation is already in progress')
    created = False
    try:
        with temporary.open('x') as stream:
            created = True
            stream.write(json.dumps(candidate, ensure_ascii=False, indent=2) + '\n')
        load(temporary)
        # Revalidate the source catalog before replacing it after a concurrent edit.
        if read_json(catalog_path) != existing:
            raise ValueError('Catalog changed during registration; retry')
        temporary.replace(catalog_path)
    finally:
        if created:
            temporary.unlink(missing_ok=True)
