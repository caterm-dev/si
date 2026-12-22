"""Offline SI input quality replay, aggregation and paired comparison."""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import math
import platform
import statistics
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
WORK = ROOT / '.build/quality'
QUALITY = ROOT / 'eval/quality'
PROTOCOL = 'si-input-quality-v1'
SUITES = ['recall/test', 'ranking/context-free', 'ranking/context',
          'regression/window-ranking', 'hard-case/case', 'quality/supplement']


def queries():
    rows = []
    for suite in SUITES:
        for line in (ROOT / 'eval' / (suite + '.jsonl')).read_text().splitlines():
            item = json.loads(line)
            category = item['category']
            language = item.get('reference_language', 'en' if category == 'english' else 'zh-Hans')
            row = dict(id=item['id'], input=item['input'], references=item['references'],
                       context=item.get('context', ''), language=language, suite=suite,
                       category=category, correction=category == 'typos')
            if not row['input'] or not row['references'] or not all(row['references']):
                raise ValueError(row['id'])
            rows.append(row)
    if len({r['id'] for r in rows}) != len(rows):
        raise ValueError('Duplicate query ID')
    return rows


def replay(rows):
    requests = ''.join(json.dumps(r, ensure_ascii=False) + '\n' for r in rows)
    result = subprocess.run([WORK / 'replay'], input=requests, text=True,
                            stdout=subprocess.PIPE, check=True)
    observations = list(map(json.loads, result.stdout.splitlines()))
    if [o['id'] for o in observations] != [r['id'] for r in rows]:
        raise ValueError('Missing or misordered observations')
    return observations


def digest(data):
    return hashlib.sha256(data).hexdigest()


def metadata(rows):
    def git(*args):
        return subprocess.check_output(['git', *args], cwd=ROOT, text=True).strip()

    resources = WORK / 'lib/SIEngine'
    return dict(started=datetime.now(timezone.utc).isoformat(), protocol=PROTOCOL, dataset=digest(json.dumps(rows, sort_keys=True).encode()),
                revision=git('rev-parse', 'HEAD'),
                engineDirty=bool(git('status', '--porcelain', '--', 'crates', 'shared/Core',
                                     'mac/SI/InputMethod/CandidateSelection.swift', 'shared/Bridge',
                                     'Cargo.toml', 'Cargo.lock')),
                resources={name: digest((resources / name).read_bytes())
                           for name in ['main.silex', 'words.sigram']},
                executable=digest((WORK / 'replay').read_bytes()),
                platform=f'macOS {platform.mac_ver()[0]} {platform.machine()}',
                cpu=subprocess.run(['sysctl', '-n', 'machdep.cpu.brand_string'], text=True,
                                   capture_output=True).stdout.strip() or 'CPU unspecified')


def summarize(observations):
    n = len(observations)
    ranks = [o.get('windowRank', math.inf) for o in observations]
    selections = [o['selections'] for o in observations if 'selections' in o]
    times = sorted(o['microseconds'] for o in observations)
    return {
        'Engine Top-4': sum(o.get('engineRank', math.inf) <= 4 for o in observations) / n,
        'Engine recall': sum('engineRank' in o for o in observations) / n,
        'Window Top-1': ranks.count(1) / n,
        'Window Top-4': sum(r <= 4 for r in ranks) / n,
        'Window Top-5': sum(r <= 5 for r in ranks) / n,
        'First page': sum(r <= o['pageSize'] for r, o in zip(ranks, observations)) / n,
        'One selection': selections.count(1) / n,
        'Window MRR': sum(1 / rank for rank in ranks) / n,
        'Completed': len(selections) / n,
        'Selections per success': statistics.mean(selections) if selections else None,
        **{f'P{p} ms': times[math.ceil(n * p / 100) - 1] / 1000 for p in (50, 95, 99)}
    }


