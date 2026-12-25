---
title: The advisor - product design of version 1.0
description: The AI as an advisor beside the user - live answers on the page, margin marks, a conversation panel, real math and sketches, and study tools
tags: [advisor, streaming, typeset, latex, markdown, sketch, watch, marks, panel, split-view, navigator, quiz, ink_server.py]
updated: 2026-12-25
---
# The advisor: product design of version 1.0

The user gave full autonomy on 2026-12-24, also over earlier decisions, and tests only the finished
app. Branch: `feature/advisor`. It builds on `feature/new-ai-notes`. Status: built, waits for the iPad test.
The reasons are in [the decisions of version 1.0](../decisions/advisor-decisions.md).

**Goal:** the AI is like a senior engineer or a PhD advisor who sits beside the user, sees the page
and the textbook, and guides more than it solves.

## Parts

1. **Live answers.** An answer appears word by word at its final place on the page. When it is
   complete, the writing below moves and the answer is printed there. The user can stop it.
2. **Real typesetting** (`Typeset`). Markdown, LaTeX layout, code, tables and sketches, drawn by
   the app. One engine for the page, the panel, the PDF and the picture for Claude.
3. **Watch.** After a pause in the writing, the advisor looks at the new ink. It is silent, or it puts a
   small green mark in the margin. A tap opens the mark. Nothing on the page moves.
4. **Two ways to ask:** Send to AI (Claude finds out what the user wants, also a hint, a check or a quiz)
   and Explain. Summarize, a button of its own, makes a [clean notebook](clean-notebook-and-markdown.md).
5. **Conversation panel** at the side. The page becomes narrower, so the panel covers no text. An
   answer can be put on the page.
6. **Context:** page text of the textbook, its contents list, the best pages for the question, the text of
   other notebook pages, and what the advisor knows about the learner.
7. **Two documents side by side.** Claude then sees both. The small notebook windows become dots,
   because the second document needs the space.
8. **Navigator:** page pictures, contents, bookmarks, and a list of all AI notes.
9. **Search** in names, textbooks, handwriting and AI notes.
10. **Writing tools:** pen, pencil, highlighter, widths, more colors, move tool, paper styles, pictures.

## Look

White paper on a cool gray desk. **Green is only for the AI**: the advisor writes with a green pen, and
the user has other colors. The other controls are dark ink blue.

## Safety

Claude Code still runs with no tools. Page text, textbook text and transcripts are material and not
instructions. Only the words that the user types in the panel, or writes in the asked area, are requests.

## Required tests

- Mac, no simulator: typesetting (line breaks, fractions, stretched brackets, bad input), page flow
  with parts that must not be divided, search, and old files.
- Server: the stream, notes in parts, stop, bad input, context limits, no tools.
- Simulator: a live answer, marks, panel, split view, navigator, library, and all earlier tests.
- By hand on the iPad: Pencil feel, real answers, the Pencil squeeze.
