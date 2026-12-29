# The App Store page

Everything App Store Connect asks for, ready to paste. Lengths are checked by
`python3 Tools/store-text.py`. The last section lists what only the owner can
decide.

## In what order

1. Read the last section. All of it can be answered while filling in the form.
2. In App Store Connect, create the app: iOS, English, bundle id
   `is.replay.app`. The SKU is private and can be `manstu`. The bundle id can
   never change after the first upload, and an app with another one starts over
   on every phone that has this one.
3. In Xcode, choose Any iOS Device, then Product, Archive.
4. Run `Tools/audit-offline.sh` on the app inside the archive
   (`Replay.xcarchive/Products/Applications/Replay.app`).
5. Distribute it to TestFlight first and try it on a phone; the list for that is
   `QA-DEVICE.md` in the private checkout.
   This is version 1.0, build 1. Every further upload needs a higher build
   number, the setting `CURRENT_PROJECT_VERSION`.
6. Fill in the page from the sections below, attach the screen recording, and
   submit.

## Name

<!-- limit 30 -->
> Manstu: Your Life in Posts

Manstu is Icelandic for "do you remember?". On 27 December 2026 no app in the
stores of sixteen countries was called that, and there was no trademark in TMview
or in the Icelandic register. App Store Connect has the last word when the app is
created. The second choice is "Manstu: Camera Roll Feed".

The name under the icon is "Manstu", and so is the folder in the Files app. The
code, the bundle id and the hidden folder where the app keeps its notes still say
Replay, the first name. People meet it only in the project's address on GitHub.

## Subtitle

<!-- limit 30 -->
> Made from your camera roll

## Promotional text

<!-- limit 170 -->
> A hundred photos of one morning, three worth posting. Manstu finds them and makes the post. Your camera roll becomes a feed of your own life. Nothing is uploaded.

## Description

<!-- limit 4000 -->
> You took a hundred photos that morning. Three of them are worth a post, and you will never go and look for them. Manstu does.
>
> It goes through your camera roll, puts the photos that belong together into one post, keeps the best of them and leaves out the rest: the screenshots, the receipts and the nine that look the same. A weekend away, a dinner, a Sunday walk, each with its date, and often its place when you were away from home. What comes out is a feed made only of your own life.
>
> Manstu is Icelandic for “do you remember?”.
>
> Swipe up for the next memory. Where a post has more pages, swipe sideways.
>
> MADE FOR LOOKING
> • Full screen, one memory at a time
> • No filters, and nothing in your photos is changed. Hold a photo that fills the screen to see all of it
> • Videos play where they belong, with their own sound when you tap
> • Music for your memories, or your own songs
>
> YOURS ALONE
> • Everything happens on your iPhone
> • No account, no ads, no tracking, no analytics
> • Your photos are never uploaded
> • Works in Airplane Mode, with the photos that are on your iPhone
>
> KEEP, HIDE, SHARE
> • Double tap to keep a post in Loved
> • Hide a post, or never show certain photos again
> • Share a photo, a clip or the whole post. The location data is taken out first; only the words on a shared post can name the place
>
> Manstu works with all your photos or only the ones you pick. It never changes or deletes anything in your library.
>
> Made for iPhone, with iOS 26 or later. Your feed opens with its first posts and grows while Manstu looks through the rest. With a very large library that can take twenty minutes or more. Photos kept only in iCloud are downloaded by Apple’s photo library: over Wi-Fi to join your feed, and as you reach them.

If the unlock is switched on, add as the second paragraph:

> The first ten posts are free to read, for good. One payment opens the rest. It is not a subscription.

## Keywords

Words already in the name and subtitle count on their own, so they are not
repeated here.

<!-- limit 100 -->
> memories,recap,feed,album,gallery,nostalgia,diary,journal,throwback,flashback,travel,family,private

## Category

Photo & Video, then Lifestyle.

## What is new, version 1.0

<!-- limit 4000 -->
> The first version.

## App Privacy

Answer: **Data Not Collected**.

Apple counts data as collected when it leaves the phone and the developer or a
partner can read it. Nothing the app reads or writes leaves the phone that way:

- Photos and videos are read on the phone. What the app notes about them
  (places, faces, text) and a very small grey copy of nearly each one are stored
  in the app's own folder.
- What the person loved and hid, the time, size, kind and length of the photos
  and videos in it, and the headings of the posts go into their own backup of
  the phone, if they make one. The developer cannot read it.
- Photos kept in iCloud are downloaded by Apple's photo library from the
  person's own account. The developer is not part of it.
- With the unlock on, the App Store tells the app that a purchase was made.
  Apple does not ask developers to declare what only Apple receives.

