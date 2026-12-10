import sys; sys.path.insert(0, __import__('os').environ['EVAL_DIR'])
from checklib import *
ok, out = hidden_tests("""
import unittest
from tinylib.pager import page
class H(unittest.TestCase):
    def test(self):
        with self.assertRaisesRegex(ValueError, r'^page must be >= 1$'):
            page([1], 0, 10)
        with self.assertRaisesRegex(ValueError, r'^size must be > 0$'):
            page([1], 1, 0)
        self.assertEqual(page([1, 2, 3], 1, 2), [1, 2])
""")
v, vout = visible_tests()
done(ok and v, out + vout)
