# OpenShoot

Two little arcade pistols follow your mouse over your **real desktop**. Left-clicks alternate between the two pistols. The overlay doesn't capture or replay the click, and neither the pointer hotspot nor the app underneath changes. No targets, score, or rearming.

## Run

With Node.js 22.12 or newer, run `npm ci` and then `npm start` in this folder. If Electron says its runtime is missing, run `npx --no-install install-electron` once.

- **Pistols only:** recoil, a flash, and optional arcade audio. No typing.
- **Pistols + quips:** same effects, plus a random line and **Enter** when the clicked control is recognized as a focused text input or terminal pane. Examples: “faster clanger”, “the rubber duck is watching”, “my semicolons are getting cold”. The amber dot between the pistols indicates quips are on. No Ctrl+C and no clipboard paste.
- **Stop:** press Escape when available or restore OpenShoot from the taskbar or Dock. Clicks after that are ordinary clicks again.

Use quips at an **empty prompt**. OpenShoot doesn't know whether a terminal is running Claude Code, another coding agent, a shell, or a password prompt. Enter can submit an existing draft, send a chat message, or execute a command. Use Pistols only around sensitive apps. Focus checks aren't atomic; a fast focus change can leave a partially typed line. If an app doesn't expose a recognizable control, expect the pistol effect without a quip.

## Desktop requirements

- **Windows:** Windows PowerShell, Win32 and UI Automation. Run as your normal user. The helper uses a per-process execution policy; organizational policy may prevent it from launching.
- **macOS:** Swift command-line tools and Input Monitoring permission for desktop clicks. Typing quips also requires Accessibility permission. If a rapid second click changes focus, the helper can skip the quip while still firing the pistol.
- **Linux:** an X11 session with the RECORD extension, Python 3, libxcb and libxcb-record. Typing quips also needs `xdotool`, PyGObject, the AT-SPI typelib, and accessibility support in the app you click. Native Wayland sessions aren't supported.
