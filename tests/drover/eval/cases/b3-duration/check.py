import sys; sys.path.insert(0, __import__('os').environ['EVAL_DIR'])
from checklib import *
ok, out = hidden_tests("""
import unittest
from tinylib.duration import parse_duration
class H(unittest.TestCase):
    def test(self):
        self.assertEqual(parse_duration('1h30m'), 5400)
        self.assertEqual(parse_duration('2m5s'), 125)
        self.assertEqual(parse_duration('1h2m3s'), 3723)
        self.assertEqual(parse_duration('45s'), 45)
        for bad in ['', 'soon', '1x', 'h1', '1h 30m']:
            with self.assertRaises(ValueError):
                parse_duration(bad)
""")
v, vout = visible_tests()
done(ok and v, out + vout)
