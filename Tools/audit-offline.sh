#!/bin/sh
# Holds the app to its privacy sentences. Run it before every release.
#
#   Tools/audit-offline.sh                 the source
#   Tools/audit-offline.sh Replay.app      the source, and a built release app
#   Tools/audit-offline.sh --self-test     plants one breach at a time and
#                                          checks that each one is caught
#
# Comments are ignored; everything else in the app and in ReplayCore counts.
# An exception is one file, named below with its reason.
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
exec python3 - "$root" "$@" <<'PY'
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile

SWIFT = ('ReplayApp', 'Sources/ReplayCore')

# What reaches the network, and the one file that may name it.
NETWORK = [
    (r'\bimport\s+Network\b|\bNWPath\w*', 'reads the state of the network',
     # Asks whether this is Wi-Fi. It opens nothing.
     'ReplayApp/Infrastructure/DeferredFetchGate.swift'),
    (r'\bimport\s+StoreKit\b|\bProduct\.products\b|\bAppStore\.', 'talks to the App Store',
     # Created only when UnlockSwitch is on.
     'ReplayApp/Infrastructure/PurchaseStore.swift'),
    (r'\bisNetworkAccessAllowed\b', 'lets PhotoKit download from iCloud',
     'ReplayApp/Adapters/PhotoLibraryAdapter.swift'),
    (r'\bURLSession\b|\bNSURLSession\b|\bURLRequest\b|\bURLConnection\b|\bNSURLConnection\b'
     r'|\bNW(?:Connection|Listener|Browser|Endpoint)\b|\bCF(?:Network|Socket|Stream|HTTP\w*)\b'
     r'|\bgetaddrinfo\b|\bsocket\s*\(|\bgethostbyname\b', 'opens a connection', None),
    (r'\bimport\s+(?:WebKit|SafariServices|MapKit|CoreLocation|CloudKit|MultipeerConnectivity'
     r'|GameKit|UserNotifications|WeatherKit)\b|\bAsyncImage\b|\bCLGeocoder\b|\bMK\w*Request\b'
     r'|\bNSUbiquitous\w*|\bregisterForRemoteNotifications\b', 'uses an online service', None),
]
TRACKING = re.compile(
    r'\bimport\s+(?:AdSupport|AppTrackingTransparency|AdServices|MetricKit|Firebase\w*|Sentry\w*'
    r'|Mixpanel\w*|Amplitude\w*|AppsFlyer\w*|Adjust\w*|Segment\w*|Bugsnag\w*|TelemetryDeck\w*'
    r'|PostHog\w*|Facebook\w*|FBSDK\w*)|\bASIdentifierManager\b|\bidentifierForVendor\b'
    r'|\bSKAdNetwork\b|\bATTrackingManager\b')

# Web addresses. Apple's are allowed anywhere; a licence has to name its
# source, which Credits opens in the browser; the owner's two live in AppLinks.
ADDRESS = re.compile(r'https?://([^/\s"\'<>)\\]+)')
ADDRESS_FILES = {
    'ReplayApp/UI/Legal/AppLinks.swift': None,
    'ReplayApp/UI/Legal/Credits.swift': {'creativecommons.org'},
    'ReplayApp/UI/Legal/Notices.json': {
        'creativecommons.org', 'opendatacommons.org', 'www.geonames.org',
        'www.naturalearthdata.com', 'www.openstreetmap.org'},
    'Music/manifest.json': {
        'archive.org', 'www.scottbuckley.com.au', 'brokeforfree.bandcamp.com'},
}
# Who may open an address at all.
OPENS = re.compile(r'\bLink\s*\(|\bopenURL\b|\bUIApplication\.shared\.open\b')
OPENERS = {
    'ReplayApp/UI/SettingsView.swift',      # Contact
    'ReplayApp/UI/Legal/LegalViews.swift',  # Apple's agreement, the owner's two, licences
    'ReplayApp/UI/NoFeedViews.swift',       # this app's page in iPhone Settings
}

# Who may ask for the original files, and who fetches them.
SHARING = ('ReplayApp/Media/ExportService.swift', 'ReplayApp/Adapters/PhotoLibraryAdapter.swift')

# APIs Apple wants a reason for, and the category that states it.
REASONS = {
    'NSPrivacyAccessedAPICategoryUserDefaults': r'\bUserDefaults\b|@AppStorage\b',
    'NSPrivacyAccessedAPICategoryDiskSpace': r'\bvolumeAvailableCapacity\w*|\bsystemFreeSize\b',
    'NSPrivacyAccessedAPICategorySystemBootTime': r'\bsystemUptime\b|\bmach_absolute_time\b',
    'NSPrivacyAccessedAPICategoryFileTimestamp':
        r'\bcontentModificationDateKey\b|\bcreationDateKey\b|\bFileAttributeKey\.\w*Date\b'
        r'|\[\.(?:modification|creation)Date\]',
    'NSPrivacyAccessedAPICategoryActiveKeyboards': r'\bactiveInputModes\b',
}

