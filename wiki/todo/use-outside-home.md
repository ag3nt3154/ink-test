---
title: Use the notebook outside the home network
description: Later work - Tailscale between the iPad and the PC, and an automatic start of the ink server
tags: [ipad, server, network, tailscale, autostart]
updated: 2026-12-23
---

# Use the notebook outside the home network

The user wants this later (2026-12-23). The user said to assume that the PC is on, has internet
and does not sleep.

Now, the app reaches the PC only on the home network. Outside, writing and PDFs work, but Ask,
Explain, Continue and the backup do not.

1. **Tailscale on the PC and the iPad.** The user installs it and signs in with the same account
   on both. In the app, the PC address becomes the `100.x.y.z` address of the PC with `:8765`.
   Use the number, not the name, because iOS can block plain HTTP to a full internet name.
   Do not open the router port: the app sends pages without encryption, and Tailscale encrypts them.
2. **Start the ink server automatically** when the user signs in to Windows. After a restart, it
   starts only when the user signs in again.
3. **Test on a phone hotspot:** Ask, Explain and the backup. The app is not tested with Tailscale.

See [the notebook design](../design/ai-notebook.md).
