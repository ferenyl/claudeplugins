import unittest

from tinylib.pager import page_count


class T(unittest.TestCase):
    def test_exact(self):
        self.assertEqual(page_count(20, 10), 2)
