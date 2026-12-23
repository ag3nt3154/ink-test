---
title: AI notebook design
description: iPad PencilKit notebook that sends a page picture to a PC server, where Claude Code answers with typed notes on a separate layer
tags: [PencilKit, InkCanvasView, NotePlacer, ink_server.py, claude-code, structured-output, pairing-code, local-network]
updated: 2026-12-23
---
# AI notebook design

Agreed on 2026-12-22. For personal use only, not for the App Store.

## Flow

1. The user writes on a page and taps **Ask** (full page, or a circled area).
2. The app sends a PNG picture to `server/ink_server.py` on the PC.
3. The server gives the picture to Claude Code and returns `{"notes": [{"text", "box"}]}`.
   `box` is `[x1, y1, x2, y2]` in picture pixels, around the ink that the note answers.
4. The app puts each note in the nearest empty space.

## Decisions

- **PC server, not a direct Claude API call.** The iPad holds no API key. The AI part
  can change later (Dagi, a local model) with no change to the app.
- **Typed notes on their own layer.** The AI never changes the user's ink.
- **The app chooses the position.** Model coordinates are approximate, but the app knows
  the exact bounds of each stroke.
- **Claude Code runs with no tools, no MCP servers and no customizations.** Text on a page
  is untrusted, so it must not be able to cause an action on the PC.
- **The PC owns the list of models and efforts.** `/health` sends the list and the app
  shows it, so a different AI needs no change in the app. The server refuses names that are
  not in the list, because they go into a command line. The short name `opus` selects the
  newest Opus that the installed Claude Code knows, so update it with `claude update`.
- **Fixed page size of 1024 x 1448 points.** Coordinates stay valid on each screen size.
- **Notes stay on the iPad.** The server does not store pictures. Pages that are sent do
  go to Anthropic through Claude Code.

## Limits

- Plain HTTP: the pairing code and pages are not encrypted on the local network.
  Use a trusted network, or a private network such as Tailscale. Do not open the port
  to the internet.
- The PC must be on. There is no queue for requests that fail.

## Required tests

- Server: pairing code, bad input, size limit, AI failure, Claude Code answer parsing.
- App logic: note placement, picture scale.
- GitHub Mac: the app asks a demo server, shows the notes, and still has them after a restart.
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
- Not checked yet: a pull while the project exists in Swift Playground, a full page from
  the iPad, moving and editing notes, more than one page, and PDF export.
