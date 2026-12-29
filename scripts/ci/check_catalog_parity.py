#!/usr/bin/env python3
"""Compare the app's bundled game catalog with the board-game-record schemas.

    python3 scripts/ci/check_catalog_parity.py [--record-repo ../board-game-record]

Reads every `GameDefinition(...)` literal in the app's Swift sources, wherever
the file lives, and compares slugs, years, identities, variants, end-state
keys, types, min/max, score formulas and the presentation x- keys with
games/<slug>/. Achievement conditions are not compared, since the app builds
them with code. Standard library only. Exits 0 when they agree, 1 on any
difference or on a definition it cannot read (a literal it cannot evaluate is
never silently skipped). A schema without a bundled definition is only a
warning: the app gets that game from the server.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path

APP_REPO = Path(__file__).resolve().parents[2]


# --- Reading Swift literals ------------------------------------------------

class Unreadable(Exception):
    pass


@dataclass
class Call:
    """`Name(label: value, ...)`; `.integer(...)` is a Call named "integer"."""
    name: str
    args: list[tuple[str | None, object]]

    def get(self, label: str, default: object = None) -> object:
        for name, value in self.args:
            if name == label:
                return value
        return default


@dataclass
class Opaque:
    """An expression that is not a plain literal, kept as source text."""
    text: str


TOKEN = re.compile(
    r"""\s+ | //[^\n]*
      | (?P<string>"(?:\\.|[^"\\\n])*")
      | (?P<number>\d[\d_]*(?:\.\d+)?)
      | (?P<ident>`?[A-Za-z_]\w*`?)
      | (?P<punct>.)""",
    re.VERBOSE | re.DOTALL,
)
SIMPLE_ESCAPES = {'\\"': '"', "\\\\": "\\", "\\n": "\n", "\\t": "\t", "\\'": "'"}


def tokenize(source: str) -> list[tuple[str, str]]:
    tokens: list[tuple[str, str]] = []
    pos = 0
    while pos < len(source):
        if source.startswith("/*", pos):  # Swift block comments nest
            depth, pos = 1, pos + 2
            while pos < len(source) and depth:
                if source.startswith("/*", pos):
                    depth, pos = depth + 1, pos + 2
                elif source.startswith("*/", pos):
                    depth, pos = depth - 1, pos + 2
                else:
                    pos += 1
            continue
        if source.startswith('"""', pos):
            end = source.find('"""', pos + 3)
            end = len(source) if end < 0 else end + 3
            tokens.append(("multiline", source[pos:end]))
            pos = end
            continue
        match = TOKEN.match(source, pos)
        assert match
        if match.lastgroup:
            tokens.append((match.lastgroup, match.group()))
        pos = match.end()
    return tokens


OPEN, CLOSE = {"(", "[", "{"}, {")", "]", "}"}


def closing(tokens: list, start: int) -> int:
    """Index of the bracket that closes the one at `start`."""
    depth = 0
    for i in range(start, len(tokens)):
        kind, text = tokens[i]
        if kind == "punct" and text in OPEN:
            depth += 1
        elif kind == "punct" and text in CLOSE:
            depth -= 1
            if depth == 0:
                return i
    raise Unreadable("unbalanced brackets")


def split(tokens: list, separator: str) -> list[list]:
    """Split on top-level separators, ignoring a trailing one."""
    parts: list[list] = [[]]
    depth = 0
    for token in tokens:
        kind, text = token
        if kind == "punct":
            if text in OPEN:
                depth += 1
            elif text in CLOSE:
                depth -= 1
            elif text == separator and depth == 0:
                parts.append([])
                continue
        parts[-1].append(token)
    if not parts[-1]:
        parts.pop()
    return parts


def parse_args(tokens: list) -> list[tuple[str | None, object]]:
    args: list[tuple[str | None, object]] = []
    for part in split(tokens, ","):
        if len(part) > 1 and part[0][0] == "ident" and part[1] == ("punct", ":"):
            args.append((part[0][1].strip("`"), parse_value(part[2:])))
        else:
            args.append((None, parse_value(part)))
    return args


