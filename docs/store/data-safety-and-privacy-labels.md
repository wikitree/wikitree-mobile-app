# Google Play Data safety and Apple App Privacy answers

Recommended answers, worked out from the code on main (5eb44a4, 22 November 2026). **WikiTree must confirm the parts about
its own servers** (marked **CONFIRM**), because once WikiTree publishes the app, data the app sends to
wikitree.com counts as data "the developer collects".

## What the app actually does (the facts behind the answers)

| Data | Leaves the phone? | Where it goes | Kept by the app? |
| --- | --- | --- | --- |
| Email + password at login (`WikiTreeLogin.kt`, `LoginView` in `People.swift`) | Yes, HTTPS | api.wikitree.com / www.wikitree.com login only | No. Password field cleared after the attempt |
| WikiTree user ID (from WikiTree's login cookies) | Yes, as cookies | wikitree.com | Cookies in the web view store |
| Search text, WikiTree IDs viewed, Tree Apps opened | Yes | wikitree.com, api.wikitree.com | Recent list on the phone |
| Saved / Recent people | No | | SharedPreferences / UserDefaults |
| Watchlist copy (names, IDs, dates, places of other people) | Downloaded, not uploaded | | `watchlist.tsv` / App Group defaults |
| Chart screenshot for sharing | Only where the user sends it (share sheet) | user's choice | Cache file |
| Biography read aloud | No (on-device TTS) | | No |
| Voice search (microphone beside the name search; `VoiceSearch.kt`, `VoiceSearch.swift`) | Android: the app opens the phone's own speech recognition screen (Google's on most phones), which records and recognises the speech itself; the app gets back only the text, and has no microphone permission. iPhone: Apple's Speech framework, on the device when the phone supports it, otherwise Apple's speech service. Both get up to 100 names from the member's watchlist, Saved and Recent people as spelling hints (Android 13 and later, and iPhone) | Google's or Apple's speech recognition, never WikiTree or the app's makers | The recognised text goes into the search box; no audio is kept. The chosen recognition language is a setting |
| Ask Genie (start screen) | The question goes to Genie in WBE on a wikitree.com page sheet; Genie searches WikiTree. It reaches an AI provider only through the WBE AI row below | wikitree.com (and the AI provider, if the member set one up) | No, beyond WBE's own settings |
| WBE settings (`Wbe.kt`, `Wbe.swift`), including the member's AI key if they enter one | No sync. On the phone only | | SharedPreferences `wbe_sync`/`wbe_local` / `Application Support/wbe/*.json`. **Kept out of phone backups**: Android excludes `wbe_sync` and `wbe_local` from Auto Backup and device transfer (`res/xml/backup_rules.xml`, `data_extraction_rules.xml`); iPhone marks `Application Support/wbe/` as excluded from iCloud and computer backups |
| Notifications | Local only, no push service | | |
| Location, contacts, photos, camera | Not used. Microphone only for voice search, above | | |
| WBE AI features (optional, member's own API key): the question and details from the WikiTree pages used (names, dates, places of people) | Yes, HTTPS, only after the member allows each provider once | The AI provider the member chose (OpenAI, Google, Anthropic, Perplexity, xAI, Ollama) | The key and WBE settings, on the phone |
| Analytics, crash reporting, ads, third-party SDKs | None (Android dependencies are only androidx webkit, browser, core; iPhone uses only Apple frameworks). WBE is bundled as files from its own release, not an SDK; no analytics code was found in a November webview build | | |

Other hosts the Tree Apps pages load code or fonts from: cdnjs.cloudflare.com, cdn.jsdelivr.net, unpkg.com,
fonts.googleapis.com / fonts.gstatic.com, ajax.googleapis.com, cdn.datatables.net, cdn.sheetjs.com,
d3js.org, plus.wikitree.com (WT+ Maps). These are static file downloads; no user data is sent to them
beyond the IP address of the request.

WBE, on the page sheet, also talks to WikiTree's other servers (apps.wikitree.com, plus.wikitree.com,
api.wikitree.com) and, for a few features, public services such as OpenStreetMap place lookups
(nominatim.openstreetmap.org, photon.komoot.io) and map tiles. Most of the other web addresses in WBE are
plain links the member taps (FamilySearch, Find a Grave and the like), which open in the browser. Checked
against a November 2026 webview build; **CONFIRM** against the build the app ships with.