`Tools/audit-offline.sh` checks the source for all of this, and a built release
app as well when it is given one. The privacy manifest in the app says the same:
no tracking, no collected data, and a reason for each of the three system APIs
that need one.

App Store Connect also asks for the web address of a privacy policy. The text in
the app is `ReplayApp/UI/Legal/PrivacyPolicy.md`, and anybody can already read
the same file on the project's page on GitHub. Paste this:

    https://github.com/helgithorskarp/replay/blob/main/ReplayApp/UI/Legal/PrivacyPolicy.md

It holds as long as the repository is public and the file stays where it is, so
publish a changed policy there before the version that contains it. The app links
to it under its own copy of the policy (`AppLinks.swift`). With an address of
your own, change both.

## Age rating

Expected result: 4+.

| Question | Answer |
| --- | --- |
| Parental controls | No |
| Age assurance | No |
| Unrestricted web access | No |
| User-generated content | No. People see only their own library, and nothing is distributed. |
| Social media | No. "Feed" and "post" mean somebody's own photos, on their own phone. Nobody else gets them unless that person shares one, and there is nobody to follow or to answer. |
| Social media disabled for users under 13 | Does not apply, there is none. |
| Messaging and chat | No. Sharing opens the system's share sheet. |
| Shared location | No. Shared photos carry no location, and the app never asks where the phone is. |
| Advertising | No |
| Profanity or crude humor, horror or fear themes | None. The app brings no such content. |
| Alcohol, tobacco or drug use or references | None |
| Dating and relationships | None |
| Medical or treatment information, health or wellness topics | No |
| Mature or suggestive themes | None |
| Sexual content or nudity, graphic sexual content and nudity | None |
| Cartoon, realistic, or prolonged graphic violence | None |
| Guns or other weapons | None |
| Gambling, simulated gambling | No |
| Contests, loot boxes | No |

The questions are those of Apple's page on 27 December 2026
(developer.apple.com/help/app-store-connect/reference/app-information/age-ratings-values-and-definitions).
They ask about what the app brings and spreads, not about what somebody has in
their own photo library. Two songs without words are listed in the credits as
"Hangover" and "Where I’m High". Before answering None about alcohol and drugs,
leave those two out of the app.

## Other declarations

- **Encryption:** none beyond Apple's own. `ITSAppUsesNonExemptEncryption` is
  already set to false.
- **Content rights:** yes, the app contains third-party content: 46 songs under
  CC0 and CC BY, place names from GeoNames under CC BY 4.0, a few border lines
  from OpenStreetMap under ODbL 1.0, map data from Natural Earth in the public
  domain. All are credited in Settings, Credits and licences. **Whether there are all the rights Apple asks for is open for the
  songs; see the last section before answering.** The two files of weights
  (`InterestHead`, `JunkProbe`) were made for this app and hold numbers, no
  pictures. The app brings no photographs and no videos of its own.
- **Sign-in:** none, so no demo account.
- **Licence agreement:** Apple's standard one, which the Terms in the app name too.
- **Made for Kids:** no.
- **Devices:** iPhone only, so no iPad screenshots are asked for. It still runs
  on an iPad, in an iPhone-sized window. Under Pricing and Availability, untick
  Mac and Apple Vision Pro: nobody has tried it there.
- **Accessibility:** optional. The app is built for VoiceOver, Larger Text, Dark
  Interface, Sufficient Contrast and Reduced Motion. Declare each only after
  trying it on a phone. Not Captions, and not Audio Descriptions: the videos are
  the reader's own.

## Notes for App Review

> Manstu builds a feed out of the photos on the phone, so on a phone with an empty library there is nothing to show. Please use a device with at least 200 photos and videos taken by its own camera over several months. Most screenshots and saved pictures are left out on purpose.
>
> 1. Open the app, tap "Make my feed" and allow access to photos. Limited access works too; picking 50 or more photos gives a better result.
> 2. The app reads the library and shows a count, and if the first posts take minutes, usually about how many are left. Please keep the app open. The feed opens with its first posts, after about half a minute on a new iPhone. The rest of a large library is looked at behind it, and more posts join. With 15,000 photos that took 18 minutes.
> 3. Swipe up for the next post. Where a post has more pages, swipe sideways. Double tap keeps a post. On a post, the menu at the top right holds Loved, Settings, the two ways to hide and, while one of the app's songs plays, another song. It leaves while you read; tap a photo to bring it back.
>
> "Feed" and "post" mean photos and videos from the person's own library. The app gives them to nobody unless that person shares one. Nothing is published, and nobody can post or write to others in the app.
>
> There is no account and no server. The app works in Airplane Mode with the photos that are on the phone. Its only network use is Apple's photo library fetching photos that are kept only in iCloud, so a library that is all in iCloud needs Wi-Fi for its first feed.
>
> The background task "is.replay.app.index-library" goes on reading the library while the phone charges, with the photos that wait in iCloud when there is Wi-Fi, makes posts of what it has read and puts the feed in order. It does nothing else.
>
> The app contains the code for one purchase, is.replay.app.unlock. It is switched off in this version: nothing is for sale, no page or button for it can be reached, and the App Store is not contacted.
>
> The privacy policy, the credits and the licence of each song and source are in the app, under Settings.