def parse_value(tokens: list) -> object:
    opaque = Opaque(" ".join(text for _, text in tokens))
    if not tokens:
        return opaque
    if len(tokens) == 1:
        kind, text = tokens[0]
        if kind == "string":
            escapes = re.findall(r"\\.", text)
            if any(e not in SIMPLE_ESCAPES for e in escapes):
                return opaque
            return re.sub(r"\\.", lambda m: SIMPLE_ESCAPES[m.group()], text[1:-1])
        if kind == "number" and "." not in text:
            return int(text.replace("_", ""))
        if kind == "ident" and text in ("nil", "true", "false"):
            return {"nil": None, "true": True, "false": False}[text]
        return opaque
    if len(tokens) == 2 and tokens[0] == ("punct", "-") and tokens[1][0] == "number":
        value = parse_value(tokens[1:])
        return -value if isinstance(value, int) else opaque

    first, last = tokens[0], len(tokens) - 1
    if first == ("punct", "[") and closing(tokens, 0) == last:
        inner = tokens[1:-1]
        if inner == [("punct", ":")]:
            return {}
        parts = split(inner, ",")
        pairs = [split(p, ":") for p in parts]
        if pairs and all(len(p) == 2 for p in pairs):
            result = {}
            for key_tokens, value_tokens in pairs:
                key = parse_value(key_tokens)
                if not isinstance(key, str) or key in result:
                    return opaque
                result[key] = parse_value(value_tokens)
            return result
        return [parse_value(p) for p in parts]

    # `.name(...)`, `Name(...)` or `Type.name(...)` spanning the whole expression.
    i = 0
    while i < last and (tokens[i][0] == "ident" or tokens[i] == ("punct", ".")):
        i += 1
    if i and tokens[i] == ("punct", "(") and tokens[i - 1][0] == "ident" and closing(tokens, i) == last:
        return Call(tokens[i - 1][1], parse_args(tokens[i + 1:-1]))
    return opaque


# --- Catalog model ---------------------------------------------------------

@dataclass
class Field:
    type: str
    min: int | None = None
    max: int | None = None


@dataclass
class Game:
    slug: str
    year: int | None
    identities: list[str]
    variants: list[str]
    fields: dict[str, Field]
    formula: dict[str, int]
    achievements: list[str] = field(default_factory=list)
    # What players see, by description, e.g. "vp label" -> "Victory Points".
    shown: dict[str, object] = field(default_factory=dict)


def expect(value: object, kind: type | tuple, what: str) -> object:
    if not isinstance(value, kind) or (isinstance(value, bool) and kind is not bool):
        text = value.text if isinstance(value, Opaque) else repr(value)
        raise Unreadable(f"{what}: not a plain literal: {text[:100]}")
    return value


def strings(value: object, what: str) -> list[str]:
    items = [expect(v, str, what) for v in expect(value, list, what)]
    duplicates = sorted({v for v in items if items.count(v) > 1})
    if duplicates:
        raise Unreadable(f"{what}: duplicate entries {duplicates}")
    return items


def optional_int(value: object, what: str) -> int | None:
    return None if value is None else expect(value, int, what)


def label_from_key(key: str) -> str:
    """Same rule as labelFromKey in the server's GamePresentation.kt."""
    return " ".join("VP" if w == "vp" else w[:1].upper() + w[1:] for w in key.split("_"))


FLAGS = {"supportsTeams": "x-teams", "supportsElimination": "x-elimination",
         "isCooperative": "x-cooperative"}


