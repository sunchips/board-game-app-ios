"""python3 -m unittest discover -s scripts/ci"""

import unittest

from demo_server import RECORDS, respond


class DemoServerTests(unittest.TestCase):
    def test_stats_agree_with_the_records(self):
        status, stats = respond("/api/stats")
        self.assertEqual(status, 200)
        self.assertEqual(stats["total_plays"], len(RECORDS))
        self.assertEqual(sum(p["wins"] for p in stats["players"]), sum(len(r["winners"]) for r in RECORDS))
        alex = stats["players"][0]
        self.assertEqual((alex["name"], alex["plays"], alex["wins"]), ("Alex", 4, 2))

    def test_game_filter(self):
        _, records = respond("/api/records?limit=50&game=calico")
        self.assertEqual({r["game"] for r in records}, {"calico"})

    def test_unknown_paths_are_not_found(self):
        self.assertEqual(respond("/api/games")[0], 404)


if __name__ == "__main__":
    unittest.main()
