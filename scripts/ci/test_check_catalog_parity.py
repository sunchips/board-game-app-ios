"""Run with: python3 -m unittest discover -s scripts/ci"""

import contextlib
import io
import json
import tempfile
import unittest
from pathlib import Path

import check_catalog_parity as parity

SWIFT = """
/* A comment with GameDefinition( and "quotes" /* nested */ */
struct GameDefinition { let scoreFormula: [String: Int]? }
enum GameCatalog {
    static let bundled: [GameDefinition] = [duel].sorted { $0.slug < $1.slug }
    static let duel = GameDefinition(
        slug: "duel", displayName: "Duel: \\"The\\" Game, 2nd", yearPublished: 2012,
        identityOptions: ["red", "blue"], // trailing, comment ]
        supportsTeams: false,
        variantOptions: ["extra"],
        scoreFormula: ["vp": 1, "debt": -1, "crown": 2],
        achievements: [
            GameAchievement(slug: "ach_win", name: "Win", description: "x",
                condition: .anyOf((1...3).map { n in .integerAtLeast(key: "p_\\(n)", value: 4) })),
        ],
        endStateFields: [
            .integer(key: "vp", label: "VP", min: 2, max: 1_0),
            EndStateField.integer(key: "debt", label: "Debt"),
            .boolean(key: "crown", label: "Crown", group: "A (b)"),
        ],
    )
}
"""


def end_state(**props):
    return {"propertyNames": {"enum": list(props)}, "properties": props}


def schema():
    return {
        "title": 'Duel: "The" Game, 2nd — Base',
        "x-field-groups": {"A (b)": ["crown"]},
        "x-achievements": [{"slug": "ach_win", "name": "Win", "description": "x"}],
        "x-score-formula": {"vp": 1, "debt": -1, "crown": 2},
        "properties": {"players": {"items": {"properties": {
            "identity": {"enum": ["blue", "red"]},
            "end_state": end_state(
                vp={"type": "integer", "minimum": 2, "maximum": 10},
                debt={"type": "integer", "minimum": 0},
                crown={"type": "boolean"},
                ach_win={"type": "boolean"},
            ),
        }}}},
    }


class ParityTests(unittest.TestCase):
    def check(self, swift=SWIFT, edit=None, folder="duel.2012"):
        base = schema()
        if edit:
            edit(base, base["properties"]["players"]["items"]["properties"])
        with tempfile.TemporaryDirectory() as tmp:
            game = Path(tmp, "games", folder)
            game.mkdir(parents=True)
            (game / "duel.schema.json").write_text(json.dumps(base))
            (game / "extra.schema.json").write_text("{}")
            app = Path(tmp, "app", "Anywhere")
            app.mkdir(parents=True)
            (app / "Moved.swift").write_text(swift)
            with contextlib.redirect_stdout(io.StringIO()):
                errors, warnings, _ = parity.run(app.parent, Path(tmp))
        return errors, warnings

    def assert_error(self, text, **kwargs):
        errors, _ = self.check(**kwargs)
        self.assertEqual(len(errors), 1, errors)
        self.assertIn(text, errors[0])

    def swap(self, old, new):
        self.assertIn(old, SWIFT)
        return SWIFT.replace(old, new)

    def test_matching_catalog(self):
        self.assertEqual(self.check(), ([], []))

    def test_differences_are_reported(self):
        cases = {
            "duel: max": ("max: 1_0", "max: 9"),
            "vp: min is 1": ("min: 2", "min: 1"),
            "crown: type is integer": (".boolean(key", ".integer(key"),
            "keys missing from the app: debt": ('EndStateField.integer(key: "debt", label: "Debt"),', ""),
            "keys missing from the app: ach_win": ('slug: "ach_win"', 'slug: "vp"'),
            "identities missing from the app: blue": ('["red", "blue"]', '["red"]'),
            "variants missing from the app: extra": ('variantOptions: ["extra"],', ""),
            "scoreFormula is": ('"debt": -1', '"debt": 1'),
            "displayName is": ("Game, 2nd", "Game, 3rd"),
            "vp label is 'Points', schema says 'VP'": ('label: "VP"', 'label: "Points"'),
            "crown group is None": (', group: "A (b)"', ""),
            "supportsTeams is True": ("supportsTeams: false", "supportsTeams: true"),
            "requiredVariantCount is 1": ('variantOptions: ["extra"],', 'variantOptions: ["extra"], requiredVariantCount: 1,'),
            "ach_win name is 'Won'": ('name: "Win"', 'name: "Won"'),
            "yearPublished is 2013": ("yearPublished: 2012", "yearPublished: 2013"),
            "not listed in `bundled`": ("= [duel]", "= []"),
        }
        for expected, (old, new) in cases.items():
            with self.subTest(expected):
                errors, _ = self.check(swift=self.swap(old, new))
                self.assertTrue(any(expected.removeprefix("duel: ") in e for e in errors), errors)

    def test_missing_and_unknown_games(self):
        errors, warnings = self.check(swift=self.swap('slug: "duel"', 'slug: "other"'))
        self.assertEqual(len(errors), 1, errors)
        # A game the app does not bundle is fine: it comes from the server.
        self.assertEqual(len(warnings), 1, warnings)

    def test_non_literal_fields_fail_loudly(self):
        self.assert_error("not a plain literal", swift=self.swap('["red", "blue"]', "colors"))
        self.assert_error("not a plain literal", swift=self.swap(
            "endStateFields: [", "endStateFields: shared + ["))

    def test_no_definitions_is_an_error(self):
        errors, _ = self.check(swift="struct Nothing {}")
        self.assertTrue(errors)

    def test_schema_without_minimum_only_warns(self):
        def edit(_, player):
            del player["end_state"]["properties"]["debt"]["minimum"]
        errors, warnings = self.check(edit=edit)
        self.assertEqual((errors, len(warnings)), ([], 1))

    def test_formulas_are_skipped_until_the_app_has_them(self):
        swift = self.swap('scoreFormula: ["vp": 1, "debt": -1, "crown": 2],', "")
        self.assert_error("scoreFormula is None", swift=swift)
        errors, warnings = self.check(swift=swift.replace("scoreFormula", "x"))
        self.assertEqual((errors, len(warnings)), ([], 1))


if __name__ == "__main__":
    unittest.main()
