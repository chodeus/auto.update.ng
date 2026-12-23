import json
import pathlib
import re
import unittest

import matrix_check

PLG = '<PLUGIN name="auto.update.ng" version="2099.01.01" min="7.0.0">'


HEAD = ['jobs:', '  unraid:', '    strategy:', '      matrix:', '        include:']


def ci(*rows, tag="'7.4.0', php: '8.4'", least='7.0.0'):
    lines = ([f"          - {{unraid: '{least}', php: '8.3', row: 'min'}}"] if least else []) + [f"          - {{unraid: '{v}', php: '8.4'}}" for v in rows]
    return '\n'.join(HEAD + lines + ([f"          - {{unraid: {tag}, row: 'newest tag'}}"] if tag else []))


class MatrixCheckTest(unittest.TestCase):
    def test_one_row_per_minor_up_to_the_newest_passes_with_a_beta_or_that_release_as_newest_tag(self):
        self.assertEqual(matrix_check.problems(ci('7.0.1', '7.1.4', '7.2.7', '7.3.5', '7.4.0'), PLG), [])
        self.assertEqual(matrix_check.problems(ci('7.0.1', '7.1.4', '7.2.7', '7.3.5', '7.4.0', tag="'7.5.0-beta.1', php: '8.4'"), PLG), [])

    def test_a_release_the_newest_tag_reached_needs_its_own_row(self):
        self.assertEqual(matrix_check.problems(ci('7.0.1', '7.1.4', '7.2.7', '7.3.5', '7.4.0', tag="'7.5.0', php: '8.4'"), PLG),
                         ['Unraid 7.5.0 is out: give it a release row, with the PHP its release notes name'])

    def test_a_release_the_newest_tag_reached_in_a_minor_with_a_row_moves_that_row(self):
        self.assertEqual(matrix_check.problems(ci('7.0.1', '7.1.4', '7.2.7', '7.3.5', '7.4.0', tag="'7.4.1', php: '8.4'"), PLG),
                         ['Unraid 7.4.1 is out: move the 7.4 row to it, with the PHP its release notes name'])

    def test_a_newest_tag_older_than_a_release_row_or_not_a_version_is_named(self):
        rows = ('7.0.1', '7.1.4', '7.2.7', '7.3.5', '7.4.1')
        self.assertEqual(matrix_check.problems(ci(*rows, tag="'7.4.1-rc.2', php: '8.4'"), PLG),
                         ["the 'newest tag' row names 7.4.1-rc.2, older than the release row 7.4.1"])
        self.assertEqual(matrix_check.problems(ci(*rows, tag="'7.4.0', php: '8.4'"), PLG),
                         ["the 'newest tag' row names 7.4.0, older than the release row 7.4.1"])
        for tag in ('7.5', 'master', '7.4.2rc1', '7.5.0+1'):
            with self.subTest(tag=tag):
                self.assertEqual(matrix_check.problems(ci(*rows, tag=f"'{tag}', php: '8.4'"), PLG),
                                 [f"the 'newest tag' row {tag} is not a version x.y.z or x.y.z-<pre-release>"])

    def test_a_second_newest_tag_row_and_a_beta_as_release_row_are_named(self):
        text = ci('7.0.1', '7.1.4', '7.2.7', '7.3.5', '7.4.0') + "\n          - {unraid: '7.4.0', php: '8.4', row: 'newest tag'}"
        self.assertEqual(matrix_check.problems(text, PLG), ["ci.yml needs exactly one 'newest tag' row, not 2"])
        self.assertEqual(matrix_check.problems(ci('7.0.1', '7.1.4', '7.2.7', '7.3.5', '7.4.0-beta.1'), PLG), [
            'release row 7.4.0-beta.1 is not a release version x.y.z',
            'Unraid 7.4.0 is out: give it a release row, with the PHP its release notes name'])

    def test_a_later_major_needs_its_first_minor_when_the_min_is_past_a_first_minor(self):
        plg = PLG.replace('min="7.0.0"', 'min="7.1.0"')
        self.assertEqual(matrix_check.problems(ci('7.1.4', '7.2.7', '7.3.5', '7.4.0', '8.1.0', tag="'8.1.0', php: '8.4'", least='7.1.0'), plg),
                         ["no release row for Unraid 8.0, between the .plg's min and the newest row"])

    def test_a_newest_tag_past_a_release_needs_that_minors_row(self):
        rows = ('7.0.1', '7.1.4', '7.2.7', '7.3.5', '7.4.0')
        missing = ["no release row for Unraid 7.5, between the .plg's min and the newest row"]
        self.assertEqual(matrix_check.problems(ci(*rows, tag="'7.5.1-rc.0.1', php: '8.4'"), PLG), missing)
        self.assertEqual(matrix_check.problems(ci(*rows, tag="'7.6.0-beta.1', php: '8.4'"), PLG), missing)
        self.assertEqual(matrix_check.problems(ci(*rows, '7.5.2', tag="'7.6.0-beta.1', php: '8.4'"), PLG), [])
        self.assertEqual(matrix_check.problems(ci(*rows, tag="'7.6.0', php: '8.4'"), PLG),
                         missing + ['Unraid 7.6.0 is out: give it a release row, with the PHP its release notes name'])

    def test_a_row_label_other_than_newest_tag_or_min_is_refused(self):
        text = ci('7.0.1', '7.1.4', '7.2.7', '7.3.5', '7.4.0') + "\n          - {unraid: '7.1.0', php: '8.3', row: 'PHP 8.3'}"
        self.assertEqual(matrix_check.problems(text, PLG), ["row 7.1.0 has the label 'PHP 8.3': 'newest tag' and 'min' are the only ones"])

    def test_a_skipped_minor_a_second_row_for_one_and_a_row_below_min_are_named(self):
        self.assertEqual(matrix_check.problems(ci('6.12.15', '7.0.1', '7.0.0', '7.2.7', '7.3.5', '7.4.0'), PLG), [
            'release row 6.12.15 is below the .plg\'s min 7.0',
            'Unraid 7.0 has 2 release rows: 7.0.1, 7.0.0',
            'no release row for Unraid 7.1, between the .plg\'s min and the newest row'])

    def test_a_commented_out_row_is_not_tested_so_not_counted(self):
        text = ci('7.0.1', '7.1.4', '7.3.5', '7.4.0').replace("          - {unraid: '7.3.5'", "          # - {unraid: '7.2.9', php: '8.4'}\n          - {unraid: '7.3.5'")
        self.assertEqual(matrix_check.problems(text, PLG), ["no release row for Unraid 7.2, between the .plg's min and the newest row"])

    def test_the_mins_own_major_needs_rows_when_only_a_later_major_has_them(self):
        self.assertEqual(matrix_check.problems(ci('8.0.0', tag="'8.0.0', php: '8.4'"), PLG),
                         ["no release row for Unraid 7.0, between the .plg's min and the newest row"])

    def test_a_missing_min_newest_tag_or_release_row_fails_closed(self):
        self.assertEqual(matrix_check.problems(ci('7.0.1'), '<PLUGIN name="auto.update.ng">'), ['auto.update.ng.plg names no min="x.y.z"'])
        self.assertEqual(matrix_check.problems(ci('7.0.1', tag=None), PLG), ["ci.yml needs exactly one 'newest tag' row, not 0"])
        self.assertEqual(matrix_check.problems(ci(), PLG), ['ci.yml has no Unraid release rows'])
        self.assertEqual(matrix_check.problems("- {unraid: '7.0.1', php: '8.3'}", PLG),
                         ["ci.yml needs exactly one 'newest tag' row, not 0",
                          "ci.yml needs exactly one 'min' row, at the .plg's min 7.0.0, not 0", 'ci.yml has no Unraid release rows'])

    def test_min_in_single_quotes_after_a_newline_is_read(self):
        plg = "<PLUGIN\n  name='auto.update.ng'\n  min='7.1.0'>"
        self.assertEqual(matrix_check.problems(ci('7.1.4', '7.2.7', '7.3.5', '7.4.0', least='7.1.0'), plg), [])
        self.assertEqual(matrix_check.problems(ci('7.2.7', '7.3.5', '7.4.0', least='7.1.0'), plg),
                         ["no release row for Unraid 7.1, between the .plg's min and the newest row"])

    def test_rows_come_from_the_unraid_matrix_and_one_renovate_cannot_read_is_named(self):
        text = ci('7.0.1', '7.1.4', '7.3.5', '7.4.0') + "\n          - {php: '8.4', unraid: '7.2.7'}"
        self.assertEqual(matrix_check.problems(text, PLG),
                         ["row 7.2.7 is not written as - {unraid: '...', php: '...'}, the only form Renovate moves"])
        other = "\n  other:\n    strategy:\n      matrix:\n        include:\n          - {unraid: '7.2.7', php: '8.4'}"
        self.assertEqual(matrix_check.problems(ci('7.0.1', '7.1.4', '7.3.5', '7.4.0') + other, PLG),
                         ["no release row for Unraid 7.2, between the .plg's min and the newest row"])
        self.assertEqual(matrix_check.problems(text + other, PLG),
                         ["row 7.2.7 is not written as - {unraid: '...', php: '...'}, the only form Renovate moves"])

    def test_the_min_row_is_the_plgs_min_once_and_is_not_its_minors_release_row(self):
        rows = ('7.0.1', '7.1.4', '7.2.7', '7.3.5', '7.4.0')
        self.assertEqual(matrix_check.problems(ci(*rows, least=None), PLG), ["ci.yml needs exactly one 'min' row, at the .plg's min 7.0.0, not 0"])
        self.assertEqual(matrix_check.problems(ci(*rows) + "\n          - {unraid: '7.0.0', php: '8.3', row: 'min'}", PLG),
                         ["ci.yml needs exactly one 'min' row, at the .plg's min 7.0.0, not 2"])
        self.assertEqual(matrix_check.problems(ci(*rows, least='7.0.1'), PLG), ["the 'min' row 7.0.1 is not the .plg's min 7.0.0"])
        self.assertEqual(matrix_check.problems(ci(*rows[1:]), PLG), ["no release row for Unraid 7.0, between the .plg's min and the newest row"])
        self.assertEqual(matrix_check.problems(ci(*rows[1:]), PLG.replace('min="7.0.0"', 'min="7.1.0"')),
                         ["the 'min' row 7.0.0 is not the .plg's min 7.1.0"])

    def test_renovates_patterns_move_the_release_and_newest_tag_rows_but_never_the_min_row(self):
        renovate = json.loads((pathlib.Path(__file__).resolve().parents[2] / 'renovate.json').read_text(encoding='utf-8'))
        patterns = [re.compile(m['matchStrings'][0].replace('(?<', '(?P<')) for m in renovate['customManagers'] if 'ci\\.yml' in m['managerFilePatterns'][0]]
        self.assertEqual(len(patterns), 2)
        for row, moved in (("- {unraid: '7.0.1', php: '8.3'}", True), ("- {unraid: '7.4.2-rc.1', php: '8.4', row: 'newest tag'}", True),
                           ("- {unraid: '7.0.0', php: '8.3', row: 'min'}", False)):
            with self.subTest(row=row):
                self.assertEqual(any(p.search(row) for p in patterns), moved)


if __name__ == '__main__':
    unittest.main()
