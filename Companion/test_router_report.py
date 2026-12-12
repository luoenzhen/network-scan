import tempfile
import unittest
from pathlib import Path
from router_report import convert


class CounterTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.a, self.b = [Path(temp.name) / n for n in ("a.csv", "b.csv")]
        self.write(self.a, "00", ["Laptop,100,300,", "TV,200,70,", "Gone,0,1,"])
        self.write(self.b, "01", ["Laptop,60000100,450,DNS;NAS", "TV,10,80,", "New,3,4,"])

    def write(self, file, minute, rows):
        file.write_text("time,name,downloadBytes,uploadBytes,services\n" +
                        "".join(f"2026-12-12T10:{minute}:00+10:00,{row}\n" for row in rows))

    def test_deltas_and_resets(self):
        data, skipped = convert(self.a, self.b, "Home")
        self.assertEqual(skipped, ["Gone", "New", "TV"])
        self.assertEqual(data["intervalSeconds"], 60)
        self.assertEqual(data["recordedAt"], "2026-12-12T00:01:00Z")
        self.assertEqual(data["clients"], [dict(name="Laptop", downloadBytes=60000000,
                                               uploadBytes=150, services=["DNS","NAS"])])

    def test_reversed_and_duplicate(self):
        with self.assertRaises(ValueError):
            convert(self.b, self.a, "Home")
        self.write(self.b, "01", ["Laptop,7,6,", "Laptop,5,4,"])
        with self.assertRaises(ValueError):
            convert(self.a, self.b, "Home")


if __name__ == "__main__":
    unittest.main()