CODE = re.compile(r'"""(?:\\.|[^\\])*?"""|"(?:\\.|[^"\\\n])*"|//[^\n]*|/\*.*?\*/', re.S)


def without_comments(source):
    def keep(match):
        text = match.group(0)
        return text if text[0] == '"' else re.sub(r'[^\n]', ' ', text)
    return CODE.sub(keep, source)


def files(root, folders, endings):
    for folder in folders:
        for path, _, names in os.walk(os.path.join(root, folder)):
            for name in sorted(names):
                if name.endswith(endings):
                    full = os.path.join(path, name)
                    yield os.path.relpath(full, root), full


def audit_source(root):
    faults = []
    used = set()

    def fault(path, code, match, why):
        faults.append(f'{path}:{code.count(chr(10), 0, match.start()) + 1}: {why}: '
                      f'{match.group(0).strip()}')

    def addresses(path, code):
        for match in ADDRESS.finditer(code):
            host = match.group(1).lower()
            allowed = ADDRESS_FILES.get(path, set())
            if host == 'apple.com' or host.endswith('.apple.com'):
                continue
            if allowed is None or host in allowed:
                continue
            fault(path, code, match, 'an address that is neither Apple’s nor a licence’s')

    seen = 0
    for path, full in files(root, SWIFT, ('.swift',)):
        seen += 1
        code = without_comments(open(full, encoding='utf-8').read())
        for pattern, why, exception in NETWORK:
            for match in re.finditer(pattern, code):
                if path != exception:
                    fault(path, code, match, why)
        for match in TRACKING.finditer(code):
            fault(path, code, match, 'tracks or measures the reader')
        # Sharing may always download: somebody asked for that file. It is one
        # extension, and only the sharing code may call it.
        if path != SHARING[0]:
            for match in re.finditer(r'\.shared(?:Photo|Clip|Picture)\s*\(', code):
                fault(path, code, match, 'fetches a file nobody asked to share')
        reading = re.sub(r'(?m)^extension PhotoLibraryAdapter: ShareSource \{.*?^\}',
                         lambda found: re.sub(r'[^\n]', ' ', found.group(0)), code,
                         flags=re.S) if path == SHARING[1] else code
        for match in re.finditer(r'isNetworkAccessAllowed\s*=\s*true', reading):
            fault(path, code, match, 'downloads without asking a condition')
        if path == 'ReplayApp/AppModel.swift':
            # Reading the library asks `passMayFetch` first, every time.
            for match in re.finditer(r'allowNetwork:\s*true', code):
                fault(path, code, match, 'downloads without asking a condition')
        for match in OPENS.finditer(code):
            if path not in OPENERS:
                fault(path, code, match, 'opens an address')
        for category, pattern in REASONS.items():
            if re.search(pattern, code):
                used.add(category)
        addresses(path, code)
    if seen < 50:
        faults.append(f'only {seen} source files were found, so this proves nothing')

    for path, full in files(root, ('ReplayApp', 'Music'), ('.json', '.md', '.plist')):
        if path == 'Music/README.md' or 'Assets.xcassets' in path or '.icon/' in path:
            continue  # not in the app, or only pictures
        text = open(full, encoding='utf-8').read()
        addresses(path, re.sub(r'<!DOCTYPE[^>]*>', '', text))

    with open(os.path.join(root, 'ReplayApp/Resources/PrivacyInfo.xcprivacy'), 'rb') as handle:
        manifest = plistlib.load(handle)
    if manifest.get('NSPrivacyTracking') or manifest.get('NSPrivacyTrackingDomains'):
        faults.append('the privacy manifest declares tracking')
    if manifest.get('NSPrivacyCollectedDataTypes'):
        faults.append('the privacy manifest declares collected data')
    stated = {entry['NSPrivacyAccessedAPIType']
              for entry in manifest.get('NSPrivacyAccessedAPITypes', [])
              if entry.get('NSPrivacyAccessedAPITypeReasons')}
    for category in sorted(used - stated):
        faults.append(f'the privacy manifest gives no reason for {category}')
    for category in sorted(stated - used):
        faults.append(f'the privacy manifest explains {category}, which nothing uses')

    package = open(os.path.join(root, 'Package.swift'), encoding='utf-8').read()
    project = open(os.path.join(root, 'Replay.xcodeproj/project.pbxproj'), encoding='utf-8').read()
    if re.search(r'\.package\s*\(', without_comments(package)) \
            or 'XCRemoteSwiftPackageReference' in project:
        faults.append('somebody else’s package is linked: read it, then add its licence')
    return faults