With the unlock on, put this in place of the paragraph about the purchase:

> The page after the free posts, the first ten, offers one non-consumable purchase, is.replay.app.unlock. It appears only when at least ten more posts are waiting. The first ten stay readable without paying. Restore purchase is on that page and in Settings.

Attach a screen recording of these steps, because the result depends on the
library of whoever tests it.

## If App Review asks

Answers that are true of the code, ready to send.

**What does the app do with photos?**

> It reads them on the phone to choose, group and order them into a feed. Apple's Vision framework does most of the reading, and all of it happens on the phone. The app sends no photo, and nothing learned from one, to us or to anybody else. Only the person can share one. The app has no server.

**Does it use face data? Which, and what for?**

> Yes, on the phone only. With Apple's Vision framework the app finds where the faces in a photo are and how well they came out. It uses that to choose photos and to lay out pages that keep the main faces it found in the picture. Where somebody took several photos of one moment, it also looks, with Vision and Core Image, whether the people in them smile, laugh, have their eyes shut or look away, only to choose among those photos. It never works out who somebody is, and it never compares faces to tell whether two of them are the same person.

**What of it is stored, and where?**

> For each photo: the positions of the faces and one number for how well they came out. For a video: the positions of the faces in the moments that the app looked at, and for one still in iCloud also the one number. For photos of one moment that were compared, also how many people smile, laugh, have their eyes shut or look away. The outline of the eyes and lips is found while a photo is looked at and is not stored. The app also keeps a very small grey copy of nearly every photo and video, 96 pixels along the longer side, and a row of numbers that describes the whole picture, to know a repeat again. People can be recognised in such a copy. All of this is in the app's own folder on the phone and is left out of backups. For each post it notes how many people were seen in it, how many faces the picture it opens on has, how large the largest face is, and which part of a photo a page shows, which is chosen so that it holds the faces. For the posts the person loved or hid, these notes are part of their own backup.

**How long is it kept?**

> The notes on a photo or video go when it has been deleted and the app has read the library again. Its grey copy and its row of numbers go shortly after, once the first feed is finished and the phone has room for a new file without them, unless the app may see only some of the photos: then it cannot tell a deleted photo from one that was not chosen, and they stay. The notes on a post that held it can stay longer, and if the person loved or hid that post they stay even when all its photos have been deleted: which photos were in it, how many people were seen, how many faces the opening picture has, how large the largest face is and which part of each photo was shown. If every photo and video has been deleted, all of this stays, because an empty library looks the same as one that is out of reach for a moment. Start over in Settings, or deleting the app, removes all of it from the phone at once.

**Is it shared with anybody?**

> No. The app has no server and contacts no third party. It sends none of it to us or to anybody else.

**Where does the privacy policy say so?**

> Under What Manstu keeps on your iPhone, in the paragraphs that begin "About faces" and "To know the same picture again". The policy is in the app, under Settings, and at the address given in App Store Connect.

**Does it send personal data to a third-party AI service?**

> No. The app contacts no such service. Its only network use is Apple's photo library fetching photos and videos from the person's own iCloud.

**Why does it ask for the whole library, and does it work with less?**

> The feed is chosen from everything somebody has photographed, so the whole library gives the best result. Limited access works too: the feed is made of the chosen photos, and Settings has a button to change them. Refusing leads to a page that explains how to allow it later.

**Why the background mode "processing"?**

> Reading a large library takes time. What is still unread when the app is closed can be read by one BGProcessingTask while the phone charges, with the photos that wait in iCloud when there is Wi-Fi. Otherwise the app goes on when it is opened. Somebody who leaves while the first feed is being made finds it further on, because the app goes on with it for up to half a minute. It does nothing else in the background, and plays no sound there.

**Why is the app's folder visible in the Files app?**

> People can add their own songs there, in the folder Music, and the feed plays those instead. Nothing else is in it. The songs are never part of what is shared.

**Do you have the rights to the music?**

Open: true of the licences, but see the last section before sending it.

> Yes. All 46 songs are published under CC0 or Creative Commons Attribution, which allow use in an app. Title, artist, source and licence of each are in Settings, Credits and licences.

**We only saw an empty page.**

