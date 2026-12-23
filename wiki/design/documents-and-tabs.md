---
title: Documents, tabs and PDF import design
description: Agreed plan for ruled A4 pages, a Copy / Send to AI selection menu, PDF import, tabs, side by side and pasted pictures
tags: [PencilKit, PDFKit, RuledPaper, UIEditMenuInteraction, tabs, side-by-side, pdf-import, google-drive]
updated: 2026-12-23
---
# Documents, tabs and PDF import design

Agreed on 2026-12-23. The purpose of the notebook is to help the user learn: read a textbook
and write notes about it. See also [AI notebook design](ai-notebook.md).

## Step A: ruled pages and selection menu

- The page size of 1024 x 1448 points already has A4 proportions. Lines are 7 mm
  apart (8 mm was too wide for the user).
- Lines are on the screen and in PDFs, but not in the picture for Claude.
- After the user circles an area, a menu shows **Copy**, **Cut**, **Ask**, **Explain**
  and **Delete**. Cut and Delete also remove AI notes, and the user can undo them.
- Copy puts ink (`com.apple.drawing`) and a PNG on the pasteboard. A selection with only AI
  notes gives text. A stroke is selected if at least half of it is in the area.

## Step B: documents, tabs and PDF import

- A document is a notebook or a PDF. Present pages become the first notebook, with no loss.
- PDF import uses the iPad file picker. Google Drive is there if its app is installed, so
  our app needs no Google sign-in. The app keeps its own copy of the PDF.
- The user can write on PDF pages. Ask sends the PDF page and the ink.
- Each open document is a tab, and each tab remembers its page.
- The backup must include the documents and the PDF files, and Restore must return them.

Details of the build (2026-12-23):

- `library.json` holds the documents, the open tabs and the last page of each document. The
  app reads `notebook.json` of version 0.7 one time and leaves it as a copy.
- **A PDF page is fitted at the top of our fixed page.** Ink positions, selection and note
  placement stay the same. A wide slide leaves space with lines below it.
- `PDFTiles` (a `CATiledLayer`) draws only the visible part of a PDF page, because one sharp
  picture at full zoom needs about 200 MB.
- **Only PDF pages with ink or notes have files and a backup.** A textbook can have 800 pages.
  The PC gets the PDF file one time.
- AI notes avoid the printed text (`PDFSheet.textLines`), then cover text if there is no other
  space. They cover ink only on a full page.
- Ask and Explain work on printed text with no ink. Continue needs ink.
- "New page" in a PDF adds a page with lines after the open page. PDF pages cannot be deleted.
- The tab strip shows only with two or more tabs, to save space. A tap on the page number
  goes to a page.
- Backup folder: `documents/<id>/document.json` and `source.pdf`, and readable copies in
  `pdf/<name>/Page 001.pdf`. Pages that are in no document come back as "Restored pages".

## Improvements after the iPad test of step B

Step B works on the iPad (user, 2026-12-23). The user asked for these changes, for later:

- **Zoom out more**, for notebooks and PDFs. Now `minimumZoomScale` is the page width, so the
  user cannot see a full page.
- **Scroll to the next page**, and not only the arrows at the top. Now the canvas shows one
  page. Do it together with the zoom, because both change how `CanvasView` shows pages.
- **Smaller font in AI notes**, maybe as a setting. Now it is 20 points.
- **Ruled lines closer together.** 7 mm is still too wide. Old ink does not move with the lines.
- **A short title on each AI note.** The server must ask Claude for it. The sidebar and a
  collapsed notes window can show it.
- **Replace the Apple tool picker soon.** The user finds it very irritating. See "Later".

## Step C: side by side and pasted pictures

- A button shows two tabs next to each other, each with its own page and zoom.
- Copy from a PDF gives a picture, and also text if the PDF has text.
- A pasted picture is a new item under the ink. The user can move it and change its size.

## Later

- Follow-up on a note, quiz, review schedule.
- A small pen toolbar with only the tools and colors that the user needs. The Apple tool
  picker has too many options and takes too much space. Discuss the tools with the user first.
- A sidebar with a list of all AI notes, which the user can open and close. The user can
  search the notes, select one or more and delete them. It shows only the open notebook
  (decided by the user). Build it after documents exist (step B). Proposed, not decided: a
  tap on a note goes to its page.
- AI notes as Markdown and not only plain text (idea of the user, 2026-12-23). Now the server
  prompt forbids Markdown, and `NoteStyle` draws plain text. Plan it together with LaTeX layout.
- AI notes in a floating window above the page. The user can move it and collapse it (decided
  by the user, 2026-12-23). The user refused one fixed panel together with the sidebar, and
  numbered marks on the page. Still open: one window for all notes of the page, or one for
  each note.
- LaTeX layout in AI notes, such as stacked fractions. The notes have only the LaTeX font now.

## Required tests

- Page logic: line positions, stroke selection, the change from pages to documents, and tabs.
- GitHub Mac: menu screenshot, copy, paste and undo, PDF import, tabs, export and restore.
- By hand: circle with the Pencil, the menu, paste, and import from Google Drive.
