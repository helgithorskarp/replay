#!/usr/bin/env python3
"""THE REAL APP, IN A SIMULATOR, OVER A FOLDER OF PHOTOGRAPHS.

    python3 Tools/simmirror/simmirror.py <out dir> <library dir>

`<library dir>` holds `index.json` (a persisted Replay index, or anything with
an `assets` array of AssetRecords) and `frames/<asset uuid>.jpg`, with
`<asset uuid>.mov` beside it for a clip that should move.

Why it exists. A simulator has no library worth looking at. This copies the tree
and swaps `PhotoLibraryAdapter` for `FolderPhotoLibrary.swift`, which has the same
interface, and NOTHING ELSE, so every view, every animation and every line of
`AppModel` on the screen is the shipping one.

Vision does not run truthfully in a simulator and takes seconds to
fail, so a photograph the index has signals for is read from there: the same
answer the phone gave, at once. One without them gets the stand-in, so judge
layout, motion and flow here and never the grouping of a library read that way.
What a crop may not lose and who smiles is answered the same way, when the app
asks for it.

It never writes inside the repository.
"""
import json
import os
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

    swapped = ['PhotoLibraryAdapter.swift', 'VisionAdapter.swift', 'MainThreadWatch.swift',
               'FramingReader.swift', 'ExpressionReader.swift']
    # The Qwen folder is git-ignored and nothing reads it, but a checkout that
    # still has it on disk would copy 2.9 GB into every mirror.
    sync(f'{ROOT}/ReplayApp', f'{out}/ReplayApp',
         'Qwen3-VL-4B-Instruct-4bit', *swapped)
    sync(f'{ROOT}/Sources/ReplayCore', f'{out}/Sources/ReplayCore')
    sync(f'{ROOT}/Music', f'{out}/Music')
    for tests in ('ReplayAppTests', 'ReplayUITests'):
        sync(f'{ROOT}/{tests}', f'{out}/{tests}')
    sync(f'{ROOT}/Replay.xcodeproj', f'{out}/Replay.xcodeproj',
         'xcuserdata')
    write(f'{out}/Package.swift', PACKAGE)

    adapter = open(f'{HERE}/FolderPhotoLibrary.swift').read()
    write(f'{out}/ReplayApp/Adapters/PhotoLibraryAdapter.swift',
          adapter.replace('__REPLAY_LIBRARY__', library))
    write(f'{out}/ReplayApp/Debug/MainThreadWatch.swift',
          open(f'{HERE}/MainThreadWatch.swift').read())

    vision = open(f'{ROOT}/ReplayApp/Adapters/VisionAdapter.swift').read()
    opening = '        let raw = try await analyze(image)\n'
    if vision.count(opening) != 1:
        sys.exit('VisionAdapter.scoreImage no longer opens the way it did')
    reader = '        reader: WordReader = WordReader(),\n'
    if vision.count(reader) != 1:
        sys.exit('VisionAdapter no longer makes its reader the way it did')
    write(f'{out}/ReplayApp/Adapters/VisionAdapter.swift', vision.replace(
        opening,
        # What a test refuses is refused before the folder answers, and asked for a
        # second time like the rest (`analyze`).
        '        do { try refusal() } catch { try refusal() }\n'
        '        if let known = FolderReadings.analysis(\n'
        '            of: assetID, plate: Self.plate(of: image)\n'
        '        ) { return known }\n' + opening).replace(
        reader, '        reader: WordReader = FolderReadings.reader,\n'))

    for file, answer, known in (
        ('FramingReader.swift', 'PhotoFraming', 'framing(of: image)'),
        ('ExpressionReader.swift', 'FaceExpression', 'expression(in: image)'),
    ):
        measuring = open(f'{ROOT}/ReplayApp/Adapters/{file}').read()
        opening = f'    nonisolated static func read(_ image: CGImage) -> {answer}? {{\n'
        if measuring.count(opening) != 1:
            sys.exit(f'{file} no longer opens the way it did')
        write(f'{out}/ReplayApp/Adapters/{file}', measuring.replace(
            opening, opening
            + f'        if let known = FolderReadings.{known} {{ return known }}\n'))

    print(json.dumps({'mirror': out, 'library': library}))


if __name__ == '__main__':
    main()