def slices(rows):
    groups = {
        'Chat': lambda r: r['category'] in ('casual', 'conversation-fragments', 'spoken', 'daily'),
        'Work': lambda r: r['category'] in ('work', 'office', 'email', 'commerce-and-work'),
        'Programming': lambda r: r['category'] in ('engineering', 'programming'),
        'Mixed': lambda r: r['language'] == 'mixed',
        'Long (30+ letters)': lambda r: sum(c.isalpha() for c in r['input']) >= 30,
        'Initials': lambda r: r['category'] == 'initials',
        'Typos (correction on)': lambda r: r['correction'],
        'Rare words and names': lambda r: r['category'] == 'rare-and-names',
        'English / Pinyin': lambda r: r['category'] == 'conflicts' or r['input'] in
            ('can', 'he', 'you', 'fan', 'ban', 'pin', 'hang', 'sun', 'run'),
    }
    for name, predicate in groups.items():
        yield name, [i for i, row in enumerate(rows) if predicate(row)]
    for suite in SUITES:
        yield suite, [i for i, row in enumerate(rows) if row['suite'] == suite]


def compare(rows, before, after):
    changes = []
    for row, old, new in zip(rows, before, after, strict=True):
        if row['id'] != old['id'] or row['id'] != new['id']:
            raise ValueError('Unpaired query IDs')
        changeset = {}
        for field in ('engineRank', 'windowRank', 'selections'):
            a, b = old.get(field), new.get(field)
            if a != b:
                changeset[field] = [a, b]
        if changeset:
            changes.append(dict(id=row['id'], input=row['input'], references=row['references'],
                                changes=changeset))
    return changes


def display(key, value):
    if value is None:
        return '—'
    if key.endswith(' ms') or key in ('Selections per success', 'Window MRR'):
        return f'{value:.3f}'
    return f'{value:.2%}'


