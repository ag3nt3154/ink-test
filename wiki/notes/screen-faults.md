---
title: Two screen faults and their causes
description: Why the app closed when a sheet opened over a PDF page, and why a notebook window was grey after a change of document
tags: [catiledlayer, crash, core-animation, main-thread, swiftui, uiviewrepresentable, identity, pdf, window]
updated: 2026-12-25
---

# Two screen faults and their causes

Both faults are in version 0.9 too. Version 1.0 corrects them.

## The app closes when a sheet opens

- **Seen:** crash reports of build 6. The library or the settings opened while a PDF page was drawn.
- **Report:** `CAImageProviderThread`, `CA::Transaction::commit`, then `_AssertAutoLayoutOnAllowedThreadsOnly`.
  None of our code is in it.
- **Cause:** `CATiledLayer` commits its tiles from its own threads. That commit also took the layout of the
  new sheet, and layout is permitted only on the main thread.
- **Correction:** `PDFPicture` in `PDFSheet.swift`. It draws in the background and sets the picture on the
  main thread. `PicturePlan` in `PageGeometry.swift` limits the memory.
- **Rule:** do not use `CATiledLayer` again. Do not change a layer from a background thread.

## A notebook window is grey

- **Seen:** the picture `8-slide.png`, after the test left a PDF and came back in the same moment.
- **Cause:** SwiftUI calls `makeUIView` one time for each identity. The document had the same id, so SwiftUI
  kept the old `PagesView`, which was closed and empty.
- **Correction:** `.id(ObjectIdentifier(view))` on each `CanvasView` whose view can change.
- **Test:** `filledWindows` counts the views that really are on the screen with their pages.

See also [Mac builds](mac-build.md) and [the decisions of version 1.0](../decisions/advisor-decisions.md).
