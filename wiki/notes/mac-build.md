---
title: Mac builds on GitHub
description: What to do when GitHub has no free Mac, and how a push starts or cancels a build
tags: [github-actions, macos-26, runner, queue, rerun, type-check, slow-expression, swift-playground, xcodebuild, swift]
updated: 2026-12-25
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
- **The disk of the Mac ignores upper and lower case.** `Typeset.swift` and `tests/typeset.swift` in one
  `swiftc` call made one object file, and the link failed. Give files different names.
- **The simulator tests run also after a failed logic test**, so one build gives all screenshots. Crash
  reports (`InkTest*.ips`) and `state-*.txt` (what a frozen app does) are in the artifact.
- The simulator does not turn to landscape on request. `--landscape` turns only the window, so that
  screenshot is on its side.
- `tests/main.swift` is one script. All its top-level names share one space, so a name that is used
  two times stops the build.
- The simulator test of text select uses simple text only. Pages with two columns or many formulas
  have no automatic test.
- **"Unable to type-check this expression in reasonable time" on the iPad, but not on the Mac.** The iPad is
  slower, and the limit is a time. On 2026-12-25 this stopped version 1.0 in `Search.swift`. Divide a long
  formula into small steps, and write the type (`let x: CGFloat = …`). Do not mix `Double`, `CGFloat` and
  plain numbers in one formula or closure. The step "Check the types of the app" now lists each expression
  above 60 ms on the Mac and fails from 200 ms.