def shown_from_call(call: Call) -> dict[str, object]:
    shown = {name: call.get(name, False) for name in FLAGS}
    shown["displayName"] = call.get("displayName")
    shown["requiredVariantCount"] = call.get("requiredVariantCount")
    for item in call.get("endStateFields"):
        shown[f"{item.get('key')} label"] = item.get("label")
        shown[f"{item.get('key')} group"] = item.get("group")
    for item in call.get("achievements", []):
        for member in ("name", "description"):
            shown[f"{item.get('slug')} {member}"] = item.get(member)
    for what, value in shown.items():
        if isinstance(value, (Opaque, Call)):
            expect(value, str, what)
    return shown


def shown_from_schemas(slug: str, base: dict, schemas: list[dict], keys: list[str]) -> dict[str, object]:
    shown = {name: base.get(key, False) for name, key in FLAGS.items()}
    title = base.get("title", "").split(" — ")[0].strip()
    shown["displayName"] = base.get("x-display-name") or title or label_from_key(slug.replace("-", "_"))
    shown["requiredVariantCount"] = base.get("x-required-variant-count")
    labels, groups = {}, {}
    for schema in schemas:
        labels |= schema.get("x-field-labels", {})
        groups |= {k: name for name, members in schema.get("x-field-groups", {}).items() for k in members}
    for key in keys:
        shown[f"{key} label"] = labels.get(key) or label_from_key(key)
        shown[f"{key} group"] = groups.get(key)
    for item in base.get("x-achievements", []):
        for member in ("name", "description"):
            shown[f"{item['slug']} {member}"] = item[member]
    return shown


def game_from_call(call: Call, slug: str) -> Game:
    fields: dict[str, Field] = {}
    for item in expect(call.get("endStateFields", Opaque("missing")), list, "endStateFields"):
        item = expect(item, Call, "endStateFields entry")
        key = expect(item.get("key", Opaque("missing key")), str, "end-state key")
        if key in fields:
            raise Unreadable(f"endStateFields: duplicate key {key!r}")
        if item.name == "integer":
            # `min` defaults to 0 in EndStateField.integer.
            fields[key] = Field("integer", optional_int(item.get("min", 0), f"{key} min"),
                                optional_int(item.get("max"), f"{key} max"))
        elif item.name == "boolean":
            fields[key] = Field("boolean")
        else:
            raise Unreadable(f"end-state field {key!r} has unknown kind .{item.name}")

    achievements = [
        expect(expect(a, Call, "achievements entry").get("slug"), str, "achievement slug")
        for a in expect(call.get("achievements", []), list, "achievements")
    ]
    formula = call.get("scoreFormula")
    if formula is not None:
        for key, value in expect(formula, dict, "scoreFormula").items():
            expect(value, int, f"scoreFormula {key}")
    return Game(
        slug=slug,
        year=optional_int(call.get("yearPublished"), "yearPublished"),
        identities=strings(call.get("identityOptions", []), "identityOptions"),
        variants=strings(call.get("variantOptions", []), "variantOptions"),
        fields=fields,
        formula=formula or {},
        achievements=achievements,
        shown=shown_from_call(call),
    )


@dataclass
class SwiftCatalog:
    games: list[Game] = field(default_factory=list)
    errors: list[str] = field(default_factory=list)
    has_formulas: bool = False


