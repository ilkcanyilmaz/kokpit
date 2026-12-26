# Contributing to Kokpit

Contributions build and run the macOS app from source.
Small fixes to terminal behavior, accessibility, account separation, tests and
documentation are welcome. The iPhone companion is experimental. Discuss
changes to the remote protocol, stored data or dependencies before a large PR.

## Develop and test

1. Follow the [macOS setup](README.md#build-from-source). Work on a topic branch.
   Change target settings in `project.yml`. XcodeGen regenerates the Xcode project.
2. Follow [Interface text](#interface-text) when you add or change a string.
   Update the in-app help when a shortcut, setting or privacy choice changes.
3. Add a regression test in `KokpitTests`. Use temporary directories, fictional
   accounts and nonpersistent WebKit stores. Keep tests independent of real
   credentials, browser profiles and developer signing identities.
4. Run `./setup.sh --test`. For a reviewed dependency update, follow the
   [plug-in review steps](README.md#dependency-review). Check the
   [demo](README.md#try-the-demo) if you changed the main workflow.
5. Run `git diff --check` and inspect the files you plan to stage. Exclude build
   products, signing files, generated frameworks and personal workspace data.

## Interface text

The Mac and iPhone apps are in Turkish and English. Turkish is the source
language: the Turkish text in the code is also the key in the String Catalog.
Any system language other than Turkish opens the apps in English. There are
three catalogs named `Localizable.xcstrings`: in `Kokpit` (Mac), `KokpitMobile`
(iPhone) and `KokpitShare` (share extension). A string in `Shared` or
`MobileShared` is in the catalog of every target that uses it.

1. Write the text in Turkish. SwiftUI views localize literals on their own.
   Anywhere else, use `String(localized: "…")`.
2. Build, then run `./Scripts/sync-strings.py`. It adds new strings to the
   catalogs, removes unused ones and lists those without English. A target
   that you did not build is skipped. For the iPhone app, build the
   **KokpitMobile** scheme ([setup](README.md#iphone-setup)) into the same
   folder:

   ```sh
   xcodebuild build -project Kokpit.xcodeproj -scheme KokpitMobile \
     -destination 'generic/platform=iOS Simulator' -derivedDataPath .build
   ```

3. Fill in the `en` value of each listed string and build again. If you do not
   write Turkish, say so in the pull request.

`LocalizationTests` fails when a string has no translation or is missing from
the catalog. It reads the iPhone strings from the source, so it does not need an
iPhone build. The texts of the iOS permission prompts are in `project.yml` and
`KokpitMobile/InfoPlist.xcstrings`.

Keep translated text out of comparisons, stored data and the remote protocol.
Tool results for Claude stay in Turkish. The Mac writes a few messages for the
phone to show. The phone sends its language when it connects; write these
messages with `String(_:in:)` in that language. Phones that do not send one
are older, Turkish-only versions.

## Describe the pull request

Fill in every section of the [PR template](.github/pull_request_template.md)
and keep its headings. A check fails until **Summary**, **Type of change**,
**Affected area**, **What changed**, **How it was tested** and **Risks and
compatibility** are filled in. Write "None" where a section does not apply.

- **Summary:** one to three sentences. Lead with the effect a user notices,
  then why it is needed. "Fix bug" or "Update files" is not enough.
- **What changed:** a short list, user-visible changes first, then the main
  files or types. Keep one topic per PR. Split unrelated changes.
- **How it was tested:** what you ran, the macOS and Xcode versions, manual
  steps and anything you could not test. If both apps are affected, state
  which iPhone tests ran on hardware.
- **Risks and compatibility:** changes that require updating both ends of a
  connection, stored-data migrations, new permissions or privacy effects.
- **Screenshots:** for UI changes, use the demo project and crop out personal
  information.
- **Title:** an imperative sentence that says what the PR does, for example
  "Keep split terminal sizes after a window resize". It becomes the merge
  commit message.

AI coding tools are welcome. Review what they produce, and have them follow
[AGENTS.md](AGENTS.md) and the template above.

Report security problems through [SECURITY.md](SECURITY.md). Keep real terminal
output, cookies, keys and pairing images out of issues and pull requests.
