---
title: Run handwritten code and control Claude on the PC from the app
description: Later work - run a handwritten Python program on the PC and show its output in the notebook
tags: [ipad, server, claude-code, python, sandbox, security]
updated: 2026-12-23
---

# Run handwritten code and control Claude on the PC

The user wants this later (2026-12-23): control Claude on the PC with the app. Example: write a
simple Python program by hand, tell Claude to run it, and get the output in the notebook.

## Conflict with a current rule

Claude Code runs with no tools in the server, because page text is untrusted. An imported PDF can
contain text that gives orders to an AI. Ask, Explain and Continue must keep this rule.

## Proposed, not decided

**Step 1: Run.** A separate action for a selected area:

1. Claude, still with no tools, changes the handwriting to code.
2. The app shows the typed code. The user corrects it if necessary and taps Run. Handwriting can
   be read incorrectly, and spaces at the start of a line have a meaning in Python.
3. The server runs exactly that code, not Claude. It runs isolated from the user's files and the
   network, with a time limit and an output limit.
4. The output, or the error, is printed below the code. The user can then ask Claude about it.

**Step 2: any task for Claude on the PC.** The user wants to do anything that they can do in
front of the PC, for example set up Git or a new repo (2026-12-23). So a limit to one folder is
not sufficient. Proposed:

1. A separate Task action starts a normal Claude Code session with tools on the PC. It is not the
   session that answers Ask or Explain.
2. The app shows the handwritten task as text, and the user confirms it before it starts.
3. Claude works alone on safe steps. Before a risky step (delete, publish, install, send, a change
   outside the project folder), the app shows the exact action, and the user approves it.
4. The app shows the progress, a Stop button and the result. The user can write a follow-up.
5. Only the user's own confirmed text is an instruction. PDF text is never a task. The server
   keeps a log of all actions.

Alternative to compare first: the Claude app on the iPad can already control a Claude Code session
on the PC with Remote Control. Then the notebook only has to send the task to such a session.

## To decide

- How to isolate the code on Windows (for example a container or Windows Sandbox).
- Which steps need approval, and if the notebook or the Claude app shows them.
- The connection has no encryption now, and the pairing code would give the power to run code.
  Do [the private connection](use-outside-home.md) first.

See [the options of Ask](../design/ask-options.md).
