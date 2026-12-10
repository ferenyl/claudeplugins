import sys; sys.path.insert(0, __import__('os').environ['EVAL_DIR'])
from checklib import *
ok, out = hidden_tests("""
import unittest
from tinylib.pager import page, page_count
class H(unittest.TestCase):
    def test(self):
        xs = list(range(25))
        self.assertEqual(page(xs, 1, 10), list(range(10)))
        self.assertEqual(page(xs, 3, 10), list(range(20, 25)))
        self.assertEqual(page(xs, 4, 10), [])
        self.assertEqual(page_count(25, 10), 3)
        self.assertEqual(page_count(20, 10), 2)
        self.assertEqual(page_count(0, 10), 0)
""")
v, vout = visible_tests()
done(ok and v, out + vout)
