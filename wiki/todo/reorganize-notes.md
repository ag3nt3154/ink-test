---
title: Summarize a notebook and export it to the wiki
description: Later work - the AI makes a clean typed notebook from a raw one, and the user exports it as PDF and wiki notes
tags: [ipad, notebook, ai-notes, summary, wiki, markdown, mermaid, pdf, wiki-add, learning]
updated: 2026-12-23
---

# Summarize a notebook and export it to the wiki

After some work, a notebook is a mix of the user's handwriting and AI notes. The AI makes a clean
version as text. The user exports it to the vault in Google Drive (`black_grimoire`), which is the
permanent store of knowledge. The user wants this later.

## Decided by the user (2026-12-23)

- **Summarize works on the whole notebook,** and the result opens as a new notebook. This replaces
  the earlier idea of selected pages and a floating window.
- All raw handwriting goes through Claude Code. It must understand the notes and write them again in
  a new, professional structure, not only type what is there.
- Text becomes Markdown. Diagrams become Mermaid. There is no copy or picture of the raw notes.
- **A second Summarize keeps the common start.** It continues or changes the summary only from the
  place where the content of the raw notebook changed.
- The user inspects the new notebook, and exports it if it is acceptable. Nothing goes to the vault before that.
- **Export does two things:** it puts the notebook as a PDF in `black_grimoire`, and it uses the
  `wiki-add` skill to add notes about the content to the `black_grimoire` wiki, by subject.
- The raw notebook stays on the iPad, with no change. The app does not ask to delete it.

## Proposed, not decided

**Keep the common start.**

1. The summary is a list of sections. Each section knows the raw pages it came from, and the
   content (a hash of ink and notes) that each page had at that time.
2. At a second Summarize, the app finds the first section with a changed, moved or deleted page. All
   sections before it stay exactly the same, and the app does not send them to be written again.
3. Claude gets the kept sections to read, the old text of the other sections, and the raw pages from
   there on. It writes only the part after the kept start. New pages at the end only add sections.
4. The app, not the AI, keeps the start. An AI that must copy text can change it.
5. If a late raw page belongs to an early subject, it is still added after the kept start. A
   separate "Start again" makes a completely new summary.
6. What the user changed in the summary must not get lost: before the app replaces a section that
   the user edited, or that has ink on it, it asks.

**The summary notebook.** Markdown, LaTeX and Mermaid are drawn on the pages. The user can write on
it, use Ask, edit a section, and tell Claude what to improve. Claude marks a word that it cannot
read and a fact that the notes do not contain, and does not guess. Mermaid cannot show a geometry
figure or most graphs of functions. Claude draws these again as a clean SVG, and the app checks the code.

**Export.**

1. The app makes the PDF, and the server writes it in one folder of the vault. A second export of
   the same notebook replaces its PDF.
2. The server then starts a separate Claude Code run for `wiki-add`, with the exported text.
   `wiki-add` finds an existing entry on the subject and updates it, or makes a new one. Each entry
   links to the PDF.
3. The app shows which entries are new or changed.

**Safety: this run is an exception to the rule "no tools".** Ask, Explain, Continue and Summarize
read untrusted pages and keep the rule. The export run needs a skill and must write files, so:

- It starts only when the user taps Export, and gets only the text that the user inspected.
- It can read and write only in the wiki folder of the vault. It has no shell and no web access.
- `--safe-mode` turns skills off, so this run needs its own settings. Test the limits first.
- The server keeps a copy of each entry before a change, so that the user can go back.
- Update the rule in `AGENTS.md` when this is built.

The entries must follow the rules in the `AGENTS.md` of the vault. The vault is private: never copy its content here.

## Needed first

- The text of all pages, see [the options of Ask](../design/ask-options.md).
- Markdown, math and Mermaid in the app.

## To decide

- The folder for the PDF files in the vault.
