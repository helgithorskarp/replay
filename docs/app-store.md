# The App Store page

Everything App Store Connect asks for, ready to paste. Lengths are checked by
`python3 Tools/store-text.py`. The last section lists what only the owner can
decide.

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
> • Double tap to keep a story in Loved
> • Hide a story, or never show certain photos again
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

App Store Connect also asks for the web address of a privacy policy. The text is
`ReplayApp/UI/Legal/PrivacyPolicy.md`. Put that file on a web page and write the
address in `AppLinks.swift`, and the app links to it as well.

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

The intro shows sample memories. The answers hold only while those show nothing
from the list, so look at them again if they are replaced.

## Other declarations

- **Encryption:** none beyond Apple's own. `ITSAppUsesNonExemptEncryption` is
  already set to false.
- **Content rights:** yes, the app contains third-party content, and yes, there
  are rights to it: 47 songs under CC0 and CC BY, place names from GeoNames
  under CC BY 4.0, map data from Natural Earth in the public domain. All are
  credited in Settings, Credits and licences.
- **Sign-in:** none, so no demo account.

## Notes for App Review

> Replay builds a feed out of the photos on the phone, so on a phone with an empty library there is nothing to show. Please use a device with at least 200 photos and videos taken by its own camera over several months. Screenshots and saved pictures are left out on purpose.
>
> 1. Open the app and swipe through the three sample pages.
> 2. Tap "Make my feed" and allow access to photos. Limited access works too; picking 50 or more photos gives a better result.
> 3. The app reads the library, with a count and the time left. This takes a few minutes on a large library. Please keep the app open.
> 4. Swipe up for the next post and sideways for more of the same post. Double tap keeps a post. The menu at the top right holds Loved, Settings and the two ways to hide.
>
> There is no account and no server. The app works in Airplane Mode. Its only network use is Apple's photo library fetching photos that are kept in iCloud.
>
> The background task "is.replay.app.index-library" goes on reading the library while the phone charges. It does nothing else.
>
> The privacy policy and all licences are in the app, under Settings.

With the unlock on, add:

> The page after the tenth post offers one non-consumable purchase, is.replay.app.unlock. It appears only when the feed has more than ten posts. The first ten stay readable without paying. Restore purchase is on that page and in Settings.

Attach a screen recording of these steps, because the result depends on the
library of whoever tests it.

## Screenshots

6.9-inch, portrait, five at most: a post with one photograph, a post with
several, the globe while it reads the library, Loved, and Settings at Privacy.
Real memories look best. Everyone who can be recognised has to agree first.

## Turning the unlock on

1. Sign the Paid Apps agreement and fill in bank and tax details.
2. Create a non-consumable product with the id `is.replay.app.unlock`, and set
   its price, its name and a screenshot for review.
3. Set `UnlockSwitch.isBuiltOn` to true. The test that says the app sells
   nothing then fails, on purpose: change it in the same commit.
4. Add the paragraphs marked above to the description and the review notes.
5. Submit the product together with the app version. The first purchase of an
   app is reviewed with it.

To try it before that, in Xcode: edit the Replay scheme, Run, Arguments, tick
`REPLAY_UNLOCK`. The scheme already points at `ReplayAppTests/Replay.storekit`,
a local App Store that charges nothing.

## Only the owner can decide

- **The people in the intro.** The sample pages show people who can be
  recognised, some of them many at a time. Each has to agree to be in an app
  that anybody can download, or the pictures have to change.
- **The concert clip in the intro.** It shows a performance and carries its
  sound. Both belong to somebody else. Replace it, or remove its sound and ask
  about the pictures.
- **Marks of a school or a venue in the intro**, for the same reason.
- **Support address.** App Store Connect needs a support web page. The app shows
  a Contact row as soon as `AppLinks.supportAddress` is filled in. Use an
  address made for this, never a personal one: the repository is public.
- **Privacy policy address**, as above.
- **Free or paid,** and the price. The local test file says $4.99, which is a
  placeholder and not a proposal.
- **The name**, after a search for others who use it.
- **Seller details.** The name shown as the seller, the copyright line, and for
  the European Union whether you act as a trader, which publishes an address.
- **Countries.** The app is in English only.
