# Store listing kit

Everything needed to list **WikiTree Tree Apps** on Google Play and the Apple App Store, for when the
WikiTree developer accounts exist. The project is to move to WikiTree's own repositories, and WikiTree
submits it to the stores as owner and publisher (made by the WikiTree Apps project). Prepared November 2026,
brought up to date on 1 December 2026 from main at 5eb44a4 (WikiTree Browser Extension and Genie, voice
search, tablet layout, seven languages).

| File | What it is |
| --- | --- |
| `google-play-listing.md` | Title, short and full description, category, App content answers, release notes |
| `app-store-listing.md` | Name, subtitle, promo text, keywords, description, age rating, App Review notes |
| `description.txt` | The full description as plain text (same for both stores) |
| `privacy-policy.md` | Draft privacy policy to host on a public WikiTree page |
| `data-safety-and-privacy-labels.md` | Play Data safety form and Apple App Privacy answers, and the facts behind them |
| `PrivacyInfo.xcprivacy` | Apple privacy manifest, ready to add to both iOS targets |
| `graphics/play-icon-512.png` | Play hi-res icon (512 × 512) |
| `graphics/play-feature-1024x500.png` | Play feature graphic (1024 × 500) |
| `screenshots/android/` | Play phone screenshots, 1080 × 1920 (**not taken yet**; not in the repo) |
| `screenshots/ios/` | App Store iPhone 6.9" screenshots, 1320 × 2868 (taken mid-November, kept outside the repo; **retake** to show WBE, Genie and voice search) |
| `screenshots/ipad/` | App Store 13" iPad screenshots, 2064 × 2752, if iPad stays (**not taken yet**) |
| `tools/` | Screenshot framing and the feature graphic (see `tools/README.md`) |
| `upload-setup.md` | Setting up the GitHub workflows that upload builds to TestFlight and Google Play |

## Decisions needed (Ian / WikiTree)

1. **Permission to publish under the WikiTree name and logo**, and who at WikiTree owns the developer
   accounts (Google Play organisation account needs a D-U-N-S number; so does an Apple organisation
   account).
2. **Final app id**: currently `org.wikitree.treeapps` (Android `applicationId`, iOS bundle id, widget
   `org.wikitree.treeapps.BirthdayWidget`, App Group `group.org.wikitree.treeapps`). Cannot change after
   the first upload.
3. **Contact email** (public on both stores), **support URL** (Apple requires one), **privacy policy URL**
   (both require one, as a web page).
4. **Copyright line** for Apple, e.g. "2026 WikiTree".
5. **Icon**: the stores use the current WikiTree emblem icon. Confirm WikiTree is happy with it.
6. **Reviewer login**: a dedicated WikiTree test account for Apple and Google reviewers (not Ian's).
7. **iPad**: the iOS project targets iPhone and iPad, and the app now has a tablet layout. Keeping iPad
   means Apple also needs 13" iPad screenshots and reviews it on iPad. Recommended now: keep iPad (see
   `app-store-listing.md`); iPhone-only (`TARGETED_DEVICE_FAMILY = 1`) is the fallback.
8. **Privacy facts only WikiTree knows**: whether its servers log searches and page views by member, and
   any analytics on wikitree.com (marked CONFIRM in the privacy files).
9. **Account deletion**: wikitree.com's login page (shown inside the app) links to registration, so both
   stores will expect a way to delete the account: a public web page for Play, and an in-app link to
   start deletion for Apple. Needs a WikiTree page and probably a small ⋮ menu item.
10. **Login needed for the Tree Apps**: in November 2026 wikitree.com shows its login page instead of the
   Tree Apps to logged-out visitors, so the listing says a free account is needed and reviewers need a
   test login.
11. **AI features**: Genie and WBE's AI helpers send to the member's chosen AI provider with their own key,
   after the app's consent prompt. WikiTree should be happy to ship that, and decide whether Play's
   AI-Generated Content policy needs a "Report" link (see `google-play-listing.md`).

## Code changes still needed before submitting (not made here)

- Release signing key for Android: done as repository secrets used by the Google Play workflow (see
  `upload-setup.md`); `android/app/testing.keystore` stays test-only.
- Add `PrivacyInfo.xcprivacy` to the TreeApps and BirthdayWidget targets (the widget's copy can leave out
  the collected data types, which only the app sends).
- ~~Add `ITSAppUsesNonExemptEncryption = NO` to the iOS Info.plist.~~ Done.
- Real version numbers: the store workflows take them from the iOS project's `MARKETING_VERSION`, or
  from a tag like `v1.0.1` (see `upload-setup.md`). Test builds keep `0.1.<CI run>`.
- Check the Play target API level required at submission time (the app targets 36).
- The WBE build the app ships with comes from WBE's preview release (`shared/wbe.lock`). Lock the build
  you test for submission, and check its features and hosts against `data-safety-and-privacy-labels.md`.
- Host `assetlinks.json` and `apple-app-site-association` on wikitree.com (see `docs/wikitree-link-setup.md`)
  so links open in the app; the description says links "can" open in the app, which stays true either way.

## Screenshot sizes used

- **Google Play phone**: 9:16 PNG, 1080 × 1920 (Play limits: 2 to 8 images, sides 320 to 3840 px, long
  side at most twice the short side; 4 or more at 1080 px+ make the app eligible for promotion). The
  emulator's 1080 × 2400 captures are too tall for that ratio, so each is placed on a 1080 × 1920 canvas
  with a caption.
- **App Store iPhone 6.9"**: 1320 × 2868 portrait (the one size Apple now requires; it scales it for the
  smaller iPhones). Taken from an iPhone 17 Pro Max Simulator.
- People shown are public profiles (Windsor-1, Thomas-30484 and similar). No logged-in member data is
  shown.
- **App Store iPad 13"** (if iPad stays): 2064 × 2752 portrait or 2752 × 2064 landscape, from the iPad
  Simulator. Landscape shows the settings column beside the chart best.
- **Google Play tablet** (optional): 7" and 10" sets, same limits as phones, from the `Pixel_Tablet` emulator.
- Never show an AI key, WBE's AI Settings with a key filled in, or wikitree.com's own login page. Show the
  app's own login form if a login is shown at all.

## Suggested screenshot set (both stores)

1. Fan Chart full screen, landscape (rotated into the portrait frame), caption "Over 30 WikiTree Tree Apps".
2. Start screen with search, Saved and Recent people, caption "Find anyone fast".
3. Voice search filled in from "John Smith, born 1850 in Yorkshire", caption "Or just say a name".
4. Descendants or Ahnentafel with the controls shown, caption "Every app's own settings".
5. A profile in the page sheet with the WBE menu open, caption "The WikiTree Browser Extension, built in".
6. Genie answering a question from the start screen, caption "Ask Genie" (without showing a key).
7. Family Timeline or CC7 Views, caption "Timelines, statistics and more".
8. Anniversaries with the widget, or dark mode, caption "Made for your phone".
