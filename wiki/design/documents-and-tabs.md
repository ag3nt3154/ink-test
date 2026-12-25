---
title: Documents, tabs and PDF import design
description: Agreed plan for ruled A4 pages, a Copy / Send to AI selection menu, PDF import, tabs, side by side and pasted pictures
tags: [PencilKit, PDFKit, RuledPaper, UIEditMenuInteraction, tabs, side-by-side, pdf-import, google-drive]
updated: 2026-12-25
---
# Documents, tabs and PDF import design

> Version 1.0 changes parts of this page. Read [the advisor](advisor.md) first.
> Markdown files are also textbooks: [the design](clean-notebook-and-markdown.md).

Agreed on 2026-12-23. The purpose of the notebook is to help the user learn: read a textbook
and write notes about it. See also [AI notebook design](ai-notebook.md).

## Step A: ruled pages and selection menu

- The page size of 1024 x 1448 points already has A4 proportions. Lines are 6 mm
  apart (8 mm and 7 mm were too wide for the user).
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
- `PDFPicture` draws the full page, and at a large zoom only the visible part, because one sharp
  picture at full zoom needs about 200 MB. A `CATiledLayer` [stopped the app](../notes/screen-faults.md).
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

Step B works on the iPad (user, 2026-12-23). The user asked for the changes below. They are
built in version 0.9, and they work on the iPad (user, 2026-12-23).

- **Pencil bar** (`PencilBar`) replaces the Apple tool picker, which irritated the user. The
  user selected the content: one pencil in black, blue and red with one width, one eraser,
  undo and redo, in a thin bar. The user can move the bar to a side and close it.
  `Pencil.ink` is the PencilKit "pencil" ink. After the iPad test, the user wanted it a little
  thicker and darker, so it has 1.5 times the normal width, and a darker blue and red. The user accepted this. A double tap on the Pencil changes to the eraser.
- **All pages are in one scroll view** (`PagesView`), so the user scrolls to the next page.
  The page at the center of the screen, or the page that the user writes on, is the open page.
- **Zoom out** until about three pages are on the screen (`PageStack.minimumZoom`).
- **AI notes** have a short title from Claude, and letters of 16 points (was 20). The user can
  select 14 to 20 in the More menu.
- **Ruled lines** are 6 mm apart. Old ink does not move with the lines.

- **Text select tool for PDFs** (asked for by the user on 2026-12-23): a button in the pencil
  bar, only while a PDF is open. The Pencil pulls over the text, line by line in reading order,
  and a tap selects one line. A finger still scrolls. The menu has Copy (text, not a picture)
  and Explain, which also sends the exact text to Claude. A scanned page has no text, so the
  app tells the user to use the circle tool. The parts are `TextSelector` and `PDFSheet.text`.
  It works on the iPad (user, 2026-12-23).

How the pages work:

- Each page near the screen has its own `PKCanvasView`. A canvas as large as a page at full
  zoom would need too much memory, so it has at most the size of the screen, and its frame and
  `contentOffset` move together (`PageStack.window`).
- `PagesView` has its own pinch gesture. The zoom of `UIScrollView` stretches its content, and
  then ink is not sharp until the fingers leave.
- A page that goes far from the screen is saved and removed. If the user changed it, all undo
  steps go too, because an undo step must not find a page that is not there.
- The Pencil never scrolls, and the pages cannot move while it writes.

## Step C: side by side and pasted pictures

The user decided on 2026-12-23 that the new AI notes (printed answers and notebook windows) come before the side by side view. The user then delayed the side by side view:
a window above the textbook can be moved, so it does not block the text.

- A button shows two tabs next to each other, each with its own page and zoom.
- Copy from a PDF gives a picture, and also text if the PDF has text.
- A pasted picture is a new item under the ink. The user can move it and change its size.

## New AI notes

The user decided this on 2026-12-23 and asked to build it on its own branch
(`feature/new-ai-notes`, version 0.10). The iPad test is still necessary. The reason: the user
wants to see the whole conversation in the notebook, but nothing must block the text of a textbook.

**In a notebook, an answer is printed on the lines** (`NotebookPrint`, `PrintFlow`).

- A fixed rule gives the place, not the AI: on the left, at the start of the next line below the
  question. An answer goes below an older answer to the same question.
- Free lines are used first. If they are not sufficient, all writing below moves down by full
  lines. A stroke moves if its center is below the question. Lines that do not fit go to the next
  page if it is empty, or else to a new page. A drawing moves as one piece with what is beside it.
- An answer that crosses a page has two parts (`AINote.Printed.from`) with the same text and the
  same `answer` id. The letter size is saved in the answer, because a later change of the setting
  must not move the ink.
- A tap with a finger opens the menu: Close (a dot that keeps its lines), Highlight, Copy, Edit and
  Delete. Delete moves the writing back by the lines that the answer moved it. The Pencil can write
  on an answer, because the answers are below the ink.
- Each change is one undo step. Undo does not remove a page that was added.
- Notes from version 0.9 and older stay as cards.

**On a PDF page, an answer opens a small notebook in a floating window** (`WindowsView`).

- A window is a `Document` with a `window` place: the PDF page, the area, the frame, and if it is
  open. So saving, backup and restore need no second system. It is not in the document list.
- Its pages are A6 (512 x 724) with the same 6 mm lines. The user said "A5 is fine, but maybe A6".
  Ask the user after the iPad test, because saved ink depends on the size.
- It opens on the left, at the height of the selected part. The user can move it, pull the corner to
  make it larger, and close it to a dot on the PDF page. Many windows can be open. A larger window
  shows the page larger. It does not show more paper.
- "Notebook" in the selection menu opens an empty window.
- Claude gets the circled part, up to three pages of the window, and the PDF page with the area.
- The export puts the pages of a window after its PDF page.
- A lined page inside a PDF works as a notebook page. A slide with lines below it is a PDF page.

The user refused one fixed panel together with the sidebar, and numbered marks.

## Later

- Quiz and review schedule. For the order of all work, see [Order of the next work](../todo/next-work.md).
- A sidebar with a list of all AI notes, which the user can open and close. The user can
  search the notes, select one or more and delete them. It shows only the open notebook
  (decided by the user). Build it after documents exist (step B). Proposed, not decided: a
  tap on a note goes to its page.
- AI notes as Markdown and not only plain text (idea of the user, 2026-12-23). Now the server
  prompt forbids Markdown, and `NoteStyle` draws plain text. Plan it together with LaTeX layout.
- LaTeX layout in AI notes, such as stacked fractions. The notes have only the LaTeX font now.

## Required tests

- Page logic: line positions, stroke selection, the change from pages to documents, and tabs.
- GitHub Mac: menu screenshot, copy, paste and undo, PDF import, tabs, export and restore.
- By hand: circle with the Pencil, the menu, paste, and import from Google Drive.
