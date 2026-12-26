# The App Store page

Everything App Store Connect asks for, ready to paste. Lengths are checked by
`python3 Tools/store-text.py`. The last section lists what only the owner can
decide.

## In what order

1. Settle the last section. The intro stops a release if it keeps its sample
   pictures; the rest can be answered while filling in the form.
2. In App Store Connect, create the app: iOS, English, bundle id
   `is.replay.app`. The SKU is private and can be `replay`.
3. In Xcode, choose Any iOS Device, then Product, Archive. The checkout decides
   which intro the app has. A clone of the public repository opens on the turning
   globe, which needs nobody's consent. The private checkout has the pictures and
   clips of three sample memories and opens on those.
4. Run `Tools/audit-offline.sh` on the app inside the archive
   (`Replay.xcarchive/Products/Applications/Replay.app`).
5. Distribute it to TestFlight first and try it on a phone; the list for that is
   `QA-DEVICE.md` in the private checkout.
   This is version 1.0, build 1. Every further upload needs a higher build
   number, the setting `CURRENT_PROJECT_VERSION`.
6. Fill in the page from the sections below, attach the screen recording, and
   submit.

## Name

These were judged for clarity only. Nobody has checked whether a name is free
in the App Store or registered as a trademark; App Store Connect says the first
when the app is created.

| Name | Why |
| --- | --- |
| Replay: Camera Roll Feed | Says exactly what it is. The first choice. |
| Replay: Your Photos, as a Feed | The clearest sentence, a little long. |
| Replay Photo Memories | Easiest to find by searching, least distinct. |

The name under the icon stays "Replay".

## Subtitle

<!-- limit 30 -->
> Your camera roll as a feed

## Promotional text

<!-- limit 170 -->
> Your best days, one swipe at a time. Replay turns the photos already on your iPhone into a full-screen feed of memories. No account and nothing uploaded.

## Description

<!-- limit 4000 -->
> Thousands of photos, and you never look at them. Replay goes through your camera roll and turns it into a feed made only of your own life.
>
> Swipe up for the next memory. Swipe sideways for the rest of that day. A weekend away, a dinner, a year of the same walk: photos that belong together come together, with the place and the date.
>
> MADE FOR LOOKING
> • Full screen, one memory at a time
> • Every photo as you took it, with no filters
> • Videos play where they belong, with their own sound when you tap
> • Quiet music picked to suit each memory, or your own songs
> • Screenshots, receipts and near-duplicates are left out
>
> YOURS ALONE
> • Everything happens on your iPhone
> • No account, no ads, no tracking, no analytics
> • Your photos are never uploaded
> • Works in Airplane Mode
>
> KEEP, HIDE, SHARE
> • Double tap to keep a post in Loved
> • Hide a post, or never show certain photos again
> • Share a photo, a clip or the whole post, without its location
>
> Replay works with all your photos or only the ones you pick. It never changes or deletes anything in your library.
>
> Needs an iPhone with iOS 26. The first look through a large library takes a few minutes. Photos kept only in iCloud are downloaded by Apple’s photo library as you reach them.

If the unlock is switched on, add as the second paragraph:

> The first ten posts are free to read, for good. One payment opens the rest. It is not a subscription.

## Keywords

Words already in the name and subtitle count on their own, so they are not
repeated here.

<!-- limit 100 -->
> memories,album,gallery,slideshow,diary,journal,throwback,flashback,on this day,travel,family,private

## Category

Photo & Video, then Lifestyle.

## What is new, version 1.0

<!-- limit 4000 -->
> The first version.

## App Privacy

Answer: **Data Not Collected**.

Apple counts data as collected when it leaves the phone and the developer or a
partner can read it. Nothing Replay reads or writes leaves the phone that way:

- Photos, places, faces and text in pictures are read on the phone and stored
  in the app's own folder.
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
| Parental controls, age assurance | No |
| Unrestricted web access | No |
| User-generated content shown to others | No. People see only their own library. |
| Messaging and chat | No |
| Advertising | No |
| Profanity, horror, alcohol, drugs, sexual content, nudity, violence, weapons | None. The app brings no such content. |
| Medical or wellness topics | No |
| Contests, gambling, loot boxes | No |

Sample memories in the intro have to show nothing from the list either. The globe
does not.

## Other declarations

- **Encryption:** none beyond Apple's own. `ITSAppUsesNonExemptEncryption` is
  already set to false.
- **Content rights:** yes, the app contains third-party content, and yes, there
  are rights to it: 47 songs under CC0 and CC BY, place names from GeoNames
  under CC BY 4.0, map data from Natural Earth in the public domain. All are
  credited in Settings, Credits and licences. The two files of weights
  (`InterestHead`, `JunkProbe`) were made for Replay and hold numbers, no
  pictures. Sample memories in the intro are not covered until they are settled
  below; the globe is.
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