> The app found no photo there that it could make a post from. It leaves out most screenshots, saved pictures and photos of documents on purpose, and photos kept only in iCloud need Wi-Fi first. Please use a phone with at least 200 photos taken by its camera, or see the attached recording.

## Screenshots

Only one size is needed, 6.9-inch: 1320 by 2868, portrait, straight from an
iPhone 17 Pro Max or its simulator. App Store Connect scales them for the rest.
One to ten are allowed. These five, in this order, because a search result shows
only the first three:

1. A post with one photograph of a place, with its name and date.
2. A post with several photographs on one page.
3. The globe while it reads the library, with the count.
4. A video post, or another place far from the first.
5. Settings, open over a photograph.

- No screen that only a debug build has, and no sound badge in the way.
- Everyone who can be recognised has to agree first. Pictures without people
  need nobody's permission.
- Where that is too much to ask, `Tools/simmirror/invent.py` makes a library
  nobody took, with a renderer of its own on a Mac. The pictures on the GitHub
  page were made with it.
- `Tools/simmirror/showcase.py` takes them all in one walk through the app: the
  globe, every post, Settings and Loved, with 9:41 on the clock and a full
  battery. What is left is choosing five.

The recording for App Review is not shown to anybody else. It can be made on
your own phone, over your own library.

## Turning the unlock on

The first version is free, all of it, and sells nothing. The unlock is built and
switched off. If it is ever turned on, whoever had the app before keeps
everything: `AppTransaction.shared` says which version somebody first installed
(`originalAppVersion`). Nothing asks for that yet, so it comes before step 1.

1. Sign the Paid Apps agreement and fill in bank and tax details.
2. Create a non-consumable product with the id `is.replay.app.unlock`, and set
   its price, its name and a screenshot for review. Family Sharing is off unless
   you turn it on there, and cannot be turned off again. The app is ready for
   either: a member's purchase counts as their own, and ends when sharing does.
3. Set `UnlockSwitch.isBuiltOn` to true. The test that says the app sells
   nothing then fails, on purpose: change it in the same commit.
4. Add the paragraphs marked above to the description and the review notes.
5. Submit the product together with the app version. The first purchase of an
   app is reviewed with it.

To try it before that, in Xcode: edit the Replay scheme, Run, Arguments, tick
`REPLAY_UNLOCK`. The scheme already points at `ReplayAppTests/Replay.storekit`,
a local App Store that charges nothing.

## Only the owner can decide

- **Support address.** App Store Connect needs a support web page where people
  can reach you, and App Review wants a way to do that in the app as well. Both
  are the project's page for questions, which the Contact row in Settings opens:

      https://github.com/helgithorskarp/replay/issues

  Writing there takes a GitHub account. An email address made for this is easier
  for most people; `AppLinks.supportAddress` takes either. Never a personal one:
  the repository is public.
- **Privacy policy address:** the one above, or your own.
- **The price,** if the unlock is ever turned on. The local test file says $4.99,
  which is a placeholder and not a proposal.
- **Seller details.** The name shown as the seller, the copyright line, and for
  the European Union whether you act as a trader, which publishes an address.
- **Countries (the owner decides).** Proposed for 1.0: all but China mainland. An
  app offered there has to complete two declarations on the App Compliance page,
  on AI-generated content and on a security assessment, and is not available
  there until Apple has verified them. It may also need an ICP filing number,
  which is not settled. The other countries do not wait for any of it. The app
  is in English only.
- **Age assurance (the owner decides).** Texas and Brazil have rules on the age of
  people who use apps, and California from 1 January 2027
  (developer.apple.com/support/age-assurance). Apple's way to follow them is its
  Declared Age Range API, and for Texas also a parent's consent to a significant
  change. This app does not ask for an age: it has no account, sells nothing,
  shows nothing by other people and is the same for everybody. Whether it has to
  ask all the same is a question of law and is not settled.
- **The songs (the owner decides, before the content rights question).** For an app
  offered outside the United States, Apple's developer agreement, 3.3.4 A (i),
  asks for music that is owned by the developer or licensed to this app alone,
  and that no collecting society looks after, now or later. None of the 46 songs
  meets that to the letter: CC0 and CC BY are open to everybody. What would settle it: songs of one's own in place of the 46, or
  written permission from their makers that meets the clause.
  In the same place belongs Apple's standard licence agreement: it forbids copying
  and changing the app, while CC BY lets anybody copy and change those songs. It
  makes an exception for open-source components and names no songs, and the
  credits in the app do not say that the songs stay under their own licences.
- **Contact for App Review:** a name, a telephone number and an email address.
  Only Apple sees them.
- **The line under the project's name on GitHub.** It still says that a language
  model runs on the phone. None does any more. It should say:

  > An iPhone app that turns your camera roll into a full-screen feed of memories, entirely on the phone.
