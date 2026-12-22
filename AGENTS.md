# ink-test

A personal iPad app that tests handwriting with PencilKit. It is not for the App Store.

- `InkTest.swiftpm/` is the full app. It opens in Swift Playground on the iPad.
- Development is on Windows, so Swift cannot be compiled locally. GitHub Actions
  (`.github/workflows/build.yml`) compiles the app on a Mac runner.
- Mac minutes are limited on a private repo. Put related changes in one push.

## Commands

- Start a build: `gh workflow run build.yml`
- Read errors: `gh run view <id> --log-failed`
- Get screenshots and the unsigned app file: `gh run download <id> -n InkTest -D out`

## Rules

- The repo is the source of truth. Copy edits from Swift Playground back here.
- The simulator cannot test Pencil feel, palm rejection or ink delay. Use the iPad.
