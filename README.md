# OpenShoot

Use your desktop as the backdrop. OpenShoot arms one physical left click; it doesn't take a screenshot, replay the click, or select a terminal by title. The app under your pointer gets the click and decides where focus goes.

## Run on Windows

In the OpenShoot folder, with Node.js 22.12 or newer:

```powershell
npm ci
npm start
```

If Electron reports that its runtime is missing, run `npx --no-install install-electron` once, then `npm start` again. The Windows helper uses the built-in Windows PowerShell, Win32 and UI Automation. OpenShoot starts it with a per-process execution-policy bypass, so nothing on your machine changes. Run as your normal user. If a Group Policy blocks PowerShell scripts outright, the app cannot arm on that machine. The status line tells you whether keys were sent, or why they weren't.

1. Open Claude Code in Windows Terminal and leave it visible behind OpenShoot.
2. Choose **Effect only** for a dry run, or **Arm nudge** for the OpenWhip behavior. OpenShoot minimizes. Wait for the small **Click to fire** or **Click to nudge** indicator before clicking.
3. Click where you want the impact. In nudge mode, if the helper recognizes the clicked, focused editor or terminal, it sends **Ctrl+C**, **FASTER**, **Enter**. Other controls get only the ordinary click. The shot disarms automatically; restore OpenShoot from the taskbar to arm another.

The armed click expires after about 12 seconds. Restore OpenShoot to cancel before clicking; Escape also cancels when shown on the indicator. A click that interacts with another program is real: it can press a button, follow a link, or change focus even in effect-only mode.

**Nudge is not a Claude API call.** The helper cannot tell whether Claude, a shell, or another program is reading a terminal. Ctrl+C can interrupt work or copy a selection, and Enter can submit text or execute a command. Only arm it over an intended, idle prompt with nothing pending. Protected fields that an app identifies as such are skipped; password prompts inside terminals need not identify themselves. Focus checks reduce, but cannot eliminate, races with window changes. Do not use nudge over sensitive applications.

## Other desktops

- **macOS:** requires the Swift command-line tools. Nudge needs Accessibility permission; only accessible, recognized controls qualify.
- **Linux:** requires an X11 session, Python 3 and the X11/XInput libraries. Nudge also needs `xdotool`, PyGObject and the AT-SPI typelib, with accessibility enabled in the target application. Wayland is not supported. An XWayland terminal inside a Wayland session is not a workaround.
- **Custom editors, embedded terminals and elevated windows:** if the helper cannot verify the control, don't rely on a nudge. Try effect-only first. An impact is not a receipt that Claude got a message.
