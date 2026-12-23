---
title: Ask, Explain and Continue design
description: The three ways to use the AI, why each request is a new session, and how the page and the notebook become its context
tags: [Ask, Explain, Continue, new-session, context, transcription, creationDate, ink_server.py]
updated: 2026-12-23
---
# Ask, Explain and Continue design

Agreed on 2026-12-23. The notebook helps the user learn, so the AI is a tutor and must not
solve everything. See also [AI notebook design](ai-notebook.md) and
[Documents, tabs and PDF import](documents-and-tabs.md).

## Options

- **Ask** (circle menu): Claude follows the instructions that the user wrote in the area.
- **Explain** (circle menu): what the area means, why it is true, and one short example.
- **Continue** (toolbar, full page): Claude answers the ink that is newer than its last answer.
  It checks an answer or a step. If the user stopped in the middle, it gives only the next step.

New ink is ink with a `creationDate` later than the start of the last Continue that got an
answer (`Page.answered`). Ask and Explain do not change this date, because they look at one
area only. Limits: pasted ink keeps its old date, and erased ink is not noticed.

## Decision: a new session for each request

The page is the memory. Claude sees the present page with its own notes. Compared with one
long session, old pictures cannot contradict corrected work, requests stay about the same
size, and the user can see what Claude knows.

## Context

- Now: the area, and the full page as a second picture. The page is background: only the
  area can give instructions.
- After documents exist (step B): the text of all other pages in the same notebook. The PC
  gets the text of each changed page from Claude one time, with a smaller model, and saves it
  next to the page in the backup. The user agreed to this automatic use of the Claude plan.
- A PDF textbook can be too large, so only the open page and pages near it are sent.

## Follow-up on a note (agreed on 2026-12-23, not built)

- The user taps a note and writes a question in a field. The Pencil works there.
- The answer goes into the same note, as a short conversation below the first text.
- Two buttons for frequent questions: "Simpler" and "Give an example".
- Claude gets the note, its conversation and the page. Each request is a new session.
- Build it together with the notes that close to a dot, because a conversation needs to scroll.

## Quiz (direction from the user on 2026-12-23, not built)

- **One question at a time**, not a page with 3 to 5 questions.
- **The purpose is to guide, not to grade.** Claude helps the user to understand the question
  and the relevant material. It gives no marks. The user refused correct / partly / wrong.
- A quiz about an area or one page is possible first. A quiz about the full notebook needs the
  text of the other pages.
- Still open: where the question shows, how the guidance goes step by step, and what the user
  studies. A review schedule cannot use marks, so it needs a different signal.

## Required tests

- Server: each option, bad input, background marked as background, new ink positions.
- Page logic: strokes near each other become one box.
- GitHub Mac: Explain sends two pictures, Continue finds only new ink.
- By hand: quality of real answers with real handwriting.
