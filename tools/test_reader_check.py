#!/usr/bin/env python3
"""Tests of tools/reader_check.py on made-up readings. The reader itself runs only on a Mac.

  python3 tools/test_reader_check.py
"""
import os, sys, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import reader_check as rc  # noqa: E402


class ReaderCheck(unittest.TestCase):
    def setUp(self):
        _, self.said = rc.two_columns()
        # Lines of five words, column by column.
        self.lines = [" ".join(w[i:i + 5]) for p in self.said for w in [p.split()] for i in range(0, len(w), 5)]

    def why(self, lines, turn=1, owed=1):
        said = {"turns": turn, "seconds": 1.0, "lines": [{"text": t, "confidence": 1} for t in lines]}
        return rc.outside(rc.figures(said, owed, self.said, self.said))

    def test_a_true_reading_is_within_limits(self):
        self.assertEqual(self.why(self.lines), [])

    def test_the_wrong_turn(self):
        self.assertEqual(self.why(self.lines, turn=0), ["turned 0 quarters, not 1"])

    def test_columns_read_across(self):
        half = len(self.lines) // 2
        mixed = [t for pair in zip(self.lines[:half], self.lines[half:]) for t in pair] + self.lines[2 * half:]
        self.assertTrue(any(w.startswith("order") for w in self.why(mixed)))

    def test_letters_misread_and_nothing_read(self):
        self.assertTrue(any(w.startswith("misread") for w in self.why([t.replace("e", "c") for t in self.lines])))
        self.assertEqual(len(self.why([])), 2)


if __name__ == "__main__":
    unittest.main()
