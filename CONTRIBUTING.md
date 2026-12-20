# Contributing to Kokpit

The first preview focuses on building and running the macOS app from source.
Small fixes to terminal behavior, accessibility, account separation, tests and
documentation are welcome. The iPhone companion is experimental. Discuss
changes to the remote protocol, stored data or dependencies before a large PR.

## Develop and test

1. Follow the [macOS setup](README.md#macos-quick-start). Work on a topic branch.
   Change target settings in `project.yml`. XcodeGen regenerates the Xcode project.
2. Keep user-facing strings in Turkish. Update the in-app help when a shortcut,
   setting or privacy choice changes.
3. Add a regression test in `KokpitTests`. Use temporary directories, fictional
   accounts and nonpersistent WebKit stores. Keep tests independent of real
   credentials, browser profiles and developer signing identities.
4. Run `./setup.sh --test`. For a reviewed dependency update, follow the
   [plug-in review steps](README.md#dependency-review). Check the
   [demo](README.md#try-the-demo) if you changed the main workflow.
5. Run `git diff --check` and inspect the files you plan to stage. Exclude build
   products, signing files, generated frameworks and personal workspace data.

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
