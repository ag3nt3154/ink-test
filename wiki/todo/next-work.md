---
title: Order of the next work
description: What is done, what is in progress and which feature comes next in the notebook app
tags: [ipad, roadmap, order, status, handwriting-to-text, summary, quiz, sidebar]
updated: 2026-12-25
---

# Order of the next work

## Status on 2026-12-25

- In `main`, tested by the user on the iPad: version 0.9.
- On `feature/advisor`: version 1.0, [the advisor](../design/advisor.md). It contains
  `feature/new-ai-notes`, handwriting to text, the study guide, the quiz, the side by side view, the
  navigator, search and pictures. The user tests it on the iPad and decides about the merge.

## After the iPad test

1. Correct what the user finds. The simulator cannot test the Pencil, so look there first: the
   two-finger tap for Undo with a resting hand, the squeeze, and the ink delay with a long answer.
2. Export the study guide [to the wiki](reorganize-notes.md). The app can already export a
   document as Markdown.

## Later, with no order

- [Use outside the home network](use-outside-home.md).
- [Run handwritten code and give Claude tasks](run-code-from-notebook.md). It needs the private
  connection first.
- A review schedule for the quiz questions, see [the options of Ask](../design/ask-options.md).

## Questions for the user

- Is A6 the correct size for the notebook windows? Ask after the iPad test.
- Is Watch useful, or does it disturb? It uses the Claude plan of the user.
