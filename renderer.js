const indicator = document.querySelector('#indicator');
if (indicator) {
  const impact = document.querySelector('#impact');
  window.openShoot.onIndicator(text => {
    indicator.hidden = !text;
    indicator.textContent = text;
    impact.hidden = Boolean(text);
  });
} else {
  const status = document.querySelector('#status');
  const sound = document.querySelector('#sound');
  let audio;
  function arm(nudge) {
    if (sound.checked) {
      audio ??= new AudioContext();
      audio.resume().catch(() => { sound.checked = false; });
    }
    window.openShoot.arm(nudge);
  }
  document.querySelector('#visual').addEventListener('click', () => arm(false));
  document.querySelector('#nudge').addEventListener('click', () => arm(true));
  window.openShoot.onStatus(text => { status.textContent = text; });
  window.openShoot.onShot(() => {
    if (!sound.checked || audio?.state !== 'running') {
      return;
    }
    const tone = audio.createOscillator();
    const gain = audio.createGain();
    const now = audio.currentTime;
    tone.type = 'triangle';
    tone.frequency.setValueAtTime(240, now);
    tone.frequency.exponentialRampToValueAtTime(42, now + 0.09);
    gain.gain.setValueAtTime(0.18, now);
    gain.gain.exponentialRampToValueAtTime(0.001, now + 0.09);
    tone.connect(gain).connect(audio.destination);
    tone.start(now);
    tone.stop(now + 0.1);
  });
}
