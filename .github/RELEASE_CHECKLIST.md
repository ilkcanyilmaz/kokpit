# v0.1.0 · macOS Source Preview

Use the exact source revision proposed for release. Keep the repository private
until the maintainer authorizes publication.

## Source and verification

- [x] Compare private `main` at `86b1b6f` with the tested PR tree. Check Git
  integrity and scan the source and Git history with Gitleaks. No secrets found.
- [x] Review the MIT license, third-party notices and demo media. Demo media
  uses fictional projects and accounts. The maintainer's name appears in
  the license and commit history.
- [x] Build and run the demo script in a clean clone. Record the 301 passing
  macOS tests as the required local check on PR #1. GitHub-hosted macOS CI
  was blocked before execution by account billing.
- [ ] Have a second person follow only the README on another Mac. Try opening
  the demo and checking the Git diff in the app. Record any missing instructions.
- [x] On macOS 27.2.1 with Xcode 27.3, verify clean-profile privacy defaults
  and account-specific WebKit cleanup with fictional cookies. Terminal output
  storage, Claude turn snapshots, live limit polling and phone access start off.
- [x] Walk through the privacy controls in a separate app copy. Verify the
  recording toggles, the default-off live polling, account sharing and phone
  access settings, and the cleanup-and-remove option for a fictional account.

## Publication

- [x] Describe the release as a macOS Source Preview. Document the Turkish UI,
  optional Claude account, data storage and experimental iPhone companion.
- [ ] Recheck the tag target, final release notes, Actions logs and public author
  details before switching visibility.
- [ ] Enable and verify private vulnerability reporting after switching visibility.
  Review Secret Scanning, Push Protection and approvals for external workflows.
- [ ] Create the `v0.1.0` tag and GitHub Release after approval.

## Later distributions

- [x] On an iPhone 16 Pro, verify QR pairing, automatic reconnect after an
  isolated server restart and rejection of the old test key after replacement.
- [ ] Before calling the iPhone companion stable, build TailscaleKit from pinned
  source in a clean environment and test network loss and Mac sleep.
- [ ] Before distributing a macOS installer, verify Hardened Runtime, Developer ID,
  notarization and first launch on a clean Mac. Follow
  [docs/RELEASING.md](../docs/RELEASING.md) and `Scripts/release-mac.sh`.
- [ ] Before the first Sparkle release, back up the private EdDSA key offline and
  check that an older signed build updates to the new one.
