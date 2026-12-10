import sys; sys.path.insert(0, __import__('os').environ['EVAL_DIR'])
from checklib import *
src = open(PROJ + "/tinylib/csvmini.py").read()
ok, out = hidden_tests(r'''
import unittest
from tinylib.csvmini import parse_line
class H(unittest.TestCase):
    def test(self):
        self.assertEqual(parse_line('a,"b, c",d'), ['a', 'b, c', 'd'])
        self.assertEqual(parse_line('"say ""hi""",x'), ['say "hi"', 'x'])
        self.assertEqual(parse_line('a, b,c'), ['a', 'b', 'c'])
        self.assertEqual(parse_line('""'), [''])
''')
v, vout = visible_tests()
done(ok and v and "import csv" not in src, out + vout)
