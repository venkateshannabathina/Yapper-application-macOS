# Yapper

Native macOS dictation app: Swift, AppKit and SwiftUI, built by `build.sh` with `swiftc` (no
Xcode project). Read DEVELOPMENT.md for the workflow and structure.

- Build and test: `./dev.sh test`, `./dev.sh build`; `./dev.sh watch` while working.
- Which screen shows is decided only in `native/AppFlow.swift`; change the rules there, with
  a test in `tests/app-flow-check.swift`.
- Each piece of state has one owner (FlowModel, Account, Store, Updates); views don't copy it.
- Development-only UI goes inside `#if YAPPER_DEV`.
- New logic gets a test in `tests/`, listed in `TESTS` in `dev.sh`.
- Work on a branch, never on `main`. Never commit keys, certificates or `release.env` secrets.
