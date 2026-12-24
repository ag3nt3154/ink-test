---
title: AI notebook design
description: iPad PencilKit notebook that sends a page picture to a PC server, where Claude Code answers with typed notes on a separate layer
tags: [PencilKit, PagesView, PrintFlow, ink_server.py, claude-code, structured-output, pairing-code, local-network]
updated: 2026-12-25
---
# AI notebook design

> Version 1.0 changes parts of this page. Read [the advisor](advisor.md) first.

Agreed on 2026-12-22. For personal use only, not for the App Store.

## Flow

1. The user writes on a page and taps **Ask** (full page, or a circled area).
2. The app sends a PNG picture to `server/ink_server.py` on the PC.
3. The server gives the picture to Claude Code and streams notes in parts (one JSON line for each event).
   `box` is `[x1, y1, x2, y2]` in picture pixels, around the ink that the note answers.
4. The app prints each note on the lines below the question, or opens a notebook window on a PDF
   page. See [the new AI notes](documents-and-tabs.md). Until version 0.9, notes were cards in the
   nearest empty space.

## Decisions

- **PC server, not a direct Claude API call.** The iPad holds no API key. The AI part
  can change later (Dagi, a local model) with no change to the app.
- **Typed notes on their own layer.** The AI never changes the user's ink.
- **AI notes use the LaTeX font** (CMU Serif, with Latin Modern Math for symbols). The font
  files and their licenses are in `InkTest.swiftpm/Resources`.
- **The app chooses the position.** Model coordinates are approximate, but the app knows
  the exact bounds of each stroke.
- **Claude Code runs with no tools, no MCP servers and no customizations.** Text on a page
  is untrusted, so it must not be able to cause an action on the PC.
- **The PC owns the list of models and efforts.** `/health` sends the list and the app
  shows it, so a different AI needs no change in the app. The server refuses names that are
  not in the list, because they go into a command line. The short name `opus` selects the
  newest Opus that the installed Claude Code knows, so update it with `claude update`.
- **Fixed page size of 1024 x 1448 points.** Coordinates stay valid on each screen size.
- **Pages stay on the iPad, with a copy in a backup folder on the PC.** The user selects
  the folder with `--backup`, and it must be outside this public repo. The server does not
  store the pictures for Ask. Pages that are sent with Ask go to Anthropic through Claude Code.

## Backup

- The app sends a changed page 10 seconds after the last change, and tries again if the PC
  is off. `BackupQueue` remembers the pages that are not sent yet.
- The PC removes a page from its list only when the app says that the user deleted it. A new
  install has one blank page, and this must not replace the old notebook.
- The files of a deleted page stay in `pages/<id>/`. The PC also keeps up to 30 older
  versions of each page: at most one in 10 minutes, and always one before a large erase.
- 2026-12-23: the GitHub Mac test deleted the app, installed it again and got the page back.
- Restore only adds pages that are not on the iPad. It never changes a page that is there.
- `pdf/<document name>/Page 001.pdf` and so on are readable copies. The server replaces them.
- For documents and PDF files, see [documents and tabs](documents-and-tabs.md).

## Limits

- Plain HTTP: the pairing code and pages are not encrypted on the local network.
  Use a trusted network, or a private network such as Tailscale. Do not open the port
  to the internet.
- The PC must be on. There is no queue for requests that fail.

## Required tests

- Server: pairing code, bad input, size limit, AI failure, Claude Code answer parsing.
- Server backup: page ids as file names, missing drive, failed writes, versions, page order.
- App logic: printed answers and moved writing, picture scale, backup queue.
- GitHub Mac: the app asks a demo server, shows the notes, and still has them after a restart.
- GitHub Mac: a new install gets the page, its notes and its ink back from the backup.
- By hand: Pencil feel, a real Claude Code answer, the iPad to PC connection.

## Results

- 2026-12-22: real Claude Code answers work through the server. Two sample pages (font
  text, 1588 x 2245) took about 7 seconds each. The boxes were on the correct lines, at
  most about 55 pixels off. A page that asked Claude to read a PC file was refused.
- The `claude` command has its own sign-in, separate from the desktop app. If Ask fails
  with "OAuth session expired", run `claude auth login`.
- 2026-12-22: the user asked from the real iPad over Wi-Fi and got a reply. The server
  received one circled area (924 x 540).
- The iPad gets the code with the Working Copy app (pull, then run in Swift Playground).
- 2026-12-23: the user tested versions up to 0.9 on the iPad, with pulls from Working Copy.
