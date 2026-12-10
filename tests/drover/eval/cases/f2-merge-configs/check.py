import sys; sys.path.insert(0, __import__('os').environ['EVAL_DIR'])
from checklib import *
ok, out = hidden_tests("""
import copy, unittest
from tinylib.config import merge_configs
class H(unittest.TestCase):
    def test(self):
        a = {'x': 1, 'n': {'a': 1, 'b': {'c': 1}}, 'l': [1, 2]}
        b = {'y': 2, 'n': {'b': {'d': 2}, 'e': 3}, 'l': [3]}
        a0, b0 = copy.deepcopy(a), copy.deepcopy(b)
        m = merge_configs(a, b)
        self.assertEqual(m, {'x': 1, 'y': 2, 'n': {'a': 1, 'b': {'c': 1, 'd': 2}, 'e': 3}, 'l': [3]})
        self.assertEqual((a, b), (a0, b0))
        m['n']['b']['c'] = 9
        self.assertEqual(a, a0)
        self.assertEqual(merge_configs({'k': {'z': 1}}, {'k': 5}), {'k': 5})
""")
v, vout = visible_tests()
done(ok and v, out + vout)