def report(rows, meta, current, previous=None):
    baseline = previous['observations'] if previous else None
    scores = summarize(current)
    old = summarize(baseline) if baseline else {}
    changes = compare(rows, baseline, current) if baseline else []
    lines = ['# SI Input Quality Benchmark', '',
             f"{len(rows):,} authored queries · {meta['protocol']} · {meta['cpu']} · {meta['platform']}",
             '', f"Current engine `{meta['revision']}`" + (' (modified)' if meta['engineDirty'] else '')]
    if previous:
        origin = previous['metadata']
        lines += ['', f"Baseline engine `{origin['revision']}`" + (' (modified)' if origin['engineDirty'] else '')]
        for key in ('resources', 'platform', 'cpu'):
            if meta[key] != origin[key]:
                lines += ['', f'**Changed {key}.** Check run metadata before interpreting differences.']
    lines += ['', 'Empty profile, statistical ranking, full search. Only typo probes enable correction.',
              'Latency covers a warm in-process composition through shortlisting. Host rendering is excluded.',
              '', '| Metric | Baseline | Current | Change |', '|---|---:|---:|---:|']
    for key, value in scores.items():
        delta = '—'
        if old.get(key) is not None and value is not None:
            difference = value - old[key]
            delta = f'{difference * 100:+.2f} pp' if '%' in display(key, value) else f'{difference:+.3f}'
        lines.append(f'| {key} | {display(key, old.get(key))} | {display(key, value)} | {delta} |')
    lines += ['', '## Overlapping scenarios and source suites', '',
              '| Slice | N | Baseline Top-1 | Top-1 | Top-4 | Top-5 | Recall | One selection | Completed |',
              '|---|---:|---:|---:|---:|---:|---:|---:|---:|']
    for name, indices in slices(rows):
        if not indices:
            continue
        subset = summarize([current[i] for i in indices])
        prior = summarize([baseline[i] for i in indices]) if baseline else {}
        values = [display('Window Top-1', prior.get('Window Top-1'))]
        values.extend(display(k, subset[k]) for k in ('Window Top-1', 'Window Top-4', 'Window Top-5', 'Engine recall',
                                                     'One selection', 'Completed'))
        lines.append(f'| {name} | {len(indices)} | ' + ' | '.join(values) + ' |')
    lines += ['', '## Reported sentence', '']
    for row, result in zip(rows, current):
        if row['category'] == 'terminal-retention':
            lines.append(f"- `{row['input']}` → {row['references'][0]}, engine rank "
                         f"{result.get('engineRank', 'miss')}, window rank {result.get('windowRank', 'miss')}, "
                         f"selections {result.get('selections', 'incomplete')}")
    lines += ['', '## Long inputs outside Top-4', '',
              'Long inputs contain at least 30 letters. Missing engine results require recall investigation. '
              'Engine ranks below the first four require ranking investigation. '
              'A reference inside engine Top-4 but outside window Top-4 requires presentation investigation.',
              '', '| ID | Input | Reference | Stage | Engine rank | Window rank |',
              '|---|---|---|---|---:|---:|']
    for row, observation in zip(rows, current):
        if sum(c.isalpha() for c in row['input']) < 30 or observation.get('windowRank', math.inf) <= 4:
            continue
        engine_rank = observation.get('engineRank')
        stage = 'Recall' if engine_rank is None else 'Ranking' if engine_rank > 4 else 'Presentation'
        lines.append(f"| {row['id']} | `{row['input']}` | {' / '.join(row['references'])} | {stage} | "
                     f"{engine_rank or '—'} | {observation.get('windowRank', '—')} |")
    if previous:
        lines += ['', '## Paired changes', '']
        for key, threshold in [('engineRank', math.inf), ('windowRank', 1), ('windowRank', 4), ('windowRank', 5),
                               ('windowRank', math.inf), ('selections', math.inf)]:
            def hit(o):
                return key in o and o[key] <= threshold
            gains = sum(not hit(a) and hit(b) for a, b in zip(baseline, current))
            losses = sum(hit(a) and not hit(b) for a, b in zip(baseline, current))
            label = key if threshold == math.inf else f'{key} ≤ {threshold}'
            lines.append(f'- {label} gained {gains} and lost {losses}.')
        lines += ['', f'{len(changes)} changed queries. A dash indicates a miss.', '']
        for change in changes:
            details = ', '.join(f"{k} {a or '—'} → {b or '—'}" for k, (a, b) in change['changes'].items())
            lines.append(f"- `{change['id']}` · `{change['input']}` → {' / '.join(change['references'])} · {details}")
    return '\n'.join(lines) + '\n', changes


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--baseline', type=Path, default=QUALITY / 'baseline.json')
    parser.add_argument('--new-baseline', type=Path, help='Create a new baseline without overwriting one')
    args = parser.parse_args()
    rows = queries()
    meta = metadata(rows)
    previous = None
    if args.new_baseline:
        if args.new_baseline.exists() or args.new_baseline.with_suffix('.md').exists():
            parser.error('Choose an unused baseline name')
    else:
        previous = json.loads(args.baseline.read_text())
        for key in ('dataset', 'protocol'):
            if previous['metadata'][key] != meta[key]:
                parser.error(f'Incompatible {key}. Re-run both revisions on identical queries and protocol.')
    print(f'Replaying {len(rows)} queries...', flush=True)
    current = replay(rows)
    markdown, changes = report(rows, meta, current, previous)
    destination = args.new_baseline or WORK / 'latest.json'
    mode = 'x' if args.new_baseline else 'w'
    with destination.open(mode) as output:
        output.write('{"metadata": ' + json.dumps(meta, sort_keys=True) + ',\n"observations": [\n')
        output.write(',\n'.join(json.dumps(o, sort_keys=True) for o in current))
        output.write('\n]}\n')
    with destination.with_suffix('.md').open(mode) as output:
        output.write(markdown)
    if previous:
        (WORK / 'changes.json').write_text(json.dumps(changes, ensure_ascii=False, indent=2) + '\n')
    print(markdown.split('## Overlapping')[0])
    print(destination.with_suffix('.md'))


if __name__ == '__main__':
    main()
