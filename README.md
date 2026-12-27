<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/icon-dark.png">
  <img src="docs/icon.png" width="96" alt="The Manstu icon: a circle whose two halves have slipped past each other">
</picture>

# Manstu

*Manstu* is Icelandic for “do you remember?”.

You took a hundred photos that morning, and three of them are worth a post. Manstu finds those three, puts what belongs together into one post, and turns your camera roll into a full-screen feed of your own life, entirely on your iPhone.

<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/replay-still.png">
    <img src="docs/replay.webp" width="300" alt="Manstu on an iPhone: the first photo opens out of its light on an earth at night, posts go by, and a tap on a place name closes a photo into its light">
  </picture>
</p>

![Five screens of Manstu: the first page, three posts, and the last page](docs/screens.png)

*The real app over a library nobody took. Every photo in it is rendered in code by [`Tools/simmirror/invent.py`](Tools/simmirror/invent.py).*

Built by Helgi Þór Skarphéðinsson. A personal iOS project, in active development.

## How it works

1. **It looks.** Apple's Vision framework reads each photo on the device: faces, how good a picture it is, what is in it, and a print of how it looks.
2. **It leaves things out.** Screenshots, saved memes, receipts, papers and bank cards are kept out of the feed.
3. **It finds the days.** Photos that belong together by time, place and look become one post: an evening, a trip, a birthday, the dog growing up.
4. **It chooses.** Of almost equal frames it prefers the one where people laugh. Each post opens on its best photo and is laid out for the photos it actually has.
5. **It orders the feed** so that no two neighbours are the same day, the same place or the same picture, and it stops while the posts are still good.

While Manstu reads your library, the lights of an earth at night show where your photos were taken, and photos open out of them until the feed opens the same way. The last page is that earth again, with the places in your feed lit. Tap the place name on any post and its photo closes into its own light there. Tap once more and it opens again.

A heart and a share button stay at the foot of the screen. From four loved posts on, Loved is a wall of first pictures, and each grows into its post. Every post plays a song that fits it, and the next one always plays another. The speaker at the top or the silent switch turns it off. The song says its name for a moment, and "Another song" is in the menu.

A photo is shared as its original and a page exactly as it looks. Neither says where it was taken.

## Privacy

Everything above happens on the phone. There is no account, no analytics, no server and no third-party code. The app makes one kind of network request: when a photo exists only in your own iCloud library, it asks Photos to fetch it.

To know the same picture again, the app keeps a print and a small grey copy, 96 pixels along the longer side, of nearly every photo and video it has looked at. People can be recognised in such a copy. Both stay on the phone and out of backups. Those of a deleted photo can stay behind for a while; Start over, at the bottom of Settings, clears them all.

Of the app, a backup holds `reader-v1.json` and the copy before it, `reader-v1.earlier.json`: what you loved, hid and chose, and the headings and photo identifiers of the posts made, deleted photos included. It also holds your settings and your own songs. None of these files holds a photo.

The picture of the earth that you can share from the last page shows a light at each place in your feed, without its name.

## Structure

The app was called Replay first, and the code still is.

| Path | Role |
| --- | --- |
| `Sources/ReplayCore` | Grouping, ranking, page layout, captions and music choice. Plain Swift with no dependencies, so it runs and is tested on a Mac |
| `ReplayApp` | The SwiftUI app: feed, Metal globe, PhotoKit and Vision adapters, playback and sharing |
| `Tests/ReplayCoreTests` | Tests for the core |
| `ReplayAppTests`, `ReplayUITests` | App, layout and gesture tests |
| `Sources/ReplayDiag` and the other tools | Run the same pipeline over a saved library on a Mac and explain every decision |
| `Tools/simmirror` | Runs the real app in the simulator over a folder of photos, renders an invented library for it, and photographs every screen |
| `Tools/globe`, `Tools/loop/gazetteer-build.py` | Build the globe and the place-name table from public data |
| `Music` | 47 credited excerpts and their licences |

## Build and run

You need Xcode 26 and an iPhone or simulator with iOS 26.

```sh
open Replay.xcodeproj
```

Choose the **Replay** scheme and run. For a real phone, pick your own team and bundle identifier under Signing & Capabilities.

A simulator has no photo library worth a feed, and it cannot run every Vision request. This draws a library, measures on the Mac what a crop of each picture may not lose, and builds a copy of the app that reads both:

```sh
python3 Tools/simmirror/invent.py /tmp/invented --drawn
swift run -c release replay-ingest --framings /tmp/invented/index.json /tmp/invented /tmp/invented/frames
python3 Tools/simmirror/simmirror.py /tmp/replay-mirror /tmp/invented
open /tmp/replay-mirror/Replay.xcodeproj
```

`--drawn` takes seconds and gives plain drawings. Without it the library is rendered like the one in the pictures above, which takes about 40 minutes on an M1 Max.

## Test

```sh
swift test -c release -Xswiftc -enable-testing
```

Release mode matters: the suite takes seconds instead of minutes.

To build the app without signing:

```sh
xcodebuild -project Replay.xcodeproj -scheme Replay \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

Tests that need a real photo library are left out of this repository, and so is every personal photo, index and rendering.

## Credits and rights

Music keeps its own CC0 or Creative Commons Attribution licences, listed track by track in [Music/README.md](Music/README.md). The globe is drawn from Natural Earth (public domain) and place names are adapted from GeoNames (CC BY 4.0). Details are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

The source is shared to be read. No open-source licence is granted for Manstu's own code or branding.
