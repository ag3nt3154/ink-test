---
title: Decisions of version 1.0 (the advisor)
description: What was selected for the advisor version, why, and which earlier decisions it changes
tags: [decisions, advisor, streaming, typeset, latin-modern-math, cost, privacy, undo]
updated: 2026-12-24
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
