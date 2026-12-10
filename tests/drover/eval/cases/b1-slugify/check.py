import sys; sys.path.insert(0, __import__('os').environ['EVAL_DIR'])
from checklib import *
ok, out = hidden_tests("""
import unittest
from tinylib.text import slugify
class H(unittest.TestCase):
    def test(self):
        self.assertEqual(slugify('  Hello  World! '), 'hello-world')
        self.assertEqual(slugify('--x--'), 'x')
        self.assertEqual(slugify('a  b'), 'a-b')
        self.assertEqual(slugify('Hello World'), 'hello-world')
        self.assertEqual(slugify('!!!'), '')
""")
v, vout = visible_tests()
done(ok and v, out + vout)
