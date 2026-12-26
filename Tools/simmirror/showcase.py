#!/usr/bin/env python3
"""THE APP'S PICTURES FOR ITS OWN PAGES: the App Store, the README.

    python3 Tools/simmirror/invent.py /tmp/invented --takes=24
    python3 Tools/simmirror/simmirror.py /tmp/replay-mirror /tmp/invented
    python3 Tools/simmirror/showcase.py /tmp/replay-mirror <simulator id> <out dir>

Builds the mirror and walks through the app once, from a first open to the end,
with 9:41 on the clock and a full battery: the earth while it reads, every post,
the end, Settings and Loved. Choosing among them is done by eye. The App Store
wants 1320 by 2868, which is what an iPhone 17 Pro Max gives.

The app on that simulator is replaced, and what it knew is forgotten. A phone
set to the United States shows 9:41, one set to most of Europe 09:41.
"""
import os
import re
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
APP = 'is.replay.app'


def simctl(*words, check=True):
    return subprocess.run(['xcrun', 'simctl', *words], check=check,
                          capture_output=True, text=True).stdout.strip()


def scheme(mirror):
    """The project's scheme runs the app's tests. This one runs the walk."""
    project = f'{mirror}/Replay.xcodeproj'
    folder = f'{project}/xcshareddata/xcschemes'
    ids = dict((name, key) for key, name in re.findall(
        r'([0-9A-F]{24}) /\* (\w+) \*/ = \{\s+isa = PBXNativeTarget',
        open(f'{project}/project.pbxproj').read()))
    text = open(f'{folder}/Replay.xcscheme').read()
    text = (text.replace(ids['ReplayAppTests'], ids['ReplayUITests'])
                .replace('ReplayAppTests', 'ReplayUITests'))
    with open(f'{folder}/Showcase.xcscheme', 'w') as handle:
        handle.write(text)


def main():
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    mirror, phone, out = sys.argv[1], sys.argv[2], os.path.abspath(sys.argv[3])
    os.makedirs(out, exist_ok=True)
    shutil.copy(f'{HERE}/ShowcaseUITests.swift', f'{mirror}/ReplayUITests/')
    scheme(mirror)
    xcodebuild = ['xcodebuild', '-project', f'{mirror}/Replay.xcodeproj',
                  '-scheme', 'Showcase', '-destination', f'id={phone}',
                  '-derivedDataPath', f'{mirror}/build', 'CODE_SIGNING_ALLOWED=NO',
                  # Unoptimised, choosing the posts takes fifty times as long.
                  'SWIFT_OPTIMIZATION_LEVEL=-O']
    subprocess.run([*xcodebuild, '-quiet', 'build-for-testing'], check=True)

    simctl('boot', phone, check=False)
    simctl('bootstatus', phone)
    simctl('uninstall', phone, APP, check=False)
    simctl('status_bar', phone, 'override', '--time', '9:41', '--dataNetwork', 'wifi',
           '--wifiBars', '3', '--cellularBars', '4', '--batteryState', 'discharging',
           '--batteryLevel', '100')
    done = subprocess.run(
        [*xcodebuild, '-quiet', 'test-without-building',
         '-parallel-testing-enabled', 'NO', '-collect-test-diagnostics', 'never',
         '-only-testing:ReplayUITests/ShowcaseUITests'],
        env={**os.environ, 'TEST_RUNNER_SHOWCASE_OUT': out})
    simctl('status_bar', phone, 'clear', check=False)
    print(f'{len(os.listdir(out))} pictures in {out}')
    sys.exit(done.returncode)


if __name__ == '__main__':
    main()
