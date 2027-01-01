// 0RB1T (0RB1T.MR-Y.DEV) -- Diegetic Procedural WebAudio Console Soundscape (Zero External Audio Assets)
(function (global) {
  "use strict";

  const PREF_KEY = "0rb1t_audio_enabled_v1";
  let ctx = null;
  let enabled = false;
  let lastTickMs = 0;

  // Ambient low-level carrier hum nodes (for close-up 3D lock & derelict carrier)
  let ambOsc = null;
  let ambSub = null;
  let ambGain = null;
  let ambFilter = null;

  try {
    enabled = localStorage.getItem(PREF_KEY) === "1";
  } catch (_) {}

  function ensureContext() {
    if (ctx) return ctx;
    const AC = global.AudioContext || global.webkitAudioContext;
    if (!AC) return null;
    try {
      ctx = new AC();
      // Set up ultra-subtle ambient carrier oscillator chain (muted until updateAmbient raises gain)
      ambFilter = ctx.createBiquadFilter();
      ambFilter.type = "lowpass";
      ambFilter.frequency.value = 180;

      ambGain = ctx.createGain();
      ambGain.gain.value = 0.0001;

      ambOsc = ctx.createOscillator();
      ambOsc.type = "sine";
      ambOsc.frequency.value = 58;

      ambSub = ctx.createOscillator();
      ambSub.type = "triangle";
      ambSub.frequency.value = 116;

      ambOsc.connect(ambFilter);
      ambSub.connect(ambFilter);
      ambFilter.connect(ambGain);
      ambGain.connect(ctx.destination);
      ambOsc.start();
      ambSub.start();
    } catch (_) {
      ctx = null;
    }
    return ctx;
  }

  function isOn() {
    return Boolean(enabled && (global.AudioContext || global.webkitAudioContext));
  }

  function syncContextState() {
    if (!ctx) return;
    if (enabled && !document.hidden) {
      if (ctx.state === "suspended") ctx.resume().catch(() => {});
    } else if (ctx.state === "running") {
      ctx.suspend().catch(() => {});
    }
  }

  function setEnabled(next) {
    const requested = Boolean(next);
    if (requested && !ensureContext()) {
      enabled = false;
      try { localStorage.setItem(PREF_KEY, "0"); } catch (_) {}
      return false;
    }
    enabled = requested;
    try { localStorage.setItem(PREF_KEY, enabled ? "1" : "0"); } catch (_) {}
    if (enabled) {
      syncContextState();
      if (!document.hidden) playLock();
    } else if (ambGain && ctx) {
      ambGain.gain.setTargetAtTime(0.0001, ctx.currentTime, 0.08);
      syncContextState();
    }
    return enabled;
  }

  function toggle() {
    return setEnabled(!enabled);
  }

  // Tactile mechanical aerospace console keyswitch click (18 ms)
  function playClick() {
    if (!enabled) return;
    const ac = ensureContext();
    if (!ac) return;
    const t = ac.currentTime;
    const osc = ac.createOscillator();
    const g = ac.createGain();
    osc.type = "triangle";
    osc.frequency.setValueAtTime(1180, t);
    osc.frequency.exponentialRampToValueAtTime(340, t + 0.018);
    g.gain.setValueAtTime(0.045, t);
    g.gain.exponentialRampToValueAtTime(0.0001, t + 0.02);
    osc.connect(g);
    g.connect(ac.destination);
    osc.start(t);
    osc.stop(t + 0.022);
  }

  // Crisp 2-tone Doppler 3D target lock-on chirp
  function playLock() {
    if (!enabled) return;
    const ac = ensureContext();
    if (!ac) return;
    const t = ac.currentTime;
    const osc = ac.createOscillator();
    const g = ac.createGain();
    osc.type = "sine";
    osc.frequency.setValueAtTime(840, t);
    osc.frequency.setValueAtTime(1260, t + 0.038);
    g.gain.setValueAtTime(0.055, t);
    g.gain.exponentialRampToValueAtTime(0.0001, t + 0.11);
    osc.connect(g);
    g.connect(ac.destination);
    osc.start(t);
    osc.stop(t + 0.115);
  }

  // RF telemetry packet burst (short FSK chirp for observe, classify, uplink, sync)
  function playSignal() {
    if (!enabled) return;
    const ac = ensureContext();
    if (!ac) return;
    const t = ac.currentTime;
    const freqs = [1420, 1780, 1420, 2040];
    const osc = ac.createOscillator();
    const g = ac.createGain();
    osc.type = "sine";
    for (let i = 0; i < freqs.length; i++) {
      osc.frequency.setValueAtTime(freqs[i], t + i * 0.022);
    }
    g.gain.setValueAtTime(0.04, t);
    g.gain.exponentialRampToValueAtTime(0.0001, t + freqs.length * 0.022 + 0.03);
    osc.connect(g);
    g.connect(ac.destination);
    osc.start(t);
    osc.stop(t + freqs.length * 0.022 + 0.035);
  }

  // Muted archival telemetry chime for conjunction, collision, or interstellar visitor alerts
  function playAlert() {
    if (!enabled) return;
    const ac = ensureContext();
    if (!ac) return;
    const t = ac.currentTime;
    for (const [f, off] of [[440, 0], [330, 0.12]]) {
      const osc = ac.createOscillator();
      const g = ac.createGain();
      osc.type = "triangle";
      osc.frequency.setValueAtTime(f, t + off);
      g.gain.setValueAtTime(0.05, t + off);
      g.gain.exponentialRampToValueAtTime(0.0001, t + off + 0.18);
      osc.connect(g);
      g.connect(ac.destination);
      osc.start(t + off);
      osc.stop(t + off + 0.19);
    }
  }

  // Subtle mechanical analog tape scrub tick (rate-limited)
  function playTapeTick() {
    if (!enabled) return;
    const now = performance.now();
    if (now - lastTickMs < 48) return;
    lastTickMs = now;
    const ac = ensureContext();
    if (!ac) return;
    const t = ac.currentTime;
    const osc = ac.createOscillator();
    const g = ac.createGain();
    osc.type = "square";
    osc.frequency.setValueAtTime(620, t);
    g.gain.setValueAtTime(0.018, t);
    g.gain.exponentialRampToValueAtTime(0.0001, t + 0.01);
    osc.connect(g);
    g.connect(ac.destination);
    osc.start(t);
    osc.stop(t + 0.012);
  }

  // Gentle carrier hum when zoomed closely on an object (slightly eerie resonant tone on Derelicts/UNIDs)
  function updateAmbient(isCloseFocus, isDerelictOrUnid) {
    if (!ambGain || !ctx) return;
    const t = ctx.currentTime;
    if (!enabled || !isCloseFocus) {
      ambGain.gain.setTargetAtTime(0.0001, t, 0.18);
      return;
    }
    const baseFreq = isDerelictOrUnid ? 73.4 : 58.0;
    const subFreq = isDerelictOrUnid ? 220.2 : 116.0;
    ambOsc.frequency.setTargetAtTime(baseFreq, t, 0.25);
    ambSub.frequency.setTargetAtTime(subFreq, t, 0.25);
    ambFilter.frequency.setTargetAtTime(isDerelictOrUnid ? 320 : 150, t, 0.25);
    ambGain.gain.setTargetAtTime(isDerelictOrUnid ? 0.022 : 0.012, t, 0.3);
  }


  // Soft, grounded two-note confirmation for a newly reached ORBI milestone.
  function playMilestone() {
    if (!isOn() || document.hidden) return;
    const ac = ensureContext();
    if (!ac) return;
    const t = ac.currentTime;
    for (const [frequency, offset, level] of [[523.25, 0, 0.042], [659.25, 0.105, 0.036]]) {
      const osc = ac.createOscillator();
      const gain = ac.createGain();
      osc.type = "sine";
      osc.frequency.setValueAtTime(frequency, t + offset);
      gain.gain.setValueAtTime(0.0001, t + offset);
      gain.gain.exponentialRampToValueAtTime(level, t + offset + 0.018);
      gain.gain.exponentialRampToValueAtTime(0.0001, t + offset + 0.28);
      osc.connect(gain);
      gain.connect(ac.destination);
      osc.start(t + offset);
      osc.stop(t + offset + 0.3);
    }
  }

  document.addEventListener("visibilitychange", syncContextState);

  global.OrbitAudio = {
    isOn,
    setEnabled,
    toggle,
    playClick,
    playLock,
    playSignal,
    playAlert,
    playMilestone,
    playTapeTick,
    updateAmbient,
  };
})(window);
