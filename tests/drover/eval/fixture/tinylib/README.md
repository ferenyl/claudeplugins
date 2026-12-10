# tinylib

Small helpers used by the reporting scripts: slugs, paging, durations, a minimal CSV reader and money rounding.

Run the tests with:

    python3 -m unittest

## Usage

`cli.py` prints count, sum and mean of the numbers it is given:

    python3 cli.py 1 2 3

Results are written so that other tools can recieve them on stdout.
