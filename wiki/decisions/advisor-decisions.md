---
title: Decisions of version 1.0 (the advisor)
description: What was selected for the advisor version, why, and which earlier decisions it changes
tags: [decisions, advisor, streaming, typeset, latin-modern-math, cost, privacy, undo]
updated: 2026-12-25
---
# Decisions of version 1.0 (the advisor)

The AI assistant made these decisions alone, with permission of the user (2026-12-24). The user can
undo each of them. The design is in [the advisor](../design/advisor.md).

| Decision | Reason | Not selected |
|---|---|---|
| Work on a new branch, not in `main` | The user reviews on the iPad first and can go back with Git | A merge without a test |
| Our own math layout with the `MATH` table of Latin Modern | The answer must be on the lines, in the PDF and in the picture for Claude. It works with no internet and no package | KaTeX in a web view (cannot draw in these places), an external package (Swift Playground must download it) |
| Sketches as a small, safe part of SVG that the app draws | Claude writes SVG well. No script can run | Mermaid (needs a web view, cannot show geometry) |
| Claude writes notes as tagged text, not as JSON | Text can appear while Claude writes. JSON is only useful when it is complete | `--json-schema` |
| The live answer floats above the page until it is complete | Ink must not move while the user writes | Moving the ink with each word |
| Watch makes marks in the margin and never prints | Help that moves the ink without a request disturbs the user | Automatic printed answers |
| Watch is a question at the first start, not a silent default | It uses the Claude plan of the user | On for all |
| The panel is beside the page | The user does not want AI text to cover a textbook | A panel above the page |
| Green is only for the AI | One look shows who wrote something | The earlier blue bar |

## Earlier decisions that change

- The side by side view was delayed by the user. It is in this version, because a textbook next to a
  notebook is the normal way to study. The windows on PDF pages stay.
- AI notes were plain text. They are now Markdown with LaTeX.
- The blue bar of an AI note is now green.

## Decisions during the build

| Decision | Reason |
| --- | --- |
| One Claude Code process waits for the next question | The first word comes after about 0.75 s and not 1.56 s |
| Stop is a closed connection | The server needs no list of running questions, and an app that disappears stops Claude too |
| Stop keeps the words that arrived | The user often stops because they have read enough |
| Watch uses Sonnet and reading uses Haiku, both with low effort and in their own slot | They must be cheap, and they must never delay a direct question |
| Watch waits for a pause of 3.5 s and at least 20 s between two looks, and shows no errors | The user did not ask, so it must not disturb |
| A mark goes away when its ink is erased | The user corrected the line, so the remark is old |
| The live answer covers the writing below it, and the writing moves one time at the end | Ink that moves with each new line disturbs the eye and fills the undo steps |
| The page follows a live answer only until the user moves it | The user decides what is on the screen |
| A formula, table row or sketch is never divided between two pages | A half formula is not readable |
| An answer about a PDF page opens its small notebook immediately and beside the selected text | The user sees at once that something occurs, and can still read the text |
| The conversation belongs to the document in the open tab | It is about this subject, and it is in the backup of this document |
| The facts about the user are on the iPad, visible, and can be deleted | The user must know what the advisor knows |
| Text search is the BM25 formula in the app | It is fast, needs no other software, and it is easy to test |
| Pictures are files in the backup folder of their page | The page file stays small |
| Protocol version 2: an old app and a new server do not work together | A stream has a different form. The app says that the server is old |
| No green ink for the user | Green is the pen of the advisor |
| A two-finger tap is Undo, three fingers are Redo, and a Pencil squeeze starts the circle tool | These are the usual gestures of drawing apps, and the hand stays at the page |
| Our own picture layer for PDF pages, not `CATiledLayer` | The tile threads change the screen themselves. That stopped the app when a sheet opened at the same moment (crash report of build 6). Version 0.9 has this fault too |
| A canvas has the identity of its view, not of its document | SwiftUI kept an old and empty view when the user left a PDF and came back at once. The small notebook was then grey (seen in build 7, also in 0.9) |
| Library and welcome sheets have the size of a page, and Start is always visible | The small sheet cut off the Start button in portrait |
| Long code breaks between words. `//` is not a remark in Python | It is easier to read, and `//` is a division there |
| Cut leaves a photo on the page if it also cuts ink | The clipboard holds the ink or one photo, and nothing may get lost |
| A new notebook window goes away after a failed question only if it is empty | The user can write in it while the PC works |
| Old answers keep their rows and get smaller letters if necessary | The new letters are wider, and the ink around an old answer must not move |
| A two-finger tap does not count in the first second after a stroke starts | A resting hand can look like a tap |
| A formula that is much too wide gets more lines | Letters below 75 % of the size are difficult to read |
| The small notebooks become dots when a second document opens | Both documents need the space |

## Decisions after the first iPad test (2026-12-25)

| Decision | Reason |
| --- | --- |
| Only two AI options: **Send to AI** and **Explain** | The user found that Ask, Hint, Explain, Check, Discuss, Continue and Quiz were too many |
| Claude finds out what the user wants, in a fixed order: a written request, an answer to its question, a mistake, unfinished work, correct work, a note | The user can write "hint?" or "quiz me", or nothing. Real tests with seven sample pages gave the correct kind of help each time |
| The stars are a plain button that sends the page | A menu behind a button adds options again |
| The study guide has its own button, Summarize, beside the circle and the stars | The user asked for it. It works on the full document and is not a question |
| The conversation stays in its panel, on an answer and on a mark, but not in the circle menu | It is a follow-up and not a way to ask |
| A red margin line 24 mm from the left on full notebook pages, and answers start at its right | The user asked for it. The place is on a line of the squares |
| No margin on blank paper, small windows and PDF pages | They need their width, and a PDF has its own margin |
| Old ink and old answers do not move for the margin | Writing must stay where the user put it |
| Summarize makes a clean copy that adds nothing, and a conversation becomes the question and the correct answer | The user found the first version, a study guide, too much |
| Summarize sends pictures of the pages | Text alone lost the order of the ink and the answers |
| Plain HTTP is permitted only to local addresses and to 100.64.0.0/10 (Tailscale) | iOS blocks other addresses, and Tailscale encrypts the data |
| Summarize makes a clean notebook, and the PC files it in the user's wiki as PDF and entry | The user asked for it. See [the design](../design/clean-notebook-and-markdown.md) |
| The PC writes to Google Drive, not the iPad | Claude is on the PC in any case, and the iPad needs a sign-in or a tap in the file picker each time |
| The server writes the wiki files, and Claude only suggests the place | Page text is untrusted, so Claude has no tools |
| A second summary replaces only its own marked part of the entry | The user can add text in the wiki and does not lose it |
| A Markdown file becomes a PDF at the import | All functions of a textbook then work with no second kind of document |
