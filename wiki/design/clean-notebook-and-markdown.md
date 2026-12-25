---
title: Clean notebook in the wiki, and Markdown files as textbooks
description: How Summarize files a clean notebook as PDF and wiki entry on the PC, and how a Markdown file becomes a PDF textbook
tags: [Summarize, wiki, obsidian, google-drive, markdown-import, MarkdownBook, ink_server.py, security]
updated: 2026-12-25
---
# Clean notebook in the wiki, and Markdown files as textbooks

Requested on 2026-12-25. Status: built, waits for the iPad test. See also [the advisor](advisor.md),
[the decisions](../decisions/advisor-decisions.md) and [documents and tabs](documents-and-tabs.md).

## Summarize

1. The app sends a picture of each page with notes, and the exact text of the printed answers. After 30
   pages or 20 MB it sends the text that Haiku read. Opus makes a clean copy of the notes.
2. The app opens the new notebook at once and shows each section while Claude writes it.
3. When it is complete, the app sends its Markdown and its PDF to `POST /wiki` on the PC.
4. The server asks Claude (Sonnet, low effort, no tools) for a topic, a title, a description, tags and
   related entries. Then the server checks them and writes two files in the vault:
   - `data/sources/<topic>/<name>.pdf`
   - `wiki/knowledge/<topic>/<name>.md`, with the four frontmatter keys and a relative link to the PDF

The app shows the place of the entry for seven seconds. If the PC cannot save it, the notebook on the iPad
stays, the app says why, and "Save in the wiki" in the "..." menu tries again. A stopped or failed summary
is not sent.

The vault folder is a setting of the server: `--wiki <folder>`, given one time. It is in
`~/.ink-server/wiki.txt`, not in this repo. The vault can be in Google Drive for desktop. The server then
writes directly there and keeps no other copy.

### Rules for the clean copy

The user wants a clean copy of the content and not a study guide (2026-12-25). The first version added an
overview, reasons, examples and questions, and the user found that this was too much.

- The order and the words of the user stay. Claude corrects only spelling and slips, and adds nothing.
- A conversation becomes its result: the question and the correct answer. Wrong attempts, hints,
  corrections and praise go away. With no correct answer, the question gets "(open)".
- An explanation that the user asked for stays, but only the part that answers the question.
- A wrong statement outside a conversation stays and gets "(?)".
- The learner profile and the remembered facts are not sent, because they invite additions.

Pictures are necessary: the text of a page has all handwriting first and then all answers, so it does not
show which answer belongs to which question. In the text, each part now has the name of its writer.
The server has version 3 for this, and the app asks the user to start an old server again.

### Rules for the files

- Claude never writes a file. Its answer is only a suggestion, and each part is checked. With no usable
  answer, the entry goes into the topic `notebooks`.
- Names have only small letters, numbers and hyphens, so a name cannot leave the folder.
- An entry that is there is never replaced. A different notebook with the same title gets the name `-2`.
- The text of the notebook is between two hidden marks with the id of its document. A second Summarize
  replaces only this part and the PDF. It finds the entry also after the user renames or moves it. Text
  outside the marks, the title and the tags stay.
- Related links go only to entries that exist.
- A sketch becomes an SVG picture, with only simple shapes. Anything else stays as code.
- The PDF is written first, so an entry never has a link to nothing.
- The log has no titles and no text.

The server does not write the log, list and home files of a vault.

## Markdown files

The library button accepts PDF, Markdown and text files from Files, and Google Drive is a place in Files.
`MarkdownBook` makes a real PDF from the text. After that there is no difference from a textbook: text
selection, search, contents, small notebooks, the advisor and the backup all work with the PDF.

- The headings become the PDF contents list. The title in the properties becomes the document name.
- Obsidian forms are changed: properties and remarks go away, `[[a|b]]` becomes b, a callout becomes a
  quote with a title, and an embedded picture becomes "Picture: name".
- Lines of 60 letters or more continue in the next line, because many files have a fixed line width.
- Green stays the color of the advisor, so a file has blue headings.

Limits: pictures in a Markdown file are not shown, because the picker gives access to only one file. The
import is a copy, so later changes of the file do not arrive in the app.

## Tests

- `server/test_wiki.py`: format, links, a second summary, moved entries, bad suggestions, sketches, a
  missing drive, and the requests.
- `tests/typesetting.swift`: the changes of the Markdown text, the contents list and all text in the PDF.
- Mac build: Summarize to a sample vault, and the import of a sample Markdown file.
- By hand: Google Drive in the file picker, and an entry in the real vault.
