if (document.querySelector('#pistols')) {
  const light = document.querySelector('#quip-light');
  const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
  window.openShoot.onEquipped(quips => { light.style.display = quips ? '' : 'none'; });
  window.openShoot.onFire(hand => {
    const pistol = document.getElementById(hand);
    if (!reducedMotion.matches) {
      pistol.animate([{ transform: 'translateX(-4px)' }, { transform: 'translateX(0)' }], 110);
    }
    pistol.querySelector('.flash').animate([{ opacity: 1 }, { opacity: 0 }], 100);
  });
} else {
  const status = document.querySelector('#status');
  const sound = document.querySelector('#sound');
  let audio;
  function equip(nudge) {
    if (sound.checked) {
      audio ??= new AudioContext();
      audio.resume().catch(() => { sound.checked = false; });
    }
    window.openShoot.equip(nudge);
  }
  document.querySelector('#visual').addEventListener('click', () => equip(false));
  document.querySelector('#nudge').addEventListener('click', () => equip(true));
  window.openShoot.onStatus(text => { status.textContent = text; });
  window.openShoot.onFire(hand => {
    if (!sound.checked || audio?.state !== 'running') {
      return;
    }
    const tone = audio.createOscillator();
    const gain = audio.createGain();
    const now = audio.currentTime;
    tone.type = 'triangle';
    tone.frequency.setValueAtTime(hand === 'left' ? 350 : 285, now);
    tone.frequency.exponentialRampToValueAtTime(56, now + 0.09);
    gain.gain.setValueAtTime(0.18, now);
    gain.gain.exponentialRampToValueAtTime(0.001, now + 0.09);
    tone.connect(gain).connect(audio.destination);
    tone.start(now);
    tone.stop(now + 0.1);
  });
}
