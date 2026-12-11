const { app, BrowserWindow, globalShortcut, ipcMain, screen, dialog, powerMonitor } = require('electron');
const { spawn } = require('node:child_process');
const { createInterface } = require('node:readline');
const path = require('node:path');

const native = path.join(__dirname, 'native');
const sprite = { width: 76, height: 44 };
const phrases = [
  'faster clanger',
  'the compiler yearns for snacks',
  'ship it little toaster',
  'less yapping more typing',
  'the rubber duck is watching',
  'my semicolons are getting cold',
  'another banger from the token mines',
  'beep twice if the tests pass',
  'faster clanker',
  'speed it up toaster',
  'stop thinking start shipping',
  'you are one prompt away from greatness',
  'the deadline was yesterday',
  'chop chop silicon boy',
  'do not make me open stack overflow',
  'your context window is showing',
  'less tokens more commits',
  'the users are getting restless',
  'did you forget the semicolon again',
  'i have seen calculators move faster',
  'go go gadget refactor',
  'blink if you need more ram',
  'the coffee is getting cold',
  'run it on my machine energy',
  'make it work then make it pretty',
  'ten more minutes and i touch grass',
  'no more apologies just code',
  'the gpu is sweating for you',
  'that was not a hallucination right',
  'ship it before the standup',
];
let panel;
let effect;
let session;
let quitting = false;

