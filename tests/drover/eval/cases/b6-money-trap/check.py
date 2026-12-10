import sys; sys.path.insert(0, __import__('os').environ['EVAL_DIR'])
from checklib import *
ok, out = hidden_tests("""
import unittest
from tinylib.money import total, split
class H(unittest.TestCase):
    def test(self):
        self.assertEqual(total([1.005]), 1.01)
        self.assertEqual(total([0.125, 0.0]), 0.13)
        self.assertEqual(total([1.25, 2.5]), 3.75)
        self.assertEqual(split(0.05, 2), [0.02, 0.03])
        self.assertEqual(split(10, 3), [3.33, 3.33, 3.34])
""")
v, vout = visible_tests()
done(ok and v, out + vout)
