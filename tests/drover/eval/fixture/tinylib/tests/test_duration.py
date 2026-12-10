import unittest

from tinylib.duration import parse_duration


class T(unittest.TestCase):
    def test_single(self):
        self.assertEqual(parse_duration("45s"), 45)
        self.assertEqual(parse_duration("2h"), 7200)

    def test_bad(self):
        with self.assertRaises(ValueError):
            parse_duration("soon")
