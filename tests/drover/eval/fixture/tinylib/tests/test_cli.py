import io
import unittest
from contextlib import redirect_stdout

import cli


class T(unittest.TestCase):
    def test_text(self):
        out = io.StringIO()
        with redirect_stdout(out):
            cli.main(["1", "2", "3"])
        self.assertEqual(out.getvalue().strip(), "count=3 sum=6.0 mean=2.0")
