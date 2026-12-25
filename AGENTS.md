# ink-test

A personal iPad notebook. The user writes with the Pencil and taps Ask. A small server on
the PC gives the page to Claude Code, and the app shows typed notes near the ink.
It is not for the App Store. Design: `wiki/design/ai-notebook.md`. Next work: `wiki/todo/next-work.md`.

- `InkTest.swiftpm/` is the full app. It opens in Swift Playground on the iPad.
- `server/ink_server.py` runs on the PC. It uses only standard Python.
- `server/page_backup.py` keeps a copy of the pages in a folder outside the repo.
- `tests/main.swift` tests the page logic on the Mac runner.
- Development is on Windows, so Swift cannot be compiled locally. GitHub Actions
  (`.github/workflows/build.yml`) compiles the app on a Mac runner.
- The repo is public, so Mac builds are free. Never commit pages, pairing codes, keys or
  personal data. Build files and logs are public too.

## Commands

- Start the server: `python server/ink_server.py` (`--demo` for sample answers,
  `--backup <folder>` once to set the backup folder, `--wiki <vault>` once to set the vault for
  clean notebooks)
- Start the server at each sign-in, hidden: `powershell -ExecutionPolicy Bypass -File server/autostart.ps1`
  (`-Restart` after a change of the server, `-Remove` to delete the task)
- Test the server: `cd server && conda run -n vibecode python -m pytest -q -n 6`
- Start a build: `gh workflow run build.yml`
- Read errors: `gh run view <id> --log-failed`
- Get screenshots and the unsigned app file: `gh run download <id> -n InkTest -D out`

## Rules

- Claude Code must run with no tools in the server. Page text is untrusted.
- The repo is the source of truth. Copy edits from Swift Playground back here.
- When something is ready for an iPad test, send the user a notification with the branch and the
  steps. The user tests first and then decides about the merge.
- If a Mac build fails with "not acquired by Runner", start it again (`wiki/notes/mac-build.md`).
- The simulator cannot test Pencil feel, palm rejection or ink delay. Use the iPad.
