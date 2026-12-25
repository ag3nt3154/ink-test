---
title: The ink server starts by itself on Windows
description: What server/autostart.ps1 does, its commands, how to check the server, and the Windows faults behind its design
tags: [server, windows, autostart, task-scheduler, conhost, powershell, firewall, log, troubleshooting]
updated: 2026-12-25
---

# The ink server starts by itself on Windows

`server/autostart.ps1` creates the Windows task "Ink server". The task starts `server/ink_server.py`
hidden when the user signs in. It needs no administrator rights.

## Commands

Run each command from the repo folder, after `powershell -ExecutionPolicy Bypass -File`:

| Command | Use |
| --- | --- |
| `server\autostart.ps1` | Create the task and start the server. Run it again if the repo folder or Python moves |
| `server\autostart.ps1 -Restart` | Load the new code after a change of the server |
| `server\autostart.ps1 -Remove` | Stop the server and delete the task |
| `server\autostart.ps1 -Python <path>` | Create the task with a different `python.exe` |

## What the task does

- It has two triggers: the sign-in, and each 5 minutes. If the server runs, the second trigger does
  nothing. If the server stopped, the trigger starts it again.
- It has no time limit, and it also runs on battery. It does not keep the PC awake.
- After a restart of the PC, nothing runs until the user signs in.
- It uses the files of the branch that is checked out in the repo folder. A branch without `--log`
  or without the script stops the automatic start.

## Check the server

- The task: `Get-ScheduledTask -TaskName "Ink server"` must show `Running`.
- The port: `Get-NetTCPConnection -State Listen -LocalPort 8765` must show one process.
- The messages: `~/.ink-server/server.log`. At a start, a file larger than 1 MB becomes
  `server.old.log`. These files have the pairing code, so do not share or commit them.
- The process: a server of the task has `--log` in its command line. A server that was started by hand
  usually does not.

If a server runs in a window, it holds the port and the task cannot start its own. Press Ctrl+C in that
window. The script does not stop a server without `--log`.

## Why it is made this way

- **`conhost --headless`, not `pythonw.exe`.** The firewall rules are for `python.exe`, and Claude Code
  can open a window of its own under `pythonw.exe`.
- **`allow_reuse_address` is off on Windows.** With it, Windows permits two servers on one port, and the
  old code can continue to answer. Now the second server stops with exit code 1.
- **The log opens only after the port is free.** The running server writes to the same file.
- **The script stops Python and Claude itself.** The end of the task stops only `conhost` and can leave
  the other two running. Thus use `-Restart` and `-Remove`, not the End button of Task Scheduler.

## Tests

Tested on 2026-12-25: create, restart and delete with a temporary task, a real answer from the hidden
server, and the start on port 8765 after the old server was closed. Not tested: a restart of the PC.

See [the use outside the home network](../todo/use-outside-home.md) and
[the notebook design](../design/ai-notebook.md).
