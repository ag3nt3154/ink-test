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

Step B works on the iPad (user, 2026-12-23). The user asked for the changes below. They are
built in version 0.9, and they work on the iPad (user, 2026-12-23).

- **Pencil bar** (`PencilBar`) replaces the Apple tool picker, which irritated the user. The
  user selected the content: one pencil in black, blue and red with one width, one eraser,
  undo and redo, in a thin bar. The user can move the bar to a side and close it.
  `Pencil.ink` is the PencilKit "pencil" ink. After the iPad test, the user wanted it a little
  thicker and darker, so it has 1.5 times the normal width, and a darker blue and red. A double tap on the Pencil changes to the eraser.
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

The user decided on 2026-12-23 that the new AI notes (printed answers and notebook windows,
see "Later") come before the side by side view. The user then delayed the side by side view:
a window above the textbook can be moved, so it does not block the text.

- A button shows two tabs next to each other, each with its own page and zoom.
- Copy from a PDF gives a picture, and also text if the PDF has text.
- A pasted picture is a new item under the ink. The user can move it and change its size.

## Later

- Follow-up on a note, quiz, review schedule.
- A sidebar with a list of all AI notes, which the user can open and close. The user can
  search the notes, select one or more and delete them. It shows only the open notebook
  (decided by the user). Build it after documents exist (step B). Proposed, not decided: a
  tap on a note goes to its page.
- AI notes as Markdown and not only plain text (idea of the user, 2026-12-23). Now the server
  prompt forbids Markdown, and `NoteStyle` draws plain text. Plan it together with LaTeX layout.
- **AI notes look different in a notebook and in a PDF** (direction of the user on
  2026-12-23, after three drawings). Not built.
  - **PDF page: a small notebook in a floating window** (idea of the user). It has the functions
    of a normal notebook: lines, Pencil, eraser, Ask, and answers printed on the lines. It
    closes to a dot on the PDF page. A PDF can have many of them, and more than one can be open.
    This replaces the earlier idea of a card with a text field.
  - **The pages in a window are small:** the user said that A5 is fine, but maybe A6. Proposed:
    A6 (512 x 724 points, half of the A4 width) with the same 6 mm lines, and the user can make
    the window larger. Try it on the iPad before the size is final, because saved ink depends on it.
  - **Notebook page: printed on the lines**, as part of the notes. The user writes the next
    question below it on the page. Everything below moves down by full lines. The user can
    select an answer to close, highlight or delete it.
  - **A fixed rule gives the position, not the AI:** an answer starts on the left, at the start
    of the next line (user, 2026-12-23). The next line is the first one below the question.
    Proposed for a PDF, where there are no lines: the window opens at the left side of the page,
    at the height of the selected part, and the user can move it.
  - Proposed, not decided: a closed answer keeps its space, and a deleted one gives it back.
    Lines that do not fit go to the next page, or to a new page if that one has writing. One
    undo step puts all ink back. A stroke moves only if most of it is below the answer, so a
    drawing beside the text can move too. A lined page inside a PDF works as a notebook page;
    a slide with lines below it is a PDF page.
  - Proposed, not decided, for the windows: Explain or Ask on a PDF opens a new window with the
    answer. Claude also gets the PDF page and the circled area. Each window is a small document
    that belongs to a place on a PDF page. `PagesView` shows it, and the backup and the export must include it.
  - The user refused one fixed panel together with the sidebar, and numbered marks.
- LaTeX layout in AI notes, such as stacked fractions. The notes have only the LaTeX font now.

## Required tests

- Page logic: line positions, stroke selection, the change from pages to documents, and tabs.
- GitHub Mac: menu screenshot, copy, paste and undo, PDF import, tabs, export and restore.
- By hand: circle with the Pencil, the menu, paste, and import from Google Drive.
