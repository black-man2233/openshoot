const { app, BrowserWindow, globalShortcut, ipcMain, screen, dialog } = require('electron');
const { spawn } = require('node:child_process');
const { createInterface } = require('node:readline');
const path = require('node:path');

const native = path.join(__dirname, 'native');
let panel;
let effect;
let session;
let hideTimer;
let stopping = false;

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
      throw new Error('This desktop is not supported.');
  }
}

function showIndicator(text) {
  const display = screen.getDisplayNearestPoint(screen.getCursorScreenPoint());
  const { x, y, width, height } = display.workArea;
  effect.setBounds({ x: x + Math.round((width - 264) / 2), y: y + height - 64, width: 264, height: 48 });
  effect.webContents.send('indicator', text);
  effect.showInactive();
}

function showImpact(point) {
  let position = point;
  if (process.platform !== 'darwin') {
    position = screen.screenToDipPoint(point);
  }
  effect.setBounds({ x: position.x - 32, y: position.y - 32, width: 64, height: 64 });
  effect.webContents.send('indicator', '');
  effect.showInactive();
  hideTimer = setTimeout(() => effect.hide(), 320);
}

function finish(run, error = '') {
  if (session !== run) {
    return;
  }
  session = null;
  clearTimeout(run.deadline);
  run.lines.close();
  if (run.escape) {
    globalShortcut.unregister('Escape');
  }
  if (run.child.exitCode === null && run.child.signalCode === null) {
    run.child.kill();
  }
  if (stopping) {
    return;
  }
  effect.hide();
  if (run.point) {
    showImpact(run.point);
  }
  const outcome = run.point ? 'Shot finished.' : 'No shot fired.';
  panel.webContents.send('status', error || run.note || outcome);
  if (error) {
    panel.show();
  }
}

function start(nudge) {
  if (session || stopping) {
    return;
  }
  if (process.platform === 'linux' && (process.env.XDG_SESSION_TYPE === 'wayland' || process.env.WAYLAND_DISPLAY)) {
    panel.webContents.send('status', 'Desktop clicks require an X11 login. Wayland is not supported.');
    return;
  }
  const [command, ...args] = helperCommand();
  clearTimeout(hideTimer);
  panel.minimize();
  showIndicator('Getting ready…');
  const child = spawn(command, args, {
    windowsHide: true,
    stdio: ['ignore', 'pipe', 'pipe'],
    env: { ...process.env, OPENSHOOT_NUDGE: nudge ? '1' : '0' },
  });
  const run = { child, lines: createInterface({ input: child.stdout }), point: null };
  session = run;
  run.escape = globalShortcut.register('Escape', () => finish(run));
  run.deadline = setTimeout(() => finish(run, 'The desktop helper did not start or finish in time.'), 45000);
  let diagnostic = '';
  child.stderr.setEncoding('utf8');
  child.stderr.on('data', chunk => { diagnostic = (diagnostic + chunk).slice(-600); });
  run.lines.on('line', line => {
    if (session !== run) {
      return;
    }
    let event;
    try {
      event = JSON.parse(line);
    } catch {
      finish(run, 'Unexpected response from the desktop helper.');
      return;
    }
    if (event.error) {
      finish(run, String(event.error));
    } else if (event.ready) {
      const action = nudge ? 'Click to nudge' : 'Click to fire';
      const cancel = run.escape ? 'Esc cancels' : '12 seconds';
      showIndicator(`${action} · ${cancel}`);
    } else if (event.shot && Number.isFinite(event.x) && Number.isFinite(event.y)) {
      run.point = { x: Math.round(event.x), y: Math.round(event.y) };
      panel.webContents.send('shot');
      effect.hide();
    } else if (event.nudge === 'sent') {
      run.note = 'Nudge sent: Ctrl+C, FASTER, Enter.';
    } else if (event.nudge === 'skipped') {
      run.note = `No keys sent. ${String(event.reason || '')}`.trim();
    }
  });
  child.once('error', err => finish(run, `Could not launch the desktop helper: ${err.message}`));
  child.once('close', code => {
    let error = '';
    if (code !== 0) {
      error = diagnostic.trim() || `Desktop helper exited with status ${code}.`;
    }
    finish(run, error);
  });
}

async function open() {
  const prefs = { contextIsolation: true, sandbox: true, nodeIntegration: false, preload: path.join(__dirname, 'preload.js') };
  panel = new BrowserWindow({ width: 470, height: 350, minWidth: 350, minHeight: 300, title: 'OpenShoot', autoHideMenuBar: true, show: false, webPreferences: prefs });
  effect = new BrowserWindow({ width: 264, height: 48, show: false, transparent: true, frame: false, focusable: false, hasShadow: false, skipTaskbar: true, alwaysOnTop: true, webPreferences: prefs });
  effect.setIgnoreMouseEvents(true);
  effect.setAlwaysOnTop(true, 'floating');
  effect.setVisibleOnAllWorkspaces(true, { visibleOnFullScreen: true });
  ipcMain.on('arm', (event, nudge) => {
    if (event.sender === panel.webContents && event.senderFrame === panel.webContents.mainFrame && typeof nudge === 'boolean') {
      start(nudge);
    }
  });
  panel.on('closed', () => {
    if (!stopping) {
      app.quit();
    }
  });
  panel.on('restore', () => {
    if (session) {
      finish(session);
    }
  });
  await Promise.all([panel.loadFile('index.html'), effect.loadFile('effect.html')]);
  panel.show();
}

app.on('web-contents-created', (_event, contents) => {
  contents.on('will-navigate', event => event.preventDefault());
  contents.setWindowOpenHandler(() => ({ action: 'deny' }));
});
app.on('before-quit', () => {
  stopping = true;
  clearTimeout(hideTimer);
  if (session) {
    finish(session);
  }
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
