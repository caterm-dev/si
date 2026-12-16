import json
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'scripts'))
import input_quality as quality


class InputQualityTests(unittest.TestCase):
    def test_frozen_replay_includes_known_miss_without_fixed_candidates(self):
        rows = quality.queries()
        frozen = json.loads((quality.QUALITY / 'baseline.json').read_text())
        self.assertEqual(frozen['metadata']['dataset'], quality.digest(json.dumps(rows, sort_keys=True).encode()))
        self.assertEqual(frozen['metadata']['protocol'], quality.PROTOCOL)
        self.assertEqual([r['id'] for r in rows], [o['id'] for o in frozen['observations']])
        self.assertFalse(any('candidates' in r for r in rows))
        self.assertEqual({r['input'] for r in rows if '找几处句子' in r['references']},
                         {'zhaojichujuzi', "zhao'ji'chu'ju'zi"})
        self.assertTrue(all(indices for _, indices in quality.slices(rows)))

    def test_hidden_whole_and_incomplete_queries_stay_in_denominators(self):
        rows = [dict(engineRank=1, windowRank=1, selections=1),
                dict(engineRank=7, windowRank=6, selections=1),
                dict(engineRank=10, selections=3), {}]
        scores = quality.summarize([dict(r, microseconds=i * 1000, pageSize=6) for i, r in enumerate(rows)])
        self.assertEqual(scores['Engine Top-4'], .25)
        self.assertEqual(scores['Window Top-4'], .25)
        self.assertEqual(scores['Engine recall'], .75)
        self.assertEqual(scores['Window Top-5'], .25)
        self.assertEqual(scores['First page'], .5)
        self.assertEqual(scores['One selection'], .5)
        self.assertEqual(scores['Completed'], .75)
        self.assertAlmostEqual(scores['Selections per success'], 5 / 3)
        self.assertAlmostEqual(scores['Window MRR'], (1 + 1 / 6) / 4)
        self.assertEqual(scores['P95 ms'], 3)
        self.assertIsNone(quality.summarize([dict(pageSize=6, microseconds=2)])['Selections per success'])

    def test_long_input_misses_distinguish_recall_ranking_and_presentation(self):
        rows = [dict(quality.queries()[0], id=str(i), input='a' * 30) for i in range(4)]
        observations = [dict(id=str(i), pageSize=6, microseconds=1) for i in range(4)]
        observations[1]['engineRank'] = 9
        observations[2].update(engineRank=3, windowRank=7)
        observations[3].update(engineRank=4, windowRank=4)
        meta = dict(protocol='fixture', cpu='fixture', platform='fixture', revision='fixture', engineDirty=False)
        text, _ = quality.report(rows, meta, observations)
        diagnostic = text.split('## Long inputs outside Top-4')[1]
        self.assertIn('| Recall | — | — |', diagnostic)
        self.assertIn('| Ranking | 9 | — |', diagnostic)
        self.assertIn('| Presentation | 3 | 7 |', diagnostic)
        self.assertNotIn('\n| 3 |', diagnostic)

    def test_paired_gains_and_losses_survive_unchanged_totals(self):
        rows = quality.queries()[:3]
        before = [dict(id=r['id'], microseconds=1, pageSize=6) for r in rows]
        after = [dict(o, microseconds=100) for o in before]
        before[0].update(windowRank=1, engineRank=1, selections=1)
        after[1].update(windowRank=1, engineRank=1, selections=1)
        meta = dict(protocol='fixture', cpu='fixture', platform='fixture', revision='fixture',
                    engineDirty=False, resources={})
        text, changes = quality.report(rows, meta, after, dict(metadata=meta, observations=before))
        self.assertIn('windowRank ≤ 1 gained 1 and lost 1', text)
        self.assertEqual([c['changes']['selections'] for c in changes], [[1, None], [None, 1]])
        with self.assertRaises(ValueError):
            quality.compare(rows, before, after[::-1])
