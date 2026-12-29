#!/usr/bin/env python3
"""Serve made-up players, records and stats for the screenshot tests.

    python3 scripts/ci/demo_server.py [port]

Read-only and bound to localhost. It has no game list, so the app shows its
bundled games.
"""

import json
import sys
import uuid
from collections import Counter
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from itertools import combinations
from urllib.parse import parse_qs, urlparse

STAMP = "2026-06-01T12:00:00Z"
NAMES = ["Alex", "Bea", "Cam", "Dana"]


def make_id(kind: str, name: object) -> str:
    return str(uuid.uuid5(uuid.NAMESPACE_URL, f"demo/{kind}/{name}"))


PLAYERS = [
    {
        "id": make_id("player", name), "name": name, "email": f"{name.lower()}@example.com",
        "notes": "Always picks orange." if name == "Dana" else None,
        "is_self": name == "Alex", "created_at": STAMP, "updated_at": STAMP,
    }
    for name in NAMES
]


def catan(identity: str, settlements: int, cities: int, roads: int, vp: int, knights: int,
          road: bool = False, army: bool = False) -> tuple[str, dict]:
    return identity, {
        "settlements": settlements, "cities": cities, "roads": roads, "longest_road": road,
        "largest_army": army, "dev_card_vp": vp, "knights_played": knights,
    }


def calico(cats: int, buttons: int, goals: int) -> tuple[None, dict]:
    return None, {"cats_vp": cats, "buttons_vp": buttons, "design_goal_vp": goals}


def jaipur(seals: int, rupees: int, bonus: int, camels: int) -> tuple[None, dict]:
    return None, {"seals": seals, "total_rupees": rupees, "bonus_tokens": bonus, "camel_wins": camels}


def record(game: str, year: int, date: str, winners: list[int], results: list, notes: str | None = None) -> dict:
    return {
        "id": make_id("record", f"{game}/{date}"), "game": game, "year_published": year, "variants": [],
        "date": date, "player_count": len(results), "winners": winners, "notes": notes,
        "created_at": f"{date}T20:00:00Z",
        "players": [
            {
                "name": name, "email": None, "identity": identity, "team": None, "eliminated": None,
                "end_state": end_state, "saved_player_id": make_id("player", name),
            }
            for name, (identity, end_state) in zip(NAMES, results)
        ],
    }


# Newest first, like the real server.
RECORDS = [
    record("catan", 1995, "2026-05-30", [3], [
        catan("red", 3, 1, 9, 0, 1, road=True), catan("blue", 4, 1, 7, 0, 0),
        catan("white", 2, 2, 6, 1, 4, army=True), catan("orange", 2, 3, 5, 2, 2),
    ], "Dana revealed two hidden victory points at the end."),
    record("calico", 2020, "2026-05-24", [2], [calico(14, 12, 13), calico(11, 15, 10), calico(19, 12, 18)]),
    record("jaipur", 2009, "2026-05-17", [0], [jaipur(2, 174, 7, 2), jaipur(1, 161, 6, 1)]),
    record("calico", 2020, "2026-05-03", [0], [calico(17, 15, 14), calico(14, 9, 16)]),
]


def stats(records: list[dict]) -> dict:
    plays, wins, together, beat = Counter(), Counter(), Counter(), Counter()
    for r in records:
        names = [p["name"] for p in r["players"]]
        won = {names[i] for i in r["winners"]}
        plays.update(names)
        wins.update(won)
        for a, b in combinations(names, 2):
            together[a, b] += 1
            beat[a, b] += a in won
            beat[b, a] += b in won
    games = {}
    for r in records:
        games.setdefault(r["game"], []).append(r["date"])
    return {
        "total_plays": len(records),
        "games": [{"game": g, "plays": len(d), "last_played": max(d)} for g, d in games.items()],
        "players": [
            {
                "key": make_id("player", n), "saved_player_id": make_id("player", n), "name": n,
                "is_self": n == "Alex", "plays": plays[n], "wins": wins[n], "win_rate": wins[n] / plays[n],
            }
            for n in NAMES if plays[n]
        ],
        "head_to_head": [
            {
                "player_a": make_id("player", a), "player_b": make_id("player", b),
                "games_together": count, "wins_a": beat[a, b], "wins_b": beat[b, a],
            }
            for (a, b), count in together.items()
        ],
    }


def respond(target: str) -> tuple[int, object]:
    url = urlparse(target)
    game = parse_qs(url.query).get("game", [None])[0]
    records = [r for r in RECORDS if game in (None, r["game"])]
    if url.path == "/api/players":
        return 200, PLAYERS
    if url.path == "/api/records":
        return 200, records
    if url.path == "/api/stats":
        return 200, stats(records)
    return 404, {"status": 404, "error": "Not Found", "message": "Not part of the demo", "violations": []}


class Handler(BaseHTTPRequestHandler):
    def do_GET(self) -> None:
        status, body = respond(self.path)
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 18080
    ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