---

## Google Play: Data safety form

**Does your app collect or share any of the required user data types?** Yes.

**Is all of the user data collected by your app encrypted in transit?** Yes (HTTPS only; the manifest
allows no cleartext traffic by default on targetSdk 35).

**Do you provide a way for users to request that their data is deleted?** Yes: the app's own data is
deleted by logging out / clearing data; WikiTree account data via **[WikiTree's account-closing help
page, CONFIRM]**. Play asks for a URL if the app lets people *create* an account. The app's own login does not, but
wikitree.com's login page, which appears inside the app (the Tree Apps page shows it to logged-out
visitors, and the login's "Web page" button opens it), has a "click here to register" link. So both stores
will most likely treat the app as allowing account creation: Play then needs a public "delete your
WikiTree account" URL, and Apple (guideline 5.1.1(v)) needs a way to *start* account deletion from inside
the app, e.g. a "Delete WikiTree account" item in the ⋮ menu opening WikiTree's deletion page. **CONFIRM**
with WikiTree.

### Data types

| Category / type | Collected | Shared | Optional? | Purposes | Notes |
| --- | --- | --- | --- | --- | --- |
| Personal info > **Email address** | Yes | No | Required (wikitree.com shows its login page to logged-out visitors of the Tree Apps) | Account management | Sent to WikiTree's login |
| Personal info > **User IDs** | Yes | No | Required | App functionality, Account management | WikiTree ID in login cookies |
| App activity > **In-app search history** | **CONFIRM**: Yes only if WikiTree logs API search requests beyond answering them | No | Required | App functionality | If WikiTree keeps no such logs, leave unticked (ephemeral processing is exempt) |
| App activity > **Other user-generated content** | No | | | | The app only reads profiles; editing happens on the website |
| Web browsing | **CONFIRM** | No | | | Only if WikiTree's server logs/analytics of page views are tied to the user |
| App info and performance > Crash logs, Diagnostics | No | | | | No crash reporting |
| Device or other IDs | No | | | | No advertising ID; the app declares no AD_ID permission |
| Audio > **Voice or sound recordings** | No | | | | Voice search: on Android the system's recogniser app does the recording, and the app only receives text. Processing on the device is not "collected" |
| Location, Financial, Health, Messages, Photos, Files, Calendar, Contacts | No | | | | |

Password: Play's form has no "password" type; credentials sent only to authenticate are covered by
"Account management" under Email address / User IDs.

**WBE AI features (CONFIRM wording at submission):** the member starts each request, with their own key,
after a consent prompt naming the provider. Play counts a transfer the user starts, with prominent
disclosure and consent, as not "shared"; it is still data leaving the phone, so tick **Other user-generated
content** (the question) and, if names, dates and places of people count as personal info in the form's
sense, **Personal info > Other info**, as Collected, Optional, purpose App functionality. On Apple's label
the same items fall under **Other User Content**, not linked, not tracking.

"Shared" means sent to a *third party*. Data the app sends to WikiTree is not "shared" once WikiTree is the
developer. If the app were ever published by someone other than WikiTree, the same rows would become
"Shared" with WikiTree.

**Voice search (CONFIRM wording at submission):** the app never handles audio on Android (no `RECORD_AUDIO`
permission), so nothing is declared. The spelling hints it passes to the recogniser are names from the
member's own lists, handed on the phone to a system app the member chose to use.

