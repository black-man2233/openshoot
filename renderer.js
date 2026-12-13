const svgNs = 'http://www.w3.org/2000/svg';

function setupGuns() {
  const width = 420;
  const aim = { x: width / 2, y: 0 };
  const origin = { x: 90, y: 150 };
  const angle = Math.atan2(aim.y - origin.y, aim.x - origin.x);
  const degrees = angle * 180 / Math.PI;
  const barrel = { pistols: 34, shotguns: 54 };
  const fx = document.querySelector('#fx');
  const quotes = document.querySelector('#quotes');
  const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
  const guns = {
    left: document.querySelector('#left'),
    right: document.querySelector('#right'),
  };
  guns.left.setAttribute('transform', `translate(${origin.x} ${origin.y}) rotate(${degrees})`);
  guns.right.setAttribute('transform', `translate(${width - origin.x} ${origin.y}) scale(-1 1) rotate(${degrees})`);

  function add(parent, tag, attributes) {
    const node = document.createElementNS(svgNs, tag);
    for (const [name, value] of Object.entries(attributes)) {
      node.setAttribute(name, value);
    }
    parent.append(node);
    return node;
  }

  function muzzle(hand, weapon) {
    const reach = barrel[weapon];
    const x = origin.x + Math.cos(angle) * reach;
    const y = origin.y + Math.sin(angle) * reach;
    if (hand === 'left') {
      return { x, y };
    }
    return { x: width - x, y };
  }

  function bullet(from, spread) {
    const to = { x: aim.x + spread, y: aim.y };
    const length = Math.hypot(to.x - from.x, to.y - from.y);
    const tracer = add(fx, 'line', {
      x1: from.x, y1: from.y, x2: to.x, y2: to.y,
      stroke: '#ffd27a', 'stroke-width': 3, 'stroke-linecap': 'round',
      'stroke-dasharray': `14 ${length}`,
    });
    const flight = tracer.animate([{ strokeDashoffset: 0 }, { strokeDashoffset: -length }], { duration: 90, easing: 'linear' });
    flight.onfinish = () => tracer.remove();
  }

  function flash(at) {
    const burst = add(fx, 'circle', { cx: at.x, cy: at.y, r: 9, fill: '#fff1b8', stroke: '#ff9d3d', 'stroke-width': 3 });
    const fade = burst.animate([{ opacity: 1 }, { opacity: 0 }], 90);
    fade.onfinish = () => burst.remove();
  }

  function insult(line) {
    while (quotes.childElementCount >= 3) {
      quotes.firstElementChild.remove();
    }
    const text = add(quotes, 'text', { x: aim.x, y: 30, class: 'insult' });
    text.textContent = line;
    const drift = reducedMotion.matches ? [{ opacity: 1 }, { opacity: 0 }] : [
      { opacity: 1, transform: 'translateY(0)' },
      { opacity: 1, transform: 'translateY(6px)', offset: 0.7 },
      { opacity: 0, transform: 'translateY(14px)' },
    ];
    const fade = text.animate(drift, { duration: 1400, easing: 'ease-out' });
    fade.onfinish = () => text.remove();
  }

  window.openShoot.onEquipped(({ weapon }) => {
    for (const use of document.querySelectorAll('.body use')) {
      use.setAttribute('href', `#${weapon}`);
    }
  });
  window.openShoot.onFire(({ hand, weapon, line }) => {
    const from = muzzle(hand, weapon);
    flash(from);
    if (!reducedMotion.matches) {
      guns[hand].querySelector('.body').animate([{ transform: 'translateX(-7px)' }, { transform: 'translateX(0)' }], 120);
      const spreads = weapon === 'shotguns' ? [-22, -11, 0, 11, 22] : [0];
      for (const spread of spreads) {
        bullet(from, spread);
      }
    }
    insult(line);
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
