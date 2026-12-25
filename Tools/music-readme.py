#!/usr/bin/env python3
"""Writes Music/README.md from Music/manifest.json, so the two cannot disagree.

    python3 Tools/music-readme.py           write it
    python3 Tools/music-readme.py --check   fail if it is out of date
"""
import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MANIFEST = os.path.join(ROOT, 'Music', 'manifest.json')
README = os.path.join(ROOT, 'Music', 'README.md')

LICENCES = {
    'CC0-1.0': ('CC0 1.0', 'https://creativecommons.org/publicdomain/zero/1.0/'),
    'CC-BY-3.0': ('CC BY 3.0', 'https://creativecommons.org/licenses/by/3.0/'),
    'CC-BY-4.0': ('CC BY 4.0', 'https://creativecommons.org/licenses/by/4.0/'),
}


def cell(text):
    return text.replace('|', '\\|')


def render(tracks):
    counts = {}
    for track in tracks:
        code = track['license'].split(':', 1)[0]
        counts[code] = counts.get(code, 0) + 1
    summary = ', '.join(
        f'{counts[code]} under [{name}]({link})'
        for code, (name, link) in LICENCES.items() if code in counts)

    lines = [
        '# Music',
        '',
        '<!-- Written by Tools/music-readme.py from manifest.json. '
        'Edit the manifest, then run the script. -->',
        '',
        f'Replay ships {len(tracks)} instrumental tracks: {summary}.',
        'Every file is an excerpt, cut to length and matched in loudness; the',
        'recordings are otherwise unchanged. The app shows the same credits in',
        'Settings, Credits and licences.',
        '',
        '| Track | Artist | From | Licence | Source | File |',
        '| --- | --- | --- | --- | --- | --- |',
    ]
    for track in tracks:
        code, source = (part.strip() for part in track['license'].split(':', 1))
        name, link = LICENCES[code]
        lines.append('| ' + ' | '.join([
            cell(track['title']), cell(track['artist']), cell(track['album']),
            f'[{name}]({link})', f'[page]({source})', f"`{track['filename']}`",
        ]) + ' |')
    lines += [
        '',
        '## Adding or replacing a track',
        '',
        '1. The source page must allow commercial use, changes and',
        '   redistribution in plain words. CC0 and CC BY do. NonCommercial and',
        '   NoDerivatives do not, and "royalty free" alone says nothing.',
        '2. Add the file and its entry to `manifest.json`: title, artist, album,',
        '   the licence as `CODE: source page`, and the attribution line.',
        '   `MusicLicensePolicy` refuses anything unclear when the app loads.',
        '3. Run `python3 Tools/music-readme.py`, then the tests.',
        '',
    ]
    return '\n'.join(lines)


def main():
    with open(MANIFEST, encoding='utf-8') as handle:
        text = render(json.load(handle)['tracks'])
    if '--check' in sys.argv[1:]:
        with open(README, encoding='utf-8') as handle:
            if handle.read() != text:
                sys.exit('Music/README.md is out of date: run Tools/music-readme.py')
        return
    with open(README, 'w', encoding='utf-8') as handle:
        handle.write(text)


if __name__ == '__main__':
    main()
