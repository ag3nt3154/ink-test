---
title: Use the notebook outside the home network
description: Tailscale between the iPad and the PC and the automatic start of the ink server
tags: [ipad, server, network, tailscale, autostart, firewall, app-transport-security]
updated: 2026-12-25
---

# Use the notebook outside the home network

The user wants this later (2026-12-23). The user said to assume that the PC is on, has internet
and does not sleep.

1. **Tailscale on the PC and the iPad: works since 2026-12-25.** The user signs in with the same account
   on both. Do not open the router port: the app sends pages without encryption, and Tailscale encrypts
   them.
   - The address in the app is the short name of the PC, or its `100.x.y.z` address, with `:8765`.
   - iOS permits plain HTTP to a short name. It blocks `100.x.y.z` ("App Transport Security"), because
     `allowsLocalNetworking` does not include it. `Package.swift` has an exception for `100.64.0.0/10`
     since bundle version 13. The full `.ts.net` name stays blocked.
   - Windows sets the Tailscale network as Private. The Python firewall rules can be only for Public
     networks, so the PC needs an inbound rule for TCP 8765 from `100.64.0.0/10`.
   - Tailscale starts with Windows.
2. **The ink server starts at the sign-in to Windows: built on 2026-12-25.** `server/autostart.ps1` creates
   the task "Ink server" for the user, without administrator rights. After a restart of the PC, the
   server starts only when the user signs in.
   - Commands, checks and reasons: [the ink server starts by itself](../notes/ink-server-autostart.md).
3. **Test on a phone hotspot:** Ask, Explain and the backup.

See [the notebook design](../design/ai-notebook.md).
