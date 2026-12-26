# Notes for AI coding agents

Follow [CONTRIBUTING.md](CONTRIBUTING.md). In short:

- Change target settings in `project.yml`, not in the generated Xcode project.
- Write user-facing strings in Turkish, the source language, and give every string an English translation:
  build, run `./Scripts/sync-strings.py`, then fill in `en` in the `Localizable.xcstrings` of `Kokpit`,
  `KokpitMobile` or `KokpitShare`. Outside SwiftUI views, wrap the text in `String(localized:)`.
- Never compare, store or send a translated string. The exception is text the Mac writes for the phone to
  show: use `String(_:in:)` with the phone's language. Code, identifiers and commit messages are in English.
- Add a regression test in `KokpitTests` and run `./setup.sh --test`.
- Never add real credentials, cookies, pairing codes, account details or personal paths.

When you open a pull request, write its description with
[.github/pull_request_template.md](.github/pull_request_template.md):

- Keep every heading and fill in every section; write "None" where one does not apply.
- Tick the boxes that apply under "Type of change", "Affected area" and "How it was tested".
- Lead the Summary with the user-visible effect and why it is needed.
- Under "How it was tested", report only checks you actually ran, and name what you did not test.
- The title is an imperative sentence describing the change.