**Backups:** Android Auto Backup is on, so the app's settings, Saved and Recent people and the watchlist
copy can be in the member's Google backup. That backup is the member's own and end-to-end encrypted, so
Play does not count it as collection. WBE's settings, which can hold the member's AI key, are excluded
from backups and from moving to a new phone on both platforms, so the key really stays on the phone.
After a restore or a new phone the member enters the key and WBE settings again.

### Other Play declarations

- **Ads**: No. **Advertising ID**: not used (the app has no `com.google.android.gms.permission.AD_ID`).
- **Permissions**: `INTERNET`, `POST_NOTIFICATIONS` (optional Anniversaries reminder, asked at the moment
  the user turns it on), `RECEIVE_BOOT_COMPLETED` (re-arms the daily widget/reminder alarm). None are
  sensitive permissions needing a declaration form.
- **Target API level**: the app targets 35. **CONFIRM at submission time** the level Play requires for
  new apps then (Play normally requires the latest-but-one; from 31 August 2026 that may be 36).

---

## Apple: App Privacy ("nutrition label")

**Do you or your third-party partners collect data from this app?** Yes.

| Data type | Collected | Linked to the user's identity | Used for tracking | Purpose |
| --- | --- | --- | --- | --- |
| Contact Info > **Email Address** | Yes | Yes | No | App Functionality |
| Identifiers > **User ID** | Yes | Yes | No | App Functionality |
| Search History | **CONFIRM** (same test as Play) | Yes | No | App Functionality |
| Browsing History | **CONFIRM** (only if WikiTree logs page views by member) | Yes | No | App Functionality |
| User Content > **Other User Content** | Yes, only when the member uses WBE's AI features with their own key (the question, and names, dates and places from the pages used, go to the provider they chose) | No | No | App Functionality |
| User Content > **Audio Data** | No (**CONFIRM**). Voice search runs on the device where the phone supports it; otherwise Apple's own speech service does it. Apple's guidance counts data the developer or its partners can access; Apple's speech service is neither. | | | |
| Everything else (Location, Contacts, Health, Financial, Usage Data, Diagnostics, Purchases, Sensitive Info, Photos, Device ID, etc.) | No | | | |

**Tracking: No.** The app never links its data with other companies' data for advertising, and has no
App Tracking Transparency prompt (it does not need one).

Resulting label: **"Data Linked to You: Contact Info, Identifiers"** (plus Search/Browsing History if
WikiTree confirms), **"Data Not Linked to You: User Content"**, **"Data Used to Track You: none".**

**Permission prompts the app shows on iPhone:** Microphone and Speech Recognition (only when the member
first taps the voice search microphone; the texts are in `ios/TreeApps/Info.plist`), Notifications (only
when the Anniversaries reminder is turned on), and the app's own "Send to <provider>?" prompt before WBE's
AI features send anything.

### Privacy manifest (required, currently missing)

Apple rejects uploads that use "required reason" APIs without a privacy manifest. The app and the widget
both use `UserDefaults` (the widget through the App Group), so each target needs a `PrivacyInfo.xcprivacy`.
A ready file is in `PrivacyInfo.xcprivacy` next to this document. To use it, add a copy to the
**TreeApps** target and another to the **BirthdayWidget** target in Xcode (one code change, not made here).

It declares: no tracking, no tracking domains, the collected data types above (email address and user ID,
linked; other user content for the optional AI features, not linked), and
`NSPrivacyAccessedAPICategoryUserDefaults` with reasons `CA92.1` (the app's own defaults) and `1C8F.1`
(the App Group shared with the widget). Before release, run Xcode's **Generate Privacy Report** on the archive to check nothing else needs declaring.

### Export compliance

The app uses only the system's HTTPS (no own encryption). In App Store Connect answer that it uses
exempt encryption. To skip the question on every build, add `ITSAppUsesNonExemptEncryption = NO` to the
app's Info.plist (another small code change, not made here).
