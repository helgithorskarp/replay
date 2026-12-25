#!/usr/bin/env python3
"""Checks the App Store texts in docs/app-store.md against Apple's limits.

A text is the quote that follows a `<!-- limit N -->` line.
"""
import os
import re
import sys

PATH = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                    'docs', 'app-store.md')

failed = False
heading = ''
lines = open(PATH, encoding='utf-8').read().split('\n')
for number, line in enumerate(lines):
    if line.startswith('## '):
        heading = line[3:]
    limit = re.fullmatch(r'<!-- limit (\d+) -->', line)
    if not limit:
        continue
    quote = []
    for following in lines[number + 1:]:
        if not following.startswith('>'):
            break
        quote.append(following[1:].removeprefix(' '))
    length, most = len('\n'.join(quote)), int(limit.group(1))
    fits = 0 < length <= most
    failed |= not fits
    print(f"{'ok ' if fits else 'BAD'} {heading}: {length} of {most}")
sys.exit(failed)
