# WikiTree Tree Apps for mobile

A phone app that shows the [WikiTree Tree Apps](https://www.wikitree.com/apps/) with nearly the whole
screen given to the app itself. It is a thin shell: it loads the real Tree Apps page from wikitree.com,
hides the site's header, Tree App/ID bar and footer, and adds a slim bar of its own. The Tree Apps
themselves come from [wikitree/wikitree-dynamic-tree](https://github.com/wikitree/wikitree-dynamic-tree),
so fixes there appear in the app without a new release.

## Layout

| Folder | What's in it |
| --- | --- |
| `shared/` | Pieces any platform can use. `shell.js` is injected into the Tree Apps page to hide the site bars and report state (person, app, login) to the shell. `views.json` is the Tree App list used before the page loads its own. `pages.js` is injected into the wikitree.com pages the app opens over a chart; on phones it gives G2G's question lists a compact layout and makes the site's footer smaller. `wbe.lock` names the WikiTree Browser Extension release (preview) whose newest build the app bundles (fetched at build time into `shared/wbe/`). |
| `android/` | The Android app (Kotlin, one Activity with a WebView). |
| `ios/` | The iPhone and iPad app (SwiftUI, a `WKWebView`, plus the Anniversaries widget), using the same `shared/` files. Open `ios/TreeApps.xcodeproj` in Xcode and run it in the Simulator (step by step: [docs/feature-list-and-simulator-guide.md](docs/feature-list-and-simulator-guide.md)). |

## The shell's bar

- **Tree App name**: tap to switch apps. The page switches in place, without reloading.
- **WikiTree ID**: tap to change person.
- **⋮ menu**: Apps login/logout, reload, open the profile or page in the browser, and a switch to show the
  site's own bars again if something is hidden that shouldn't be.

Each Tree App's own settings and controls are left exactly as they are on the website. On tablets they
dock in a column beside the chart (or below it in portrait).

## What else the app does

- **Start screen**: search by name or WikiTree ID, or say a name with the microphone (voice search, using
  the phone's own speech recognition), Saved and Recent people, and Ask Genie.
- **People**: long-press anyone to open them in another Tree App, see the profile, hear the biography
  read aloud, save, share or copy the ID. **Anniversaries** from the member's watchlist, with a
  home-screen widget and an optional morning reminder.
- **Charts**: share a whole chart as a picture, print it or save it as a PDF, or open it in the phone's
  browser. Wide charts turn to landscape on phones.
- **WikiTree pages** (profiles, edit pages) open in a sheet over the chart with the WikiTree Browser
  Extension running on them, including Genie and its AI features with the member's own key. See
  [docs/wbe.md](docs/wbe.md).
- A **No connection** screen with Retry, dark mode, and wikitree.com links that can open in the app once
  WikiTree hosts the link files ([docs/wikitree-link-setup.md](docs/wikitree-link-setup.md)).

The full list, and how to try the iPhone version in the Simulator, is in
[docs/feature-list-and-simulator-guide.md](docs/feature-list-and-simulator-guide.md).

## Languages

The app's own words are in English, German, Dutch, French, Swedish, Spanish and Italian, following
the phone's language. The translations are machine-made and waiting for review by native-speaking
WikiTree members. See [docs/translations.md](docs/translations.md) for how to check them, add a
language or add a new string.

## Trying the Android app

Every push to `main` builds an APK with GitHub Actions and attaches it to the
**Android test build** release (tag `android-test`). Open that release on your phone, download
`wikitree-tree-apps.apk` and install it (Android will ask you to allow installs from your browser the
first time). New builds install over the old one.

To build locally: open `android/` in Android Studio, or run `./gradlew assembleDebug` in `android/`.

## Before a store release

The listing text, privacy answers, privacy policy draft and the decisions still open are in
[docs/store/](docs/store/README.md). In short:

- Choose the final application id (currently `org.wikitree.treeapps`); it can't change after the first upload.
- Sign with a private release key kept out of this repo. `android/app/testing.keystore` is a throwaway key
  for test builds only.
- Publish under a WikiTree Apps project developer account.
- List it in both stores as **WikiTree Tree Apps**. The label under the icon stays "Tree Apps" (`app_name` on
  Android, `CFBundleDisplayName` on iPhone): the full name is too long for a home screen and would be cut
  short, and the icon already carries the WikiTree emblem.
