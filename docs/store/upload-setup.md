# Uploading builds to TestFlight and Google Play

Two GitHub Actions workflows build the app and upload it to the stores:

| Workflow | File | What it does |
| --- | --- | --- |
| Upload to App Store Connect | `.github/workflows/store-ios.yml` | Builds and signs the iOS app (with its Anniversaries widget) and uploads it to App Store Connect. It shows in TestFlight once Apple has processed it. |
| Upload to Google Play | `.github/workflows/store-android.yml` | Builds a signed Android App Bundle (AAB) and uploads it to the **internal testing** track. |

Both run only when started by hand (**Actions** tab > pick the workflow > **Run workflow**; there is
nothing to type) or when a tag like `v1.0.0` is pushed (which runs both). Until the
secrets below exist, each run stops at its first step with a note saying what is missing, and builds
nothing. The existing **Android test build** workflow (test APK on the `android-test` release) is
separate and unchanged.

This page is for the WikiTree Team member who sets up the store accounts. Everything here is done once,
except the certificate and profiles, which Apple makes you renew every year.

> **Before the first upload**, confirm the app id. It is `org.wikitree.treeapps` (Android package and
> iOS bundle id), `org.wikitree.treeapps.BirthdayWidget` (iOS widget) and `group.org.wikitree.treeapps`
> (iOS App Group). Neither store lets it change after the first upload. See decision 2 in `README.md`.

## Secrets and variables

Add these in the repository's **Settings > Secrets and variables > Actions** (secrets on the
**Secrets** tab, variables on the **Variables** tab). Organisation-level secrets work too. The Apple
secret names are the same as in the WikiTree Browser Extension repository, so the same certificate and
API key values can be reused.

| Name | Kind | Store | What it is |
| --- | --- | --- | --- |
| `APPLE_TEAM_ID` | variable | Apple | WikiTree's 10-character Team ID (developer.apple.com > Account > Membership details) |
| `P12_DISTRIBUTION` | secret | Apple | Apple Distribution certificate with its private key, as a `.p12`, base64 encoded |
| `P12_PASSWORD` | secret | Apple | The password the `.p12` was exported with |
| `PROVISIONING_APP_IOS` | secret | Apple | App Store provisioning profile for `org.wikitree.treeapps`, base64 encoded |
| `PROVISIONING_WIDGET_IOS` | secret | Apple | App Store provisioning profile for `org.wikitree.treeapps.BirthdayWidget`, base64 encoded |
| `API_KEY_ID` | secret | Apple | App Store Connect API key's Key ID |
| `API_ISSUER_ID` | secret | Apple | App Store Connect API Issuer ID |
| `API_KEY_P8` | secret | Apple | The API key's `.p8` file, base64 encoded |
| `APPLE_APP_ID` | variable (optional) | Apple | The app's numeric Apple ID from App Store Connect. Makes the upload more reliable. |
| `ANDROID_UPLOAD_KEYSTORE` | secret | Google | The upload keystore file, base64 encoded |
| `ANDROID_UPLOAD_KEYSTORE_PASSWORD` | secret | Google | The keystore's password |
| `ANDROID_UPLOAD_KEY_ALIAS` | secret | Google | The key's alias, for example `upload` |
| `ANDROID_UPLOAD_KEY_PASSWORD` | secret | Google | The key's password |
| `PLAY_SERVICE_ACCOUNT_JSON` | secret | Google | The service account's JSON key, pasted as it is (not base64) |
| `PLAY_RELEASE_STATUS` | variable (optional) | Google | Set to `completed` once the app's first release is out (see step 6 below). Until then uploads are drafts. |

To base64-encode a file on a Mac and put it straight into a secret with the GitHub CLI:

```bash
base64 -i distribution.p12 | gh secret set P12_DISTRIBUTION -R wikitree/wikitree-mobile-app
```

## Apple (App Store Connect and TestFlight)

1. **Team ID.** Add WikiTree's Team ID as the `APPLE_TEAM_ID` variable.
2. **Identifiers** (developer.apple.com > Certificates, Identifiers & Profiles > Identifiers):
   - an **App Group** `group.org.wikitree.treeapps`;
   - an **App ID** `org.wikitree.treeapps` with the **App Groups** capability (that group) and
     **Associated Domains** turned on;
   - an **App ID** `org.wikitree.treeapps.BirthdayWidget` with **App Groups** (the same group).
3. **Certificate.** Use WikiTree's existing **Apple Distribution** certificate (the one the browser
   extension's `P12_DISTRIBUTION` secret holds), or make one. Export it from Keychain Access with its
   private key as a `.p12`, and add it and its password as `P12_DISTRIBUTION` and `P12_PASSWORD`.
