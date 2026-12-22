# Releasing the macOS app

The signed release is a notarized DMG. Installed copies update themselves with
[Sparkle](https://sparkle-project.org): they read
`https://github.com/ilkcanyilmaz/kokpit/releases/latest/download/appcast.xml`,
check the EdDSA signature of the new DMG and replace the app after the user
agrees. Builds from source have no update feed and never check for updates.

| | Source build (`./setup.sh`, Debug) | Release (`Scripts/release-mac.sh`) |
|---|---|---|
| Bundle identifier | `app.kokpit.dev` | `app.kokpit` |
| Signing | Ad-hoc | Developer ID, Hardened Runtime, notarized |
| Updates | Off | Sparkle, from GitHub Releases |

Both builds share `~/Library/Application Support/Kokpit/`. Don't run them at
the same time.

## One-time setup

You need a paid Apple Developer account and the maintainer's Mac.

1. **Developer ID certificate.** In Xcode, open **Settings → Accounts → Manage
   Certificates**, press **+** and choose **Developer ID Application**. Confirm
   with `security find-identity -v -p codesigning`.
2. **Notarization credentials.** Create an app-specific password at
   [account.apple.com](https://account.apple.com), then store it in the Keychain
   yourself:

   ```sh
   xcrun notarytool store-credentials kokpit-notary --apple-id <Apple ID> --team-id <Team ID>
   ```

   An App Store Connect API key (`--key`, `--key-id`, `--issuer`) works too.
3. **Sparkle signing key.** Run `./setup.sh` once, then:

   ```sh
   .build/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys
   ```

   The private key stays in your login Keychain. Back it up with
   `generate_keys -x <file>` somewhere safe and offline. **If it is lost,
   installed copies can no longer be updated.** Copy the printed public key
   into `KOKPIT_UPDATE_KEY` under the `Release` config in `project.yml` and
   commit it. The public key is not secret.
4. Optional: `brew install create-dmg` for the Finder layout with an
   Applications shortcut. Without it the script builds a plain DMG.

## Each release

1. Write release notes in Markdown, for example `docs/releases/v0.2.0.md`.
   Sparkle shows them in the update window.
2. Check the build without signing anything:

   ```sh
   Scripts/release-mac.sh 0.2.0 --dry-run
   ```

3. Build, sign, notarize and generate the appcast on a clean `main`:

   ```sh
   Scripts/release-mac.sh 0.2.0 --notes docs/releases/v0.2.0.md
   ```

   The output goes to `build/release/0.2.0/`. Install the DMG on a clean Mac or
   a separate user account and open it once before publishing.
4. Publish: tag `v0.2.0`, push the tag and create the GitHub Release with the
   DMG and `appcast.xml`:

   ```sh
   Scripts/release-mac.sh 0.2.0 --notes docs/releases/v0.2.0.md --publish
   ```

   Installed copies see the update the next time they check, usually within a
   day, or right away from **Kokpit → Güncellemeleri Denetle…**.

The build number is the commit count of `main`, so every release must come
from a later commit than the one before it. Don't mark a macOS release as a
pre-release on GitHub: the feed URL only follows the latest full release.
