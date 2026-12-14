const svgNs = 'http://www.w3.org/2000/svg';

function setupGuns() {
  const tilt = 50 * Math.PI / 180;
  const gap = 22;
  const barrel = { pistols: 34, shotguns: 54 };
  const rig = document.querySelector('#rig');
  const fx = document.querySelector('#fx');
  const marks = document.querySelector('#marks');
  const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
  const guns = {
    left: document.querySelector('#left'),
    right: document.querySelector('#right'),
  };
  let target = null;
  let frame = 0;

  function hold(weapon) {
    const reach = barrel[weapon] + gap;
    const x = Math.cos(tilt) * reach;
    const y = Math.sin(tilt) * reach;
    const degrees = -tilt * 180 / Math.PI;
    guns.left.setAttribute('transform', `translate(${-x} ${y}) rotate(${degrees})`);
    guns.right.setAttribute('transform', `translate(${x} ${y}) scale(-1 1) rotate(${degrees})`);
    for (const use of document.querySelectorAll('.body use')) {
      use.setAttribute('href', `#${weapon}`);
    }
  }

  function draw() {
    frame = 0;
    rig.setAttribute('transform', `translate(${target.x} ${target.y})`);
  }

  function add(parent, tag, attributes) {
    const node = document.createElementNS(svgNs, tag);
    for (const [name, value] of Object.entries(attributes)) {
      node.setAttribute(name, value);
    }
    parent.append(node);
    return node;
  }

  function muzzle(hand) {
    const x = Math.cos(tilt) * gap;
    const y = Math.sin(tilt) * gap;
    if (hand === 'left') {
      return { x: -x, y };
    }
    return { x, y };
  }

  function pellets(weapon) {
    if (weapon !== 'shotguns') {
      return [{ x: 0, y: 0 }];
    }
    return Array.from({ length: 5 }, () => ({ x: (Math.random() - 0.5) * 28, y: (Math.random() - 0.5) * 28 }));
  }

  function bullet(from, to) {
    const length = Math.hypot(to.x - from.x, to.y - from.y) + 6;
    const tracer = add(fx, 'line', {
      x1: from.x, y1: from.y, x2: to.x, y2: to.y,
      stroke: '#ffd27a', 'stroke-width': 3, 'stroke-linecap': 'round',
      'stroke-dasharray': `14 ${length}`,
    });
    const flight = tracer.animate([{ strokeDashoffset: 0 }, { strokeDashoffset: -length }], { duration: 70, easing: 'linear' });
    flight.onfinish = () => tracer.remove();
  }

  function hole(at, offset) {
    const mark = add(marks, 'circle', { cx: at.x + offset.x, cy: at.y + offset.y, r: 3.5, fill: '#1a110b', stroke: '#f6ecdd', 'stroke-width': 1.5 });
    const fade = mark.animate([{ opacity: 1 }, { opacity: 1, offset: 0.6 }, { opacity: 0 }], 800);
    fade.onfinish = () => mark.remove();
  }

  function flash(at) {
    const burst = add(fx, 'circle', { cx: at.x, cy: at.y, r: 9, fill: '#fff1b8', stroke: '#ff9d3d', 'stroke-width': 3 });
    const fade = burst.animate([{ opacity: 1 }, { opacity: 0 }], 90);
    fade.onfinish = () => burst.remove();
  }

  function insult(line, at) {
    const shown = marks.querySelectorAll('text');
    if (shown.length >= 3) {
      shown[0].remove();
    }
    const x = Math.min(Math.max(at.x, 170), window.innerWidth - 170);
    const y = Math.max(at.y - 28, 24);
    const text = add(marks, 'text', { x, y, class: 'insult' });
    text.textContent = line;
    const drift = reducedMotion.matches ? [{ opacity: 1 }, { opacity: 0 }] : [
      { opacity: 1, transform: 'translateY(0)' },
      { opacity: 1, transform: 'translateY(-10px)', offset: 0.7 },
      { opacity: 0, transform: 'translateY(-20px)' },
    ];
    const fade = text.animate(drift, { duration: 1500, easing: 'ease-out' });
    fade.onfinish = () => text.remove();
  }

  hold('pistols');
  window.openShoot.onEquipped(({ weapon }) => hold(weapon));
  window.openShoot.onAim(point => {
    target = point;
    if (!frame) {
      frame = requestAnimationFrame(draw);
    }
  });
  window.openShoot.onFire(({ hand, weapon, line, at }) => {
    const from = muzzle(hand);
    const spread = pellets(weapon);
    flash(from);
    if (!reducedMotion.matches) {
      guns[hand].querySelector('.body').animate([{ transform: 'translateX(-7px)' }, { transform: 'translateX(0)' }], 120);
      for (const offset of spread) {
        bullet(from, offset);
      }
    }
    for (const offset of spread) {
      hole(at, offset);
    }
    insult(line, at);
  });
}

function setupPanel() {
  const status = document.querySelector('#status');
  const sound = document.querySelector('#sound');
  let audio;

  function equip(nudge) {
    const weapon = document.querySelector('input[name="weapon"]:checked').value;
    if (sound.checked) {
      audio ??= new AudioContext();
      audio.resume().catch(() => { sound.checked = false; });
    }
    window.openShoot.equip(nudge, weapon);
  }

  function bang({ hand, weapon }) {
    if (!sound.checked || audio?.state !== 'running') {
      return;
    }
    const shotgun = weapon === 'shotguns';
    const tone = audio.createOscillator();
    const gain = audio.createGain();
    const now = audio.currentTime;
    const length = shotgun ? 0.2 : 0.09;
    tone.type = shotgun ? 'sawtooth' : 'triangle';
    tone.frequency.setValueAtTime(shotgun ? 160 : (hand === 'left' ? 350 : 285), now);
    tone.frequency.exponentialRampToValueAtTime(shotgun ? 30 : 56, now + length);
    gain.gain.setValueAtTime(shotgun ? 0.26 : 0.18, now);
    gain.gain.exponentialRampToValueAtTime(0.001, now + length);
    tone.connect(gain).connect(audio.destination);
    tone.start(now);
    tone.stop(now + length + 0.01);
  }

  document.querySelector('#visual').addEventListener('click', () => equip(false));
  document.querySelector('#nudge').addEventListener('click', () => equip(true));
  window.openShoot.onStatus(text => { status.textContent = text; });
  window.openShoot.onFire(bang);
}

if (document.querySelector('#guns')) {
  setupGuns();
} else {
  setupPanel();
}
