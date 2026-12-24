/** @module shake */
// Importing this registers no listeners. Nothing is measured until start().

/**
 * Open feedback when someone shakes their phone. Keep a visible way to open it too.
 *
 * A shake is ignored while a UFB composer is open. On iPhone it is also ignored while someone
 * is typing, because there it means Undo.
 * @param {Function} open Opens feedback, such as () => present({...}). May return a promise.
 * @returns {{start: Function, stop: Function}} start() returns a promise of "on", "ask", "denied" or
 * "unavailable". "ask" means that the browser wants a click first, so call start() again from one.
 * "on" doesn't promise that the device can sense motion.
 */
export function shakeToFeedback(open) {
  let current, opening = false;

  function stop() {
    if (current) window.removeEventListener("devicemotion", current);
    current = undefined;
  }

  async function start() {
    stop();
    const Motion = window.DeviceMotionEvent;
    if (!Motion || !window.isSecureContext) return "unavailable";
    const shaken = shakes();
    const listener = async ({ accelerationIncludingGravity: a, timeStamp }) => {
      if (a?.x == null || !shaken(timeStamp, a.x, a.y, a.z) || opening) return;
      if (document.querySelector("[data-ufb-composer]") || (Motion.requestPermission && typing())) return;
      opening = true;
      try {
        await open();
      } finally {
        opening = false;
      }
    };
    current = listener;
    if (Motion.requestPermission) {
      let answer;
      try {
        // Safari shows its question only during a click. It needs none if the person already agreed.
        answer = await Motion.requestPermission();
      } catch (error) {
        if (error.name !== "NotAllowedError") throw error;
        answer = "ask";
      }
      if (answer !== "granted") {
        if (current === listener) current = undefined;
        return answer;
      }
    }
    // Skip this if stop() or another start() ran during the question.
    if (current === listener) window.addEventListener("devicemotion", listener);
    return "on";
  }

  return { start, stop };
}

function typing() {
  let element = document.activeElement;
  while (element?.shadowRoot?.activeElement) element = element.shadowRoot.activeElement;
  return !!element && (element.isContentEditable || /^(INPUT|TEXTAREA)$/.test(element.tagName));
}

/**
 * Returns a function that takes a time in milliseconds and an acceleration in m/s², with gravity.
 * It returns true once per shake. Keep it in step with android/src/main/kotlin/org/ufb/ShakeToFeedback.kt.
 * @private
 */
export function shakes() {
  // More than free fall, which is as hard as a runner's phone can move downward.
  const force = 14;
  const needed = 4, within = 1000, quiet = 1000;
  // A phone put down hard rings faster than a hand can move.
  const apart = 50;
  let time, gravity, averaged = 0, direction, swings = [], quietUntil = -Infinity;

  return (now, ...reading) => {
    const elapsed = now - time;
    if (!(elapsed <= 500)) {
      gravity = reading;
      averaged = 0;
      swings = [];
    }
    time = now;
    if (!(elapsed > 0 && elapsed <= 500)) return false;
    // An average over about half a second keeps gravity and drops the shaking.
    averaged = Math.min(500, averaged + elapsed);
    gravity = gravity.map((g, i) => g + (reading[i] - g) * elapsed / (averaged + elapsed));
    const push = reading.map((a, i) => a - gravity[i]);
    const strength = Math.hypot(...push);
    if (strength < force) return false;
    if (now < quietUntil) {
      // The same shake is still going.
      quietUntil = now + quiet;
      return false;
    }
    const unit = push.map(a => a / strength);
    swings = swings.filter(at => now - at <= within);
    if (swings.length) {
      const turned = unit.reduce((sum, a, i) => sum + a * direction[i], 0) < -0.5;
      if (!turned || now - swings.at(-1) < apart) return false;
    }
    direction = unit;
    swings.push(now);
    if (swings.length < needed) return false;
    swings = [];
    quietUntil = now + quiet;
    return true;
  };
}
