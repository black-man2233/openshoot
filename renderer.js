const MAX_TARGETS = 7;
const TARGET_SIZE = 72;
const TARGET_LIFETIME_MS = 5000;

const range = document.getElementById('range');
const scoreEl = document.getElementById('score');
const hitsEl = document.getElementById('hits');
const hintEl = document.getElementById('hint');
const resetBtn = document.getElementById('reset');
const soundToggleBtn = document.getElementById('sound-toggle');
const soundLabel = document.getElementById('sound-label');

let score = 0;
let hits = 0;
let soundEnabled = true;
let activeTargets = [];
let audioCtx = null;

function getAudio() {
  if (audioCtx === null) {
    audioCtx = new (window.AudioContext || window.webkitAudioContext)();
  }
  return audioCtx;
}

function playShot() {
  if (!soundEnabled) {
    return;
  }
  try {
    const ctx = getAudio();
    if (ctx.state === 'suspended') {
      ctx.resume();
    }
    const osc = ctx.createOscillator();
    const gain = ctx.createGain();
    osc.type = 'square';
    osc.frequency.setValueAtTime(220, ctx.currentTime);
    osc.frequency.exponentialRampToValueAtTime(40, ctx.currentTime + 0.15);

    gain.gain.setValueAtTime(0.2, ctx.currentTime);
    gain.gain.exponentialRampToValueAtTime(0.001, ctx.currentTime + 0.15);

    osc.connect(gain);
    gain.connect(ctx.destination);

    osc.start();
    osc.stop(ctx.currentTime + 0.15);
  } catch (err) {
    console.warn('Audio error:', err);
  }
}

function randomPosition() {
  const rect = range.getBoundingClientRect();
  const width = rect.width || window.innerWidth - 48;
  const height = rect.height || window.innerHeight - 150;

  const maxX = Math.max(TARGET_SIZE, width - TARGET_SIZE);
  const maxY = Math.max(TARGET_SIZE, height - TARGET_SIZE);

  return {
    x: Math.floor(Math.random() * (maxX - TARGET_SIZE)) + TARGET_SIZE / 2,
    y: Math.floor(Math.random() * (maxY - TARGET_SIZE)) + TARGET_SIZE / 2,
  };
}

function removeTarget(target) {
  const index = activeTargets.indexOf(target);
  if (index !== -1) {
    activeTargets.splice(index, 1);
  }
  target.remove();
  if (activeTargets.length === 0) {
    hintEl.style.display = 'flex';
  }
}

function raiseTarget() {
  if (activeTargets.length >= MAX_TARGETS) {
    return;
  }
  const button = document.createElement('button');
  button.type = 'button';
  button.className = 'target';
  button.setAttribute('aria-label', 'Shooting Target');
  const pos = randomPosition();
  button.style.left = `${pos.x}px`;
  button.style.top = `${pos.y}px`;

  const timer = setTimeout(() => removeTarget(button), TARGET_LIFETIME_MS);
  button.addEventListener('click', (event) => {
    event.stopPropagation();
    shoot(button, timer);
  });

  activeTargets.push(button);
  range.appendChild(button);
  hintEl.style.display = 'none';
}

function shoot(target, timer) {
  clearTimeout(timer);
  score += 100;
  hits += 1;
  scoreEl.textContent = String(score);
  hitsEl.textContent = String(hits);
  playShot();
  target.classList.add('hit');
  setTimeout(() => removeTarget(target), 160);
}

function clearAll() {
  for (const target of activeTargets) {
    target.remove();
  }
  activeTargets = [];
  hintEl.style.display = 'flex';
}

range.addEventListener('click', () => {
  raiseTarget();
});

document.addEventListener('keydown', (event) => {
  if (event.code === 'Space' || event.code === 'Enter') {
    event.preventDefault();
    raiseTarget();
  }
});

resetBtn.addEventListener('click', () => {
  clearAll();
  score = 0;
  hits = 0;
  scoreEl.textContent = '0';
  hitsEl.textContent = '0';
});

soundToggleBtn.addEventListener('click', () => {
  soundEnabled = !soundEnabled;
  soundLabel.textContent = soundEnabled ? 'Audio On' : 'Muted';
  soundToggleBtn.classList.toggle('active', soundEnabled);
});

// Auto-spawn first target for instant engagement
setTimeout(raiseTarget, 300);