def audit_app(app):
    faults = []
    with open(os.path.join(app, 'Info.plist'), 'rb') as handle:
        info = plistlib.load(handle)
    binary = os.path.join(app, info['CFBundleExecutable'])

    def run(*command):
        return subprocess.run(command, capture_output=True, check=True
                              ).stdout.decode('utf-8', errors='replace')
    # A debug build keeps its code in libraries beside the binary.
    parts = [binary] + [os.path.join(app, name) for name in sorted(os.listdir(app))
                        if name.endswith('.dylib')]
    wanted = ''.join(run('xcrun', 'nm', '-u', part) for part in parts)
    for name in ('NSURLSession', 'NSURLConnection', 'URLSession', 'NWConnection', 'nw_connection',
                 'WKWebView', 'CLGeocoder', 'getaddrinfo', 'ASIdentifierManager', 'MXMetricManager'):
        if name in wanted:
            faults.append(f'the built app uses {name}')
    words = ''.join(run('strings', '-', part) for part in parts)
    for phrase in ('inspector', 'Export Index Snapshot', 'REPLAY_UNLOCK'):
        if phrase.lower() in words.lower():
            faults.append(f'the built app still contains “{phrase}”: is this a release build?')
    embedded = os.path.join(app, 'Frameworks')
    if os.path.isdir(embedded) and os.listdir(embedded):
        faults.append(f'the built app embeds {", ".join(os.listdir(embedded))}')
    for name in ('PrivacyInfo.xcprivacy', 'PrivacyPolicy.md', 'Notices.json', 'manifest.json'):
        if not os.path.exists(os.path.join(app, name)):
            faults.append(f'the built app has no {name}')
    for name in ('Replay.storekit', 'README.md'):
        if os.path.exists(os.path.join(app, name)):
            faults.append(f'the built app carries {name}')
    return faults


def self_test(root):
    view = 'ReplayApp/UI/SettingsView.swift'
    breaches = [
        (view, 'let s = URLSession.shared', 'opens a connection'),
        (view, 'import Network', 'state of the network'),
        (view, 'import StoreKit', 'App Store'),
        (view, 'import FirebaseAnalytics', 'tracks or measures'),
        (view, 'let i = UIDevice.current.identifierForVendor', 'tracks or measures'),
        (view, 'let a = "https://example.com/collect"', 'neither Apple’s nor'),
        (view, 'let p = CLGeocoder()', 'online service'),
        (view, 'options.isNetworkAccessAllowed = allowed', 'lets PhotoKit download'),
        ('ReplayApp/Adapters/PhotoLibraryAdapter.swift',
         'let o = PHImageRequestOptions(); o.isNetworkAccessAllowed = true', 'without asking'),
        ('ReplayApp/AppModel.swift', 'let x = fetch(id, allowNetwork: true)', 'without asking'),
        ('ReplayApp/AppModel.swift', 'let y = photoLibrary.sharedPhoto(assetID: id)',
         'nobody asked to share'),
        ('ReplayApp/UI/FeedView.swift', 'Link("x", destination: u)', 'opens an address'),
        ('Sources/ReplayCore/Models.swift', 'let k = UITextInputMode.activeInputModes',
         'no reason for'),
        ('ReplayApp/UI/Legal/Notices.json', '"https://example.com/"', 'neither Apple’s nor'),
        ('Package.swift', '.package(url: "https://example.com/x", from: "1.0.0")',
         'somebody else’s package'),
    ]
    missed = 0
    with tempfile.TemporaryDirectory() as copy:
        for folder in SWIFT + ('Music', 'Replay.xcodeproj'):
            shutil.copytree(os.path.join(root, folder), os.path.join(copy, folder),
                            ignore=shutil.ignore_patterns('*.m4a', '*.m4v', '*.bin', 'xcuserdata'))
        shutil.copy(os.path.join(root, 'Package.swift'), copy)
        if audit_source(copy):
            sys.exit('The self-test needs source that passes first.')
        for path, line, expected in breaches:
            full = os.path.join(copy, path)
            before = open(full, encoding='utf-8').read()
            with open(full, 'a', encoding='utf-8') as handle:
                handle.write('\n' + line + '\n')
            caught = any(expected in fault for fault in audit_source(copy))
            with open(full, 'w', encoding='utf-8') as handle:
                handle.write(before)
            missed += not caught
            print(('caught  ' if caught else 'MISSED  ') + line)
        full = os.path.join(copy, view)
        with open(full, 'a', encoding='utf-8') as handle:
            handle.write('\n// URLSession and https://example.com in a comment\n')
        if audit_source(copy):
            missed += 1
            print('MISSED  a comment was read as code')
    return missed


def main():
    root, arguments = sys.argv[1], sys.argv[2:]
    if arguments == ['--self-test']:
        sys.exit(1 if self_test(root) else 0)
    faults = audit_source(root)
    for app in arguments:
        faults += audit_app(app)
    for line in faults:
        print(line, file=sys.stderr)
    if faults:
        sys.exit(f'Offline audit failed: {len(faults)} found.')
    print('Offline audit passed: ' + ('the source and the built app.' if arguments else 'the source.'))


main()
PY