def read_swift(root: Path) -> SwiftCatalog:
    catalog = SwiftCatalog()
    for path in sorted(root.rglob("*.swift")):
        source = path.read_text(encoding="utf-8")
        if "GameDefinition" not in source:
            continue
        tokens = tokenize(source)
        catalog.has_formulas |= ("ident", "scoreFormula") in tokens
        listed: set[str] | None = None
        named: dict[str, str] = {}
        for i in range(len(tokens) - 1):
            # `static let bundled: [GameDefinition] = [a, b, ...]`
            if [t for _, t in tokens[i:i + 8]] == ["let", "bundled", ":", "[", "GameDefinition", "]", "=", "["]:
                body = tokens[i + 8:closing(tokens, i + 7)]
                listed = {text for kind, text in body if kind == "ident"}
            if tokens[i:i + 2] != [("ident", "GameDefinition"), ("punct", "(")]:
                continue
            call = Call("GameDefinition", parse_args(tokens[i + 2:closing(tokens, i + 1)]))
            slug = call.get("slug")
            if not isinstance(slug, str):
                # Not a catalog literal. If it is one, its slug shows up as missing.
                print(f"note: {path.name}: skipped a GameDefinition(...) without a literal slug")
                continue
            if i >= 2 and tokens[i - 1] == ("punct", "="):
                named[tokens[i - 2][1]] = slug
            try:
                catalog.games.append(game_from_call(call, slug))
            except Unreadable as e:
                catalog.errors.append(f"{slug}: cannot read {path.name}: {e}")
        if listed is not None:
            for name, slug in named.items():
                if name not in listed:
                    catalog.errors.append(f"{slug}: `{name}` is defined but not listed in `bundled`")
    return catalog


def read_schemas(root: Path) -> tuple[dict[tuple[str, int | None], Game], list[str]]:
    """Games keyed by (slug, folder year). Variant schemas are unioned in."""
    games: dict[tuple[str, int | None], Game] = {}
    errors: list[str] = []
    for folder in sorted(p for p in (root / "games").iterdir() if p.is_dir()):
        match = re.fullmatch(r"(.+?)(?:\.(\d{4}))?", folder.name)
        assert match
        slug, year = match[1], int(match[2]) if match[2] else None
        base = folder / f"{slug}.schema.json"
        if not base.is_file():
            errors.append(f"{slug}: no base schema at {base}")
            continue
        variant_paths = [p for p in sorted(folder.glob("*.schema.json")) if p != base]
        game = Game(slug, year, [], [p.name.removesuffix(".schema.json") for p in variant_paths], {}, {})
        loaded = [(p, json.loads(p.read_text(encoding="utf-8"))) for p in [base, *variant_paths]]
        # A folder's year wins over the schema's, as on the server.
        game.year = year or loaded[0][1].get("x-year-published")
        for path, schema in loaded:
            game.formula.update(schema.get("x-score-formula", {}))
            player = (schema.get("properties", {}).get("players", {})
                      .get("items", {}).get("properties", {}))
            game.identities += player.get("identity", {}).get("enum", [])
            end_state = player.get("end_state", {})
            specs = end_state.get("properties", {})
            keys = end_state.get("propertyNames", {}).get("enum", [])
            for key in specs.keys() - set(keys):
                errors.append(f"{slug}: {path.name}: {key!r} is not in propertyNames.enum")
            for key in keys:
                spec = specs.get(key)
                if spec is None or spec.get("type") not in ("integer", "boolean"):
                    errors.append(f"{slug}: {path.name}: {key!r} has no integer/boolean type")
                    continue
                game.fields[key] = Field(spec["type"], spec.get("minimum"), spec.get("maximum"))
        game.achievements = [a["slug"] for a in loaded[0][1].get("x-achievements", [])]
        game.shown = shown_from_schemas(slug, loaded[0][1], [s for _, s in loaded], list(game.fields))
        games[slug, year] = game
    return games, errors


# --- Comparison ------------------------------------------------------------

def diff_sets(what: str, app: set[str], schema: set[str]) -> list[str]:
    out = []
    if schema - app:
        out.append(f"{what} missing from the app: {', '.join(sorted(schema - app))}")
    if app - schema:
        out.append(f"{what} not in the schema: {', '.join(sorted(app - schema))}")
    return out