> Replay builds a feed out of the photos on the phone, so on a phone with an empty library there is nothing to show. Please use a device with at least 200 photos and videos taken by its own camera over several months. Screenshots and saved pictures are left out on purpose.
>
> 1. Open the app and swipe through the three sample pages.
> 2. Tap "Make my feed" and allow access to photos. Limited access works too; picking 50 or more photos gives a better result.
> 3. The app reads the library, with a count and the time left. This takes a few minutes on a large library. Please keep the app open.
> 4. Swipe up for the next post and sideways for more of the same post. Double tap keeps a post. The menu at the top right holds Loved, Settings, another song and the two ways to hide. It leaves while you read; tap a photo to bring it back.
>
> There is no account and no server. The app works in Airplane Mode. Its only network use is Apple's photo library fetching photos that are kept in iCloud.
>
> The background task "is.replay.app.index-library" goes on reading the library while the phone charges. It does nothing else.
>
> The privacy policy and all licences are in the app, under Settings.

With the unlock on, add:

> The page after the tenth post offers one non-consumable purchase, is.replay.app.unlock. It appears only when at least ten more posts are waiting. The first ten stay readable without paying. Restore purchase is on that page and in Settings.

Attach a screen recording of these steps, because the result depends on the
library of whoever tests it.

## If App Review asks

Answers that are true of the code, ready to send.

**What does the app do with photos?**

> It reads them on the phone to choose, group and order them into a feed. Apple's Vision framework does the reading. No photo, and nothing learned from one, is sent to us or to anybody else. The app has no server.

**Does it use face data?**

> It finds out whether there is a face in a photo and where in the picture it is, with Apple's Vision framework. It uses that to choose photos and to lay out pages. It does not recognise who anybody is, and it does not compare faces. The positions are kept in the app's own folder on the phone until the person chooses Start over in Settings or deletes the app. They are never shared, with anybody. The privacy policy says this under What Replay keeps on your iPhone.

**Does it send personal data to a third-party AI service?**

> No. The app contacts no such service, and no other server of any kind.

**Why does it ask for the whole library, and does it work with less?**

> The feed is made of everything somebody has photographed, so all of it gives the best result. Limited access works in full: the feed is made of the chosen photos, and Settings has a button to change them. Refusing leads to a page that explains how to allow it later.

**Why the background mode "processing"?**

> Reading a large library takes time. The rest of it is read by one BGProcessingTask while the phone charges. The app does nothing else in the background, and plays no sound there.

**Why is the app's folder visible in the Files app?**

> People can add their own songs there, in the folder Music, and the feed plays those instead. Nothing else is in it. The songs are never part of what is shared.

**Do you have the rights to the music?**

> Yes. All 47 songs are published under CC0 or Creative Commons Attribution, which allow use in an app. Title, artist, source and licence of each are in Settings, Credits and licences.

**We only saw an empty page.**

> The phone's library had no photos of its own, or only screenshots and saved pictures, which the app leaves out on purpose. Please use a phone with at least 200 photos taken by its camera, or see the attached recording.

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

- **Which intro.** The globe can be released as it is. The three points below
  are for the sample memories only.
- **The people in the intro.** The sample pages show people who can be
  recognised, some of them many at a time. Each has to agree to be in an app
  that anybody can download, or the pictures have to change.
- **The concert clip in the intro.** It shows a performance and carries its
  sound. Both belong to somebody else. Replace it, or remove its sound and ask
  about the pictures.
- **Marks of a school or a venue in the intro**, for the same reason.
- **Support address.** App Store Connect needs a support web page where people
  can reach you, and App Review wants a way to do that in the app as well. Both
  are the project's page for questions, which the Contact row in Settings opens:

      https://github.com/helgithorskarp/replay/issues

  Writing there takes a GitHub account. An email address made for this is easier
  for most people; `AppLinks.supportAddress` takes either. Never a personal one:
  the repository is public.
- **Privacy policy address:** the one above, or your own.
- **Free or paid,** and the price. The local test file says $4.99, which is a
  placeholder and not a proposal.
- **The name**, after a search for others who use it.
- **Seller details.** The name shown as the seller, the copyright line, and for
  the European Union whether you act as a trader, which publishes an address.
- **Countries.** The app is in English only.
- **Contact for App Review:** a name, a telephone number and an email address.
  Only Apple sees them.
- **The line under the project's name on GitHub.** It still says that a language
  model runs on the phone. None does any more. It should say:

  > An iPhone app that turns your camera roll into a full-screen feed of memories, entirely on the phone.
