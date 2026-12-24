import assert from "node:assert/strict";
import test from "node:test";
import { shakes, shakeToFeedback } from "../shake.js";

// Counts shakes while the phone lies flat and move() pushes it sideways, or up and down.
function count(seconds, move, { upright = false, hertz = 60 } = {}) {
  const shaken = shakes();
  let total = 0;
  for (let i = 0; i <= seconds * hertz; i++) {
    const t = i / hertz, push = move(t);
    if (shaken(t * 1000, upright ? 0 : push, 0, 9.8 + (upright ? push : 0))) total++;
  }
  return total;
}
const wave = (force, hertz) => t => force * Math.sin(2 * Math.PI * hertz * t);

// A runner lands for a third of each stride and falls freely for the rest.
const stride = t => t % 1 < 0.35 ? 28.6 * Math.sin(Math.PI * (t % 1) / 0.35) : -9.8;

test("one shake counts once however long it lasts", () => {
  for (const hertz of [20, 60, 200]) for (const speed of [3, 4, 6])
    assert.equal(count(4, wave(25, speed), { hertz }), 1, `${speed} at ${hertz}`);
  assert.equal(count(4, wave(25, 4), { upright: true }), 1);
});

test("a second shake counts after a pause", () => {
  assert.equal(count(5, t => t % 3 < 1.2 ? wave(25, 4)(t) : 0), 2);
});

test("ordinary movement is ignored", () => {
  assert.equal(count(5, () => 0), 0, "still");
  assert.equal(count(5, wave(9, 4)), 0, "gentle");
  assert.equal(count(5, wave(20, 1)), 0, "slow");
  for (const start of [0, 0.1, 0.2, 0.3, 0.5, 0.7, 0.9])
    assert.equal(count(10, t => stride(t * 2.8 + start), { upright: true }), 0, `running from ${start}`);
  assert.equal(count(5, t => t >= 1 && t <= 1.2 ? 40 : 0), 0, "one jolt");
  assert.equal(count(3, t => t < 1 ? 0 : 60 * Math.exp((1 - t) * 20) * Math.sin(80 * Math.PI * (t - 1)),
    { upright: true, hertz: 200 }), 0, "put down hard");
});

test("a gap in the readings starts again", () => {
  const shaken = shakes();
  assert.ok(![0, 600, 1200, 1800, 2400, 3000].some(t => shaken(t, t % 1200 ? -40 : 40, 0, 9.8)));
});

// A page with the parts of the browser that shakeToFeedback uses.
function browser(requestPermission) {
  const listeners = new Set();
  globalThis.document = { activeElement: null, querySelector: () => null };
  globalThis.window = {
    isSecureContext: true,
    DeviceMotionEvent: requestPermission ? { requestPermission } : {},
    addEventListener: (type, fn) => listeners.add(fn),
    removeEventListener: (type, fn) => listeners.delete(fn),
  };
  let time = 0;
  return {
    listeners,
    async shake() {
      time += 5000;
      for (let i = 0; i < 60; i++) for (const fn of listeners)
        fn({ timeStamp: time + i * 16, accelerationIncludingGravity: { x: wave(25, 4)(i * 0.016), y: 0, z: 9.8 } });
      await new Promise(setImmediate);
    },
  };
}

test("nothing listens before start or after stop", async () => {
  const page = browser();
  let opened = 0;
  const shake = shakeToFeedback(() => { opened++; });
  assert.equal(page.listeners.size, 0);
  assert.equal(await shake.start(), "on");
  assert.equal(await shake.start(), "on");
  assert.equal(page.listeners.size, 1);
  await page.shake();
  assert.equal(opened, 1);
  shake.stop();
  assert.equal(page.listeners.size, 0);
});

test("a shake is ignored while feedback is opening or open", async () => {
  const page = browser();
  let opened = 0, finish;
  await shakeToFeedback(() => { opened++; return new Promise(resolve => { finish = resolve; }); }).start();
  await page.shake();
  await page.shake();
  assert.equal(opened, 1);
  finish();
  await new Promise(setImmediate);
  await page.shake();
  assert.equal(opened, 2);
  finish();
  document.querySelector = selector => selector === "[data-ufb-composer]" ? {} : null;
  await page.shake();
  assert.equal(opened, 2);
});

test("on iPhone a shake while typing means Undo", async () => {
  const typing = { tagName: "DIV", shadowRoot: { activeElement: { tagName: "TEXTAREA" } } };
  for (const [ask, expected] of [[async () => "granted", 0], [undefined, 1]]) {
    const page = browser(ask);
    let opened = 0;
    await shakeToFeedback(() => { opened++; }).start();
    document.activeElement = typing;
    await page.shake();
    assert.equal(opened, expected);
  }
});

test("start says when the browser wants a click, refuses or can't", async () => {
  const wantsClick = async () => { throw new DOMException("", "NotAllowedError"); };
  for (const [ask, expected] of [[wantsClick, "ask"], [async () => "denied", "denied"]]) {
    const page = browser(ask);
    assert.equal(await shakeToFeedback(() => {}).start(), expected);
    assert.equal(page.listeners.size, 0);
  }
  browser();
  window.isSecureContext = false;
  assert.equal(await shakeToFeedback(() => {}).start(), "unavailable");
});

test("stop works during the browser's question", async () => {
  let answer;
  const page = browser(() => new Promise(resolve => { answer = resolve; }));
  const shake = shakeToFeedback(() => {});
  const started = shake.start();
  shake.stop();
  answer("granted");
  await started;
  assert.equal(page.listeners.size, 0);
});
