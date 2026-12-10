import unittest

from tinylib.csvmini import parse_line


class T(unittest.TestCase):
    def test_plain(self):
        self.assertEqual(parse_line("a, b,c"), ["a", "b", "c"])
