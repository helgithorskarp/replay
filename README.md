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

1. **It looks.** Apple's Vision framework reads nearly every photo on the device: faces, how good a picture it is, what is in it, and a print of how it looks.
2. **It leaves things out.** Most screenshots, saved memes and receipts are kept out of the feed, and so are the papers and bank cards it recognises.
3. **It finds the days.** Photos are put together into posts by time, place and look: an evening, a trip, a birthday, the dog growing up.
4. **It chooses.** Of almost equal frames it prefers the one where people laugh. For each post it looks for a strong opening, best with somebody in it, and lays the pages out for the photos it actually has.
5. **It orders the feed** so that posts of the same day, the same place or the same picture stand apart where they can, and a long feed may lose a few of its weakest posts at the end.

While Manstu makes your first feed, the lights of an earth at night show where your photos were taken, if they have a location. In a larger library a few photos may come up out of it before the feed opens the same way. The last page is that earth again, with the places in your feed lit. Tap the place name on a post whose photos have a location, and its photo closes into its light there. Tap once more and it opens again.

A heart and a share button stay at the foot of the screen. From four loved posts on, Loved is a wall with one picture of each post, and each opens into its post. Every post gets a song: one chosen to suit it, or one of your own. The next post plays another, unless you added only one. The speaker at the top turns it off, and so does the silent switch, unless you turned the sound on in the app. While music plays on a post in the feed, "Another song" is in the menu, and if a new song begins, it says its name for a moment.

Share the whole post, and each of its pages, up to ten, goes out as a picture in the shape of a story, with its words, and with the small sign and name of Manstu in one corner. One photo is shared in full size, and one page of several photos as a picture without the words. The pictures made this way carry no location, and Manstu takes it out of a photo's own details.

## Privacy

Everything above happens on the phone. There is no account, no analytics, no server and no third-party code. The app makes one kind of network request: when a photo or video exists only in your own iCloud library, it asks Photos to fetch it.

To know the same picture again, the app keeps a print and a small grey copy, 96 pixels along the longer side, of nearly every photo and video it has looked at. People can be recognised in such a copy. Both stay on the phone and out of backups. The records of a deleted photo are taken out shortly after the next start or pass over the library, once the first feed is finished and there is room to write the file anew. There are two exceptions: with limited access they stay, and with none, because a deleted photo cannot be told from one the app may not see, and when nothing is left, nothing goes, the notes included, until the app runs a day or more after it first found the library empty, because an empty library looks the same. Start over, at the bottom of Settings, clears it all.

Of the app, a backup holds `reader-v1.json` and the copy before it, `reader-v1.earlier.json`: what you loved, hid and chose, with the app's notes on those posts, how far and when you read, and the headings and photo identifiers of the posts made, deleted photos included. Of each photo and video in a post you loved or hid it also keeps the time, the size, the kind and the length, because on another iPhone Photos gives it another identifier. It also holds your settings and your own songs. None of these files holds a photo.

Two of the things you can share show places. A whole post goes out with the words of its pages, and those can name one. The picture of the earth from the last page shows one side of the earth, with a light at each place of the feed there, without its name.

## Structure

The app was called Replay first, and the code still is.

| Path | Role |
| --- | --- |
| `Sources/ReplayCore` | Grouping, ranking, page layout, captions and music choice. Plain Swift with no dependencies, so it runs and is tested on a Mac |
| `ReplayApp` | The SwiftUI app: feed, Metal globe, PhotoKit and Vision adapters, playback and sharing |
| `Tests/ReplayCoreTests` | Tests for the core |
| `ReplayAppTests`, `ReplayUITests` | App, layout and gesture tests |
| `Sources/ReplayDiag` and the other tools | Make test libraries on a Mac, run the same pipeline over them and show why posts were made or turned down |
| `Tools/simmirror` | Runs the real app in the simulator over a folder of photos, renders an invented library for it, and photographs its main screens |
| `Tools/globe`, `Tools/loop/gazetteer-build.py`, `Tools/loop/gazetteer-marks.py` | Build the land of the globe and the place-name table from public data |
| `Music` | The folder contains 42 instrumental tracks, each with its credit and its licence |

## Build and run

You need Xcode 26 and an iPhone or simulator with iOS 26.

```sh
open Replay.xcodeproj
```

Choose the **Replay** scheme and run. For a real phone, pick your own team and bundle identifier under Signing & Capabilities.

A simulator has no photo library worth a feed, and it cannot run every Vision request. With numpy and Pillow installed, this draws a library, measures on the Mac what a crop of each picture may not lose, and makes a copy of the app that reads both:

```sh
python3 Tools/simmirror/invent.py /tmp/invented --drawn
swift run -c release replay-ingest --framings /tmp/invented/index.json /tmp/invented /tmp/invented/frames
python3 Tools/simmirror/simmirror.py /tmp/replay-mirror /tmp/invented
open /tmp/replay-mirror/Replay.xcodeproj
```

`--drawn` is quick and gives plain drawings. Without it the library is rendered like the one in the pictures above, which takes about 40 minutes on an M1 Max.

## Test

```sh
swift test -c release -Xswiftc -enable-testing
```

Release mode matters: the tests make whole feeds, and a debug build is not optimised.

To build the app without signing:

```sh
xcodebuild -project Replay.xcodeproj -scheme Replay \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

Tests that need the owner's own photo library are left out of this repository, and so is every personal photo, index and rendering.

## Credits and rights

Music keeps its own CC0 or Creative Commons Attribution licences, listed track by track in [Music/README.md](Music/README.md). The globe is drawn from Natural Earth (public domain) and place names are adapted from GeoNames (CC BY 4.0), with a few borders from OpenStreetMap (ODbL 1.0). Details are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

The source is shared to be read. No open-source licence is granted for Manstu's own code or branding.
