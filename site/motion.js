"use strict";
// Novrin Store motion: the easing curves, every animation's timing, and the small pure helpers the
// page uses (no DOM), so node --test can pin them. Same approach as Novrin Memory Guard for Mac: Qt's
// curves sampled into CSS linear() variables; styles.css carries the same strings (a test checks).
// Loaded by index.html as a plain script (window.motion) and by the tests via require.
(function (root) {
  const EASINGS = {
    linear: (t) => t,
    outCubic: (t) => { const u = t - 1; return u * u * u + 1; },
    inOutSine: (t) => -0.5 * (Math.cos(Math.PI * t) - 1),
    // Qt's Easing.OutBack with its default overshoot 1.70158.
    outBack: (t) => { const u = t - 1, s = 1.70158; return u * u * ((s + 1) * u + s) + 1; },
  };
  /** A CSS linear() easing of n + 1 samples of a named curve. */
  function cssEasing(name, n = 24) {
    const f = EASINGS[name];
    const pts = [];
    for (let i = 0; i <= n; i++) pts.push(+f(i / n).toFixed(4));
    return `linear(${pts.join(", ")})`;
  }
  /** The CSS variable that holds a curve: outCubic -> --ease-out-cubic. */
  const easeVar = (name) => `--ease-${name.replace(/[A-Z]/g, (m) => `-${m.toLowerCase()}`)}`;

  // Every animation: duration (ms), curve, and what it moves. `css` is the exact declaration fragment
  // styles.css uses; entries without one are driven from app.js with these numbers.
  const TIMING = {
    glowA: { ms: 26000, ease: "inOutSine", what: "backdrop glow (accent), drifting", css: "drift-a 26000ms var(--ease-in-out-sine)" },
    glowB: { ms: 31000, ease: "inOutSine", what: "backdrop glow (teal), drifting", css: "drift-b 31000ms var(--ease-in-out-sine)" },
    glowC: { ms: 37000, ease: "inOutSine", what: "backdrop glow (violet), drifting", css: "drift-c 37000ms var(--ease-in-out-sine)" },
    shimmer: { ms: 1400, ease: "inOutSine", what: "skeleton shimmer while the catalog loads", css: "shimmer 1400ms var(--ease-in-out-sine)" },
    entrance: { ms: 450, ease: "outCubic", what: "cards and panels rising in", css: "enter 450ms var(--ease-out-cubic)" },
    stagger: { ms: 40, ease: "linear", what: "entrance delay per card", css: "var(--i) * 40ms" },
    page: { ms: 320, ease: "outCubic", what: "page (route) change", css: "page-in 320ms var(--ease-out-cubic)" },
    heroIcon: { ms: 520, ease: "outBack", what: "detail page icon popping in", css: "pop-in 520ms var(--ease-out-back)" },
    hover: { ms: 200, ease: "outCubic", what: "hover lift", css: "transform 200ms var(--ease-out-cubic)" },
    glowRing: { ms: 200, ease: "linear", what: "hover border glow", css: "opacity 200ms var(--ease-linear)" },
    press: { ms: 250, ease: "outBack", what: "press and release", css: "transform 250ms var(--ease-out-back)" },
    progress: { ms: 450, ease: "outCubic", what: "install/update bar filling", css: "transform 450ms var(--ease-out-cubic)" },
    working: { ms: 1100, ease: "linear", what: "bar sheen while the size is unknown or installing", css: "sweep 1100ms var(--ease-linear)" },
    done: { ms: 520, ease: "outBack", what: "done tick popping in", css: "tick-pop 520ms var(--ease-out-back)" },
    donePulse: { ms: 700, ease: "outCubic", what: "done glow ring", css: "pulse 700ms var(--ease-out-cubic)" },
    doneHold: { ms: 1100, ease: "linear", what: "how long the done state shows before the buttons return" },
    settle: { ms: 260, ease: "outCubic", what: "buttons returning after an install", css: "settle 260ms var(--ease-out-cubic)" },
    flip: { ms: 450, ease: "outCubic", what: "cards moving to their new place on a filter change" },
    flipIn: { ms: 450, ease: "outCubic", what: "cards joining on a filter change (the entrance)" },
    toastIn: { ms: 300, ease: "outCubic", what: "toast sliding up", css: "toast-in 300ms var(--ease-out-cubic)" },
    toastOut: { ms: 200, ease: "linear", what: "toast fading out", css: "toast-out 200ms var(--ease-linear)" },
    tab: { ms: 200, ease: "linear", what: "category tab colours", css: "background-color 200ms var(--ease-linear)" },
    refresh: { ms: 800, ease: "linear", what: "refresh icon spinning", css: "refresh-spin 800ms linear" },
  };

  /** Entrance delay (ms) of the i-th card; capped so long lists don't keep the user waiting. */
  const STAGGER_CAP = 12;
  const stagger = (i) => Math.min(Math.max(0, i | 0), STAGGER_CAP) * TIMING.stagger.ms;

  /** The share done, 0..1, from a progress label of the main process ("Downloading 42%"); null when it
   * does not say ("Starting…", "Downloading…", "Installing…"). */
  function progressOf(label) {
    const m = /(\d{1,3})\s*%/.exec(String(label || ""));
    return m ? Math.min(1, Number(m[1]) / 100) : null;
  }

  /** FLIP: the transform that puts an element laid out at `last` back where it was (`first`). */
  function flipFrom(first, last) {
    return { dx: Math.round(first.left - last.left), dy: Math.round(first.top - last.top) };
  }

  /** The done animations resume where they were when a re-render rebuilds the button. */
  const elapsedDelay = (at, now) => `-${Math.max(0, Math.round(now - at))}ms`;

  const api = { EASINGS, cssEasing, easeVar, TIMING, STAGGER_CAP, stagger, progressOf, flipFrom, elapsedDelay };
  if (typeof module === "object" && module.exports) module.exports = api;
  else root.motion = api;
})(typeof window !== "undefined" ? window : globalThis);
