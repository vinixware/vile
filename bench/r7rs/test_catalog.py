import json
from pathlib import Path
import tempfile
import unittest
from catalog import HERE, COUNT, catalog, input_bytes, parse_output


class CatalogChecks(unittest.TestCase):
    def test_inventory_provenance_and_semantic_duplicate_decisions(self):
        record = catalog()
        self.assertEqual(len(record['cases']), 56)
        self.assertEqual({x['name'] for x in record['skipped_duplicates']}, {'fib', 'sum'})
        names = {c['name'] for c in record['cases']}
        self.assertTrue({'fibc', 'fibfp', 'sumfp', 'diviter', 'divrec', 'read0'} <= names)
        for name in ['fib', 'sum']:
            self.assertFalse((HERE/'upstream/src'/(name+'.scm')).exists())

    def test_iteration_override_preserves_sizes_oracles_and_comments(self):
        for case in catalog()['cases']:
            original = input_bytes(case).decode()
            changed = input_bytes(case, 1).decode()
            a, b = COUNT.match(original), COUNT.match(changed)
            self.assertEqual(original[:a.start('count')], changed[:b.start('count')])
            self.assertEqual(original[a.end('count'):], changed[b.end('count'):])
            self.assertEqual(int(b['count']), 1)

    def parse(self, text):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder)/'output.log';path.write_text(text)
            return parse_output(path)

    def test_checked_subcases_and_driver_statistics(self):
        record = self.parse('noise\n+!CSVLINE!+vile,case:a,0.25\n+!CSVLINE!+vile,case:b,0.5\n'
                            '+!VILE-HOST!+'+json.dumps({'setup_ns': 1, 'run_ns': 2})+'\n')
        self.assertEqual(len(record['measurements']), 2)
        self.assertEqual(record['stats']['host']['run_ns'], 2)

    def test_zero_exit_does_not_hide_bad_or_missing_oracles(self):
        for output in ['+!CSVLINE!+vile,case,INCORRECT\n', 'Running case\n',
                       '+!CSVLINE!+vile,case,nan\n', '+!CSVLINE!+vile,case,-1\n',
                       'Failed\n+!CSVLINE!+vile,case,0.1\n',
                       '+!CSVLINE!+vile,case,0.1\n+!CSVLINE!+vile,case,0.2\n']:
            with self.subTest(output=output), self.assertRaises(ValueError):
                self.parse(output)


if __name__ == '__main__':
    unittest.main()
