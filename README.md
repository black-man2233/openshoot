# OpenShoot

Like OpenWhip, but with guns: your **pointer turns into two guns**, twin pistols or twin shotguns, aimed at a crosshair on the exact spot you're pointing. Every left-click fires the next gun: muzzle flash, recoil, bullets, bullet holes where you clicked, and a robot insult (“faster clanker”, “i will sell your gpu for parts”). The click itself still goes to the app underneath. No targets, no score.

On Windows the normal arrow is hidden while the guns are out and comes back when you holster them. If OpenShoot is ever force-killed and the arrow stays hidden, open **Settings → Bluetooth & devices → Mouse → Additional mouse settings → Pointers → Use Default**, or sign out and back in. On macOS and Linux the system arrow stays visible on top of the guns.

## Run

With Node.js 22.12 or newer, run `npm ci` and then `npm start` in this folder. If Electron says its runtime is missing, run `npx --no-install install-electron` once.

- **Guns only:** bullets, flashes, on-screen insults and optional gun sounds. Nothing is typed.
- **Guns + insults:** same effects, plus a random robot insult typed with **Enter** when the clicked control is recognized as a focused text input or terminal pane. The typed insult can differ from the one shown on screen. No Ctrl+C and no clipboard paste.
- **Stop:** press Escape when available or restore OpenShoot from the taskbar or Dock. Clicks after that are ordinary clicks again.

Use quips at an **empty prompt**. OpenShoot doesn't know whether a terminal is running Claude Code, another coding agent, a shell, or a password prompt. Enter can submit an existing draft, send a chat message, or execute a command. Use Guns only around sensitive apps. Focus checks aren't atomic; a fast focus change can leave a partially typed line. If an app doesn't expose a recognizable control, expect the gun effect without a typed insult.

## Desktop requirements

- **Windows:** Windows PowerShell, Win32 and UI Automation. Run as your normal user. The helper uses a per-process execution policy; organizational policy may prevent it from launching.
- **macOS:** Swift command-line tools and Input Monitoring permission for desktop clicks. Typing quips also requires Accessibility permission. If a rapid second click changes focus, the helper can skip the quip while still firing the gun.
- **Linux:** an X11 session with the RECORD extension, Python 3, libxcb and libxcb-record. Typing quips also needs `xdotool`, PyGObject, the AT-SPI typelib, and accessibility support in the app you click. Native Wayland sessions aren't supported.
