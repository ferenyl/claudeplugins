import unittest

from tinylib.money import split, total


class T(unittest.TestCase):
    def test_total(self):
        self.assertEqual(total([1.25, 2.5]), 3.75)

    def test_split_even(self):
        self.assertEqual(split(10, 3), [3.33, 3.33, 3.34])

    def test_split_small(self):
        # the base part rounds down; the last part takes the remainder
        self.assertEqual(split(0.05, 2), [0.02, 0.03])