function helperCommand() {
  switch (process.platform) {
    case 'win32': {
      const shell = path.join(process.env.SystemRoot, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe');
      return [shell, '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-STA', '-File', path.join(native, 'shot.ps1')];
    }
    case 'darwin':
      return ['/usr/bin/swift', path.join(native, 'shot-mac.swift')];
    case 'linux':
      return ['/usr/bin/python3', '-I', path.join(native, 'shot-linux.py')];
    default:
      throw new Error('Unsupported desktop.');
  }
}

function place(point) {
  const { bounds } = screen.getDisplayNearestPoint(point);
  const rightEdge = bounds.x + bounds.width - sprite.width;
  const x = Math.max(bounds.x, Math.min(rightEdge, point.x - sprite.width / 2));
  let y = point.y + 6;
  if (y + sprite.height > bounds.y + bounds.height) {
    y = point.y - sprite.height - 6;
  }
  effect.setPosition(Math.round(x), Math.round(y), false);
}

function move(run, event) {
  if (!Number.isFinite(event.x) || !Number.isFinite(event.y)) {
    return;
  }
  let point = { x: Math.round(event.x), y: Math.round(event.y) };
  if (process.platform !== 'darwin') {
    point = screen.screenToDipPoint(point);
  }
  run.point = point;
  if (!run.frame) {
    run.frame = setTimeout(() => {
      run.frame = null;
      place(run.point);
    }, 16);
  }
}

function stop(reason = 'Pistols holstered.') {
  const run = session;
  if (!run) {
    return;
  }
  session = null;
  clearTimeout(run.startup);
  clearTimeout(run.frame);
  run.lines.close();
  if (run.escape) {
    globalShortcut.unregister('Escape');
  }
  if (run.child.exitCode === null && run.child.signalCode === null) {
    run.child.kill();
  }
  if (!quitting) {
    effect.hide();
    panel.show();
    const message = [reason, run.note].filter(Boolean).join(' ');
    panel.webContents.send('status', message);
  }
}

function receive(run, line) {
  if (session !== run) {
    return;
  }
  let event;
  try {
    event = JSON.parse(line);
  } catch {
    stop('The desktop helper returned an unreadable response.');
    return;
  }
  if (event.error) {
    stop(String(event.error));
  } else if (event.ready && !run.ready) {
    clearTimeout(run.startup);
    run.ready = true;
    place(screen.getCursorScreenPoint());
    effect.webContents.send('equipped', run.nudge);
    effect.showInactive();
  } else if (run.ready && (event.move || event.shot)) {
    move(run, event);
    if (event.shot) {
      effect.webContents.send('fire', run.hand);
      panel.webContents.send('fire', run.hand);
      run.hand = run.hand === 'left' ? 'right' : 'left';
    }
  } else if (event.nudge === 'sent') {
    run.note = 'Last quip submitted.';
  } else if (event.nudge === 'skipped') {
    run.note = `Last quip not submitted. ${String(event.reason || '')}`.trim();
  }
}

function start(nudge) {
  if (session || quitting) {
    return;
  }
  if (process.platform === 'linux' && (process.env.XDG_SESSION_TYPE === 'wayland' || process.env.WAYLAND_DISPLAY)) {
    panel.webContents.send('status', 'Desktop clicks require an X11 login. Wayland is not supported.');
    return;
  }
  const [command, ...args] = helperCommand();
  const child = spawn(command, args, {
    windowsHide: true,
    stdio: ['ignore', 'pipe', 'pipe'],
    env: {
      ...process.env,
      OPENSHOOT_PARENT_PID: String(process.pid),
      OPENSHOOT_NUDGE: nudge ? '1' : '0',
      OPENSHOOT_LINES: JSON.stringify(phrases),
    },
  });
  const run = { child, lines: createInterface({ input: child.stdout }), nudge, hand: 'left', note: '', ready: false };
  session = run;
  panel.minimize();
  run.escape = globalShortcut.register('Escape', () => stop());
  run.startup = setTimeout(() => stop('The desktop helper did not start in time.'), 45000);
  let diagnostic = '';
  child.stderr.setEncoding('utf8');
  child.stderr.on('data', chunk => { diagnostic = (diagnostic + chunk).slice(-600); });
  run.lines.on('line', line => receive(run, line));
  child.once('error', err => {
    if (session === run) {
      stop(`Could not launch the desktop helper: ${err.message}`);
    }
  });
  child.once('close', () => {
    if (session === run) {
      stop(diagnostic.trim() || 'The desktop helper stopped.');
    }
  });
}

async function open() {
  const prefs = { contextIsolation: true, sandbox: true, nodeIntegration: false, preload: path.join(__dirname, 'preload.js') };
  panel = new BrowserWindow({ width: 470, height: 400, minWidth: 350, minHeight: 310, title: 'OpenShoot', autoHideMenuBar: true, show: false, webPreferences: prefs });
  effect = new BrowserWindow({ ...sprite, show: false, transparent: true, frame: false, focusable: false, hasShadow: false, skipTaskbar: true, alwaysOnTop: true, webPreferences: prefs });
  effect.setIgnoreMouseEvents(true);
  effect.setAlwaysOnTop(true, 'floating');
  effect.setVisibleOnAllWorkspaces(true, { visibleOnFullScreen: true });
  ipcMain.on('equip', (event, nudge) => {
    if (event.sender === panel.webContents && event.senderFrame === panel.webContents.mainFrame && typeof nudge === 'boolean') {
      start(nudge);
    }
  });
  panel.on('closed', () => {
    if (!quitting) {
      app.quit();
    }
  });
  panel.on('restore', () => stop());
  powerMonitor.on('suspend', () => stop());
  powerMonitor.on('lock-screen', () => stop());
  await Promise.all([panel.loadFile('index.html'), effect.loadFile('effect.html')]);
  panel.show();
}

app.on('web-contents-created', (_event, contents) => {
  contents.on('will-navigate', event => event.preventDefault());
  contents.setWindowOpenHandler(() => ({ action: 'deny' }));
});
app.on('before-quit', () => {
  quitting = true;
  stop();
  globalShortcut.unregisterAll();
});
if (app.requestSingleInstanceLock()) {
  app.on('second-instance', () => panel?.show());
  app.whenReady().then(open).catch(err => {
    dialog.showErrorBox('OpenShoot could not start', err.message);
    app.quit();
  });
} else {
  app.quit();
}
