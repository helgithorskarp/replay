#!/usr/bin/env python3
"""THE REAL APP, IN A SIMULATOR, OVER A FOLDER OF PHOTOGRAPHS.

    python3 Tools/simmirror/simmirror.py <out dir> <library dir>

`<library dir>` holds `index.json` (a persisted Replay index, or anything with
an `assets` array of AssetRecords) and `frames/<asset uuid>.jpg`.

Why it exists. The app cannot be looked at off a phone for two reasons, and
neither of them is the app: a simulator has no library worth looking at, and the
globe's shader needs the offline Metal compiler. This copies the tree and swaps
those two edges and NOTHING ELSE, so every view, every animation and every line
of `AppModel` on the screen is the shipping one:

  * `PhotoLibraryAdapter`  -> `FolderPhotoLibrary.swift`, same interface
  * `Globe.metal`          -> compiled from source at launch

It never writes inside the repository. Vision does not run truthfully in a
simulator (PITFALLS), so judge layout, motion and flow here, never grouping —
seed the container with a real index and the grouping is the real one.
"""
import json
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))

PACKAGE = '''// swift-tools-version: 6.2
import PackageDescription
let package = Package(
    name: "Replay",
    platforms: [.macOS(.v15), .iOS(.v26)],
    products: [.library(name: "ReplayCore", targets: ["ReplayCore"])],
    targets: [.target(name: "ReplayCore", path: "Sources/ReplayCore")]
)
'''


def sync(source, target, *excludes):
    os.makedirs(target, exist_ok=True)
    subprocess.run(
        ['rsync', '-a', '--delete']
        + [f'--exclude={e}' for e in excludes]
        + [source.rstrip('/') + '/', target.rstrip('/') + '/'], check=True)


def write(path, text):
    """Only when it changed, so an unedited file keeps its build products."""
    if os.path.exists(path) and open(path).read() == text:
        return
    with open(path, 'w') as handle:
        handle.write(text)


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    out, library = map(os.path.abspath, sys.argv[1:3])
    if os.path.commonpath([out, ROOT]) == ROOT:
        sys.exit('the mirror goes outside the repository')
    if not os.path.exists(os.path.join(library, 'index.json')):
        sys.exit(f'{library}/index.json is missing')

    swapped = ['PhotoLibraryAdapter.swift', 'GlobeRenderer.swift']
    # The Qwen folder is git-ignored and nothing reads it, but a checkout that
    # still has it on disk would copy 2.9 GB into every mirror.
    sync(f'{ROOT}/ReplayApp', f'{out}/ReplayApp',
         'Qwen3-VL-4B-Instruct-4bit', *swapped)
    sync(f'{ROOT}/Sources/ReplayCore', f'{out}/Sources/ReplayCore')
    sync(f'{ROOT}/Music', f'{out}/Music')
    for tests in ('ReplayAppTests', 'ReplayUITests'):
        sync(f'{ROOT}/{tests}', f'{out}/{tests}')
    sync(f'{ROOT}/Replay.xcodeproj', f'{out}/Replay.xcodeproj',
         'project.pbxproj', 'xcuserdata')
    write(f'{out}/Package.swift', PACKAGE)

    adapter = open(f'{HERE}/FolderPhotoLibrary.swift').read()
    write(f'{out}/ReplayApp/Adapters/PhotoLibraryAdapter.swift',
          adapter.replace('__REPLAY_LIBRARY__', library))

    globe = open(f'{ROOT}/ReplayApp/UI/Globe/GlobeRenderer.swift').read()
    shader = open(f'{ROOT}/ReplayApp/UI/Globe/Globe.metal').read()
    call = 'device.makeDefaultLibrary()'
    if globe.count(call) != 1:
        sys.exit('GlobeRenderer no longer loads its library where this expects')
    write(f'{out}/ReplayApp/UI/Globe/GlobeRenderer.swift',
          globe.replace(
              call, 'try? device.makeLibrary(source: globeSource, options: nil)')
          + '\nprivate let globeSource = #"""\n' + shader + '\n"""#\n')

    project = open(f'{ROOT}/Replay.xcodeproj/project.pbxproj').read()
    project, dropped = re.subn(
        r'^.*Globe\.metal in Sources.*\n', '', project, flags=re.M)
    write(f'{out}/Replay.xcodeproj/project.pbxproj', project)
    print(json.dumps({'mirror': out, 'library': library,
                      'project lines dropped': dropped}))


if __name__ == '__main__':
    main()
