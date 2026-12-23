---
title: Make a clean typed summary of notes and save it in the wiki
description: Later work - the AI turns mixed handwriting and AI notes into a typed summary for the wiki in Google Drive
tags: [ipad, notebook, ai-notes, summary, wiki, markdown, mermaid, learning]
updated: 2026-12-23
---

# Make a clean typed summary and save it in the wiki

The user wants this later (2026-12-23). After some work, a notebook is a mix of the user's
handwriting and AI notes. The AI makes a clean summary as text, not handwriting, and the user
saves it in the wiki in Google Drive. The wiki is then the permanent store of knowledge, and the
user does not have to search in the raw notes.

## Decided by the user (2026-12-23)

- All raw handwriting goes through Claude Code, which makes a clean, professional version.
- Text becomes Markdown. Diagrams become Mermaid.
- The app shows the generated version first. The user then decides: improve it, review it, or save it.
- The summary opens in a floating window. The user checks it there and decides to save it or not.
- Save writes a Markdown file in Google Drive, in `black_grimoire/wiki/knowledge/<subject>/`.
  Proposed: Claude suggests an existing subject folder, or a new one, and the user can change it
  in the window before Save.
- The original is not kept in the result: no copy or picture of the raw notes. Claude must
  understand the notes and write them again in a new structure, not only type what is there.

## Proposed, not decided

1. The user selects a notebook or some pages and taps Summarize.
2. The PC gives the AI the pages, the AI notes and the PDF parts they are about. Claude has no
   tools here. It uses a logical order, removes repeats, and keeps the user's own conclusions. It
   marks a word that it cannot read and a fact that the notes do not contain, and does not guess.
3. The floating window has three actions: **Improve** (the user writes what to change, and
   Claude makes a new version), **Edit** (the user changes the text) and **Save**. Nothing is in
   the wiki before Save.
4. The server, not the AI, writes one Markdown file, only in the knowledge folder that the user set.
   Math is LaTeX. Obsidian shows Markdown, LaTeX and Mermaid. The file names the notebook and
   the pages it came from.
5. A second summary of the same notebook updates its file, and the user sees the changes first.
6. Mermaid is for boxes and arrows: processes, trees, sequences, mind maps. It cannot show a
   geometry figure or most graphs of functions correctly. Claude draws these again as a clean
   vector drawing (SVG), or describes them in words. The server checks that the code is valid.
7. After Save, the app asks if the user wants to delete the raw pages. It never deletes them
   automatically, because the user can find an error in the summary later.

The summary must follow the rules and the format of that
wiki, which are in the `AGENTS.md` of the vault. The vault is private: never copy its content here.

## Needed first

- The text of all pages, see [the options of Ask](../design/ask-options.md).
- Markdown, math and Mermaid in the app, to show the summary.

## To decide

- If the user wants to delete the raw pages on the iPad after Save, or only keep them out of the wiki.
