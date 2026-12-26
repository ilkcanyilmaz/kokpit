<!--
Thanks for contributing! Fill in every section. Replace the comments with your
own text and keep the headings as they are: a check reads them.
Türkçe yazabilirsiniz; başlıkları değiştirmeyin.
-->

## Summary

<!-- One to three sentences: what this PR does and why it is needed.
     Lead with the user-visible effect, e.g. "Split terminals keep their
     size after the window is resized, instead of collapsing to one row." -->

## Type of change

<!-- Tick one or more. -->

- [ ] Bug fix
- [ ] New feature
- [ ] Behavior or UI change to an existing feature
- [ ] Refactor (no behavior change)
- [ ] Tests only
- [ ] Documentation only
- [ ] Dependency, build or CI

## Affected area

- [ ] macOS app
- [ ] iPhone companion
- [ ] Remote protocol (`Shared/RemoteProtocol.swift`, `Shared/RemoteSocket.swift`)
- [ ] Stored data, privacy or accounts
- [ ] Documentation, scripts or CI

## What changed

<!-- A short list, user-visible changes first, then the notable code changes.
     Name the main files or types touched. -->

-

## How it was tested

<!-- Tick what you ran and add any manual steps. Say what you could not test. -->

- [ ] `./setup.sh --test` passes
- [ ] Added or updated a regression test in `KokpitTests`
- [ ] Checked the README demo (`./Examples/create-demo.sh`)
- [ ] Tested the iPhone companion on hardware

macOS / Xcode version:

Manual steps:

## Screenshots

<!-- UI changes only: before and after, taken with the demo project.
     Crop out names, e-mail addresses, paths and terminal output. Otherwise write "None". -->

## Risks and compatibility

<!-- Anything a reviewer should look at closely: changes that need both apps
     updated together, stored-data migrations, new permissions or network
     access, privacy effects. Otherwise write "None". -->

## Related issues

<!-- e.g. "Closes #12". Discuss large changes in an issue first. Otherwise write "None". -->

## Checklist

- [ ] User-facing strings are in Turkish with an English translation (Mac app) and the in-app help is updated if a shortcut, setting or privacy choice changed
- [ ] No real credentials, cookies, pairing codes, account details or personal paths in code, tests, logs or screenshots
- [ ] `git diff --check` is clean and no build products or signing files are included
