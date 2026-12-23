---
title: Mac builds on GitHub
description: What to do when GitHub has no free Mac, and how a push starts or cancels a build
tags: [github-actions, macos-26, runner, queue, rerun, xcodebuild, swift]
updated: 2026-12-23
---

# Mac builds on GitHub

Swift does not compile on the Windows PC, so each check of the app needs a Mac at GitHub.

- **"The job was not acquired by Runner of type hosted"** after 15 minutes means that GitHub had no
  free Mac. It is not an error in the code. Start the same build again with `gh run rerun <id>`.
  On 2026-12-23 this occurred many times. Wait about 10 minutes between tries.
- **A new push to the same branch cancels the running build** if it changes the app, tests, server or
  workflow. A push with only `wiki/` or `AGENTS.md` starts no build and cancels none.
- **The app compiles also after a failed page test** (`!cancelled()` in `build.yml`), so that one
  try shows as many errors as possible.
- `tests/main.swift` is one script. All its top-level names share one space, so a name that is used
  two times stops the build.
- The simulator test of text select uses simple text only. Pages with two columns or many formulas
  have no automatic test.