4. **Profiles** (Profiles > +, **App Store Connect** distribution): one for each App ID above, both with
   that certificate. Download them and add them as `PROVISIONING_APP_IOS` and `PROVISIONING_WIDGET_IOS`.
   If a capability is changed later, the profiles must be made again.
5. **App record.** In App Store Connect, **Apps > + > New App**: iOS, bundle id `org.wikitree.treeapps`,
   name and SKU of your choice (listing text is in `app-store-listing.md`). Its **Apple ID** (App
   Information page) goes in the `APPLE_APP_ID` variable.
6. **API key.** App Store Connect > Users and Access > Integrations > App Store Connect API. The browser
   extension's key can be reused; otherwise make one with the **App Manager** role. Add its Key ID,
   the Issuer ID shown above the list, and the downloaded `.p8` (base64) as `API_KEY_ID`,
   `API_ISSUER_ID` and `API_KEY_P8`. Apple lets you download the `.p8` only once.
7. **Run** "Upload to App Store Connect". After Apple's processing (usually 5 to 30 minutes) the build is
   in TestFlight. Add internal testers in TestFlight, or a public link for external testing (external
   testing needs a short Beta App Review first). The app already declares it uses no non-exempt
   encryption, so builds don't wait on the export compliance question.

**Every year**: when the distribution certificate is renewed, make both profiles again and update
`P12_DISTRIBUTION`, `P12_PASSWORD` and the two `PROVISIONING_*` secrets.

## Google Play (internal testing)

Google needs the very first build uploaded by hand in Play Console; the workflow does every upload after
that.

1. **App.** In Play Console (WikiTree's organisation developer account), **Create app**. Listing text is
   in `google-play-listing.md`. Keep **Play App Signing** on (the default): Google holds the key that
   signs the app for phones, and the key below only proves uploads come from WikiTree.
2. **Upload key.** Make one with Java's `keytool` and keep a backup of the file and passwords somewhere
   safe for WikiTree (if lost, Google can reset it, but that takes a support request):

   ```bash
   keytool -genkeypair -v -keystore upload.keystore -alias upload -keyalg RSA -keysize 2048 -validity 10000
   ```

   Add the base64 of `upload.keystore`, its password, the alias (`upload`) and the key password as the
   four `ANDROID_UPLOAD_*` secrets.
3. **First build, by hand.** Run "Upload to Google Play" with no `PLAY_SERVICE_ACCOUNT_JSON` secret yet.
   It builds the signed AAB and keeps it on the run page under **Artifacts**
   (`wikitree-tree-apps-aab`). Download it, unzip it, and in Play Console go to **Test and release >
   Testing > Internal testing > Create new release** and upload the `.aab`. Add testers (an email list)
   and roll the release out.
4. **Service account.** In Google Cloud Console (any project WikiTree owns), enable the **Google Play
   Android Developer API**, create a service account, and create a **JSON key** for it. In Play Console
   > **Users and permissions**, invite the service account's email address, give it access to this app
   with at least **Release apps to testing tracks** (and **View app information**), and save.
5. Add the JSON key's contents as the `PLAY_SERVICE_ACCOUNT_JSON` secret. From now on each run uploads
   to internal testing. A new service account can take up to a day before Google accepts it.
6. Google only accepts **draft** releases from the API until the app has had a release go out, so the
   workflow uploads drafts by default (press **Review release > Start rollout** in Play Console to send
   one to testers). Once the first release has rolled out, set the `PLAY_RELEASE_STATUS` variable to
   `completed` and each upload reaches internal testers by itself.

## Releasing

The version people see comes from `MARKETING_VERSION` in `ios/TreeApps.xcodeproj/project.pbxproj`
(Xcode: the TreeApps target > General > Version), and both stores use it. To release a new version,
change it there first (all four lines; it must match the version in App Store Connect).

- **One store**: run its workflow. There is nothing to type.
- **Both stores**: push a tag with the version, for example `git tag v1.0.1 && git push origin v1.0.1`.
  A tag's version wins over the project's.

Build numbers (iOS build, Android version code) are set automatically from the time of the run, so each
upload is higher than the last, re-runs included. Moving a build from testing to the public App Store or
Play production is done in App Store Connect and Play Console, after their review.

The WikiTree Browser Extension inside the app is the newest WBE preview at the time of the build (see
`docs/wbe.md`). To hold one back, pin it with `scripts/update-wbe.sh`.