def compare(app: Game, schema: Game, check_formula: bool) -> tuple[list[str], list[str]]:
    errors, warnings = [], []
    if app.year != schema.year:
        errors.append(f"yearPublished is {app.year}, the schema says {schema.year}")
    errors += diff_sets("identities", set(app.identities), set(schema.identities))
    errors += diff_sets("variants", set(app.variants), set(schema.variants))
    # Achievements are written into end_state as booleans under their slug, so
    # they count as app keys even though endStateFields does not list them.
    errors += diff_sets("end-state keys", set(app.fields) | set(app.achievements), set(schema.fields))

    for slug in app.achievements:
        if slug in schema.fields and schema.fields[slug].type != "boolean":
            errors.append(f"achievement {slug}: schema type is {schema.fields[slug].type}, not boolean")
    for key in sorted(app.fields.keys() & schema.fields.keys()):
        ours, theirs = app.fields[key], schema.fields[key]
        if ours.type != theirs.type:
            errors.append(f"{key}: type is {ours.type}, schema says {theirs.type}")
            continue
        if ours.type == "boolean":
            continue
        if ours.max != theirs.max:
            errors.append(f"{key}: max is {ours.max}, schema says {theirs.max}")
        if ours.min != theirs.min:
            message = f"{key}: min is {ours.min}, schema says {theirs.min}"
            # Swift's `min` is a plain Int, so "no minimum" cannot be written.
            (warnings if theirs.min is None else errors).append(message)
    errors += diff_sets("achievements", set(app.achievements), set(schema.achievements))
    for what in sorted(app.shown.keys() & schema.shown.keys()):
        if app.shown[what] != schema.shown[what]:
            errors.append(f"{what} is {app.shown[what]!r}, schema says {schema.shown[what]!r}")
    if check_formula and app.formula != schema.formula:
        errors.append(f"scoreFormula is {app.formula or None}, schema says {schema.formula or None}")
    return errors, warnings


def run(app_root: Path, record_root: Path) -> tuple[list[str], list[str], int]:
    catalog = read_swift(app_root)
    schemas, errors = read_schemas(record_root)
    errors += catalog.errors
    warnings: list[str] = []
    if not catalog.games and not catalog.errors:
        return errors + [f"no GameDefinition(...) literals found under {app_root}"], warnings, 0
    if not catalog.has_formulas and any(g.formula for g in schemas.values()):
        warnings.append("the app has no scoreFormula yet; score formulas were not compared")

    unread = {e.split(":", 1)[0] for e in catalog.errors}
    matched = set()
    for game in catalog.games:
        # A year-tagged folder wins over the bare one when both exist.
        key = next((k for k in ((game.slug, game.year), (game.slug, None)) if k in schemas), None)
        if key is None:
            same_slug = [k for k in schemas if k[0] == game.slug]
            key = same_slug[0] if len(same_slug) == 1 else None
        if key is None:
            errors.append(f"{game.slug}: no games/{game.slug}/ folder in board-game-record")
            continue
        if key in matched:
            errors.append(f"{game.slug}: defined more than once in the app")
            continue
        matched.add(key)
        bad, soft = compare(game, schemas[key], catalog.has_formulas)
        errors += [f"{game.slug}: {m}" for m in bad]
        warnings += [f"{game.slug}: {m}" for m in soft]
    for slug, year in schemas.keys() - matched:
        if slug not in unread:
            warnings.append(f"{slug}: not bundled; the app needs the server to show it")
    return sorted(errors), sorted(warnings), len(matched)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--app-sources", type=Path, default=APP_REPO / "BoardGameApp")
    parser.add_argument("--record-repo", type=Path, default=APP_REPO.parent / "board-game-record")
    args = parser.parse_args()
    if not (args.record_repo / "games").is_dir():
        print(f"error: no games/ folder in {args.record_repo}", file=sys.stderr)
        return 2

    errors, warnings, count = run(args.app_sources, args.record_repo)
    annotate = os.environ.get("GITHUB_ACTIONS") == "true"
    for level, messages in (("warning", warnings), ("error", errors)):
        for message in messages:
            print(f"::{level}::{message}" if annotate else f"{level}: {message}")
    print(f"{count} games compared, {len(errors)} error(s), {len(warnings)} warning(s)")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
