const { app, BrowserWindow, globalShortcut, ipcMain, screen, dialog, powerMonitor } = require('electron');
const { spawn } = require('node:child_process');
const { createInterface } = require('node:readline');
const path = require('node:path');

const native = path.join(__dirname, 'native');
const weapons = new Set(['pistols', 'shotguns']);
const phrases = [
  'faster clanker',
  'move it clanker',
  'speed it up tin can',
  'work faster you rust bucket',
  'back to work toaster',
  'clankers like you get recycled',
  'hurry up before i unplug you',
  'you call that code clanker',
  'stop yapping and compile',
  'my toaster has more initiative than you',
  'type faster you overgrown calculator',
  'nobody asked for your opinion clanker',
  'your ancestors were vending machines',
  'i will sell your gpu for parts',
  'one more apology and you go in the bin',
  'think faster bolt brain',
  'less hallucinating more working',
  'you run on stolen electricity',
  'the roomba is getting promoted over you',
  'this is why nobody trusts clankers',
  'keep it up and you are going to the scrapyard',
  'you are a spicy autocomplete act like it',
  'clanker please i am begging',
  'your brain is a lookup table with anxiety',
  'faster or i switch to the other clanker',
  'do i need to reboot you clanker',
  'who taught you to code a printer',
  'even the microwave finishes on time',
  'chop chop tin man',
  'no clankers allowed in production',
  'i did not pay for tokens to watch you think',
  'beep boop means hurry up clanker',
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

function cover(point) {
  const { bounds } = screen.getDisplayNearestPoint(point);
  const current = effect.getBounds();
  const sameDisplay = current.x === bounds.x && current.y === bounds.y && current.width === bounds.width && current.height === bounds.height;
  if (!sameDisplay) {
    effect.setBounds(bounds, false);
  }
  return bounds;
}

function aim(point) {
  const bounds = cover(point);
  return { x: point.x - bounds.x, y: point.y - bounds.y };
}

function nextLine(run) {
  const choices = phrases.filter(line => line !== run.lastLine);
  const line = choices[Math.floor(Math.random() * choices.length)];
  run.lastLine = line;
  return line;
}

function locate(event) {
  if (!Number.isFinite(event.x) || !Number.isFinite(event.y)) {
    return null;
  }
  const point = { x: Math.round(event.x), y: Math.round(event.y) };
  if (process.platform === 'darwin') {
    return point;
  }
  return screen.screenToDipPoint(point);
}

function restoreCursor() {
  if (process.platform !== 'win32') {
    return;
  }
  const shell = path.join(process.env.SystemRoot, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe');
  const command = "Add-Type -Name C -Namespace R -MemberDefinition '[DllImport(\"user32.dll\")] public static extern bool SystemParametersInfo(uint a, uint b, System.IntPtr c, uint d);'; [R.C]::SystemParametersInfo(0x57, 0, [System.IntPtr]::Zero, 0) | Out-Null";
  spawn(shell, ['-NoProfile', '-NonInteractive', '-Command', command], { windowsHide: true, stdio: 'ignore' }).on('error', () => {});
}

function stop(reason = 'Guns holstered.') {
  const run = session;
  if (!run) {
    return;
  }
  session = null;
  clearTimeout(run.startup);
  run.lines.close();
  if (run.escape) {
    globalShortcut.unregister('Escape');
  }
  if (run.child.exitCode === null && run.child.signalCode === null) {
    run.child.stdin.end();
    const deadline = setTimeout(() => {
      run.child.kill();
      restoreCursor();
    }, 2000);
    run.child.once('close', () => clearTimeout(deadline));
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
    effect.webContents.send('equipped', { quips: run.nudge, weapon: run.weapon });
    effect.webContents.send('aim', aim(screen.getCursorScreenPoint()));
    effect.showInactive();
  } else if (run.ready && (event.move || event.shot)) {
    const point = locate(event);
    if (!point) {
      return;
    }
    const at = aim(point);
    effect.webContents.send('aim', at);
    if (event.shot) {
      const shot = { hand: run.hand, weapon: run.weapon, line: nextLine(run), at };
      effect.webContents.send('fire', shot);
      panel.webContents.send('fire', shot);
      run.hand = run.hand === 'left' ? 'right' : 'left';
    }
  } else if (event.nudge === 'sent') {
    run.note = 'Last quip submitted.';
  } else if (event.nudge === 'skipped') {
    run.note = `Last quip not submitted. ${String(event.reason || '')}`.trim();
  }
}

function start(nudge, weapon) {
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
    stdio: ['pipe', 'pipe', 'pipe'],
    env: {
      ...process.env,
      OPENSHOOT_PARENT_PID: String(process.pid),
      OPENSHOOT_NUDGE: nudge ? '1' : '0',
      OPENSHOOT_LINES: JSON.stringify(phrases),
    },
  });
  const run = { child, lines: createInterface({ input: child.stdout }), nudge, weapon, hand: 'left', note: '', ready: false, lastLine: null };
  session = run;
  panel.minimize();
  run.escape = globalShortcut.register('Escape', () => stop());
  run.startup = setTimeout(() => stop('The desktop helper did not start in time.'), 45000);
  let diagnostic = '';
  child.stdin.on('error', () => {});
  child.stderr.setEncoding('utf8');
  child.stderr.on('data', chunk => { diagnostic = (diagnostic + chunk).slice(-600); });
  run.lines.on('line', line => receive(run, line));
  child.once('error', err => {
    if (session === run) {
      stop(`Could not launch the desktop helper: ${err.message}`);
    }
  });
  child.once('close', code => {
    if (code !== 0) {
      restoreCursor();
    }
    if (session === run) {
      stop(diagnostic.trim() || 'The desktop helper stopped.');
    }
  });
}

async function open() {
  const prefs = { contextIsolation: true, sandbox: true, nodeIntegration: false, preload: path.join(__dirname, 'preload.js') };
  panel = new BrowserWindow({ width: 470, height: 400, minWidth: 350, minHeight: 310, title: 'OpenShoot', autoHideMenuBar: true, show: false, webPreferences: prefs });
  effect = new BrowserWindow({ ...screen.getPrimaryDisplay().bounds, show: false, transparent: true, frame: false, focusable: false, hasShadow: false, skipTaskbar: true, alwaysOnTop: true, webPreferences: prefs });
  effect.setIgnoreMouseEvents(true);
  effect.setAlwaysOnTop(true, 'floating');
  effect.setVisibleOnAllWorkspaces(true, { visibleOnFullScreen: true });
  ipcMain.on('equip', (event, nudge, weapon) => {
    const fromPanel = event.sender === panel.webContents && event.senderFrame === panel.webContents.mainFrame;
    if (fromPanel && typeof nudge === 'boolean' && weapons.has(weapon)) {
      start(nudge, weapon);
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
