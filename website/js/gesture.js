// 滚轮与触控板手势识别：一次手势只翻一章。不依赖 DOM，由 tests/unit/u_website_gesture.test.mjs 直接测试。
//
// 甩一下触控板，松手后系统还会补一秒多的惯性事件，它们都算同一次手势。
// 要再翻一章，得停一下、在惯性中重新发力，或反向。

/** 相隔超过这个时间（毫秒）的事件算新手势。 */
const QUIET = 160;
/** 翻章后至少隔这么久才可能再翻。 */
const HOLD = 560;
/** 触控板累计位移达到这个值（像素）才翻章，避免轻微触碰误翻。 */
const TRAVEL = 22;

/**
 * @returns {(delta: number, time: number) => -1 | 0 | 1} 传入归一化后的位移（像素）与事件时间（毫秒），返回翻章方向，0 表示不翻
 */
export const createGesture = () => {
  let last = -Infinity;
  let turnedAt = -Infinity;
  let direction = 0;
  let travel = 0;
  // spent 表示本次手势已翻过一章；speed 为平滑后的速度，floor 与 peak 是翻章以来的最低与最高速度
  let spent = false;
  let speed = 0;
  let floor = 0;
  let peak = 0;

  return (delta, time) => {
    const size = Math.abs(delta);
    const way = Math.sign(delta);
    const fresh = time - last > QUIET;
    const reversed = way !== direction && size > 3;
    last = time;

    if (fresh || reversed) {
      // 慢速拨动、每次不足一章时，把上一次的位移折半带过来，否则永远翻不动
      const carry = fresh && way === direction && !spent && time - turnedAt > 900;
      travel = carry ? travel * 0.5 : 0;
      direction = way;
      spent = false;
      speed = floor = peak = size;
    }
    speed += (size - speed) * 0.4;
    peak = Math.max(peak, speed);

    if (spent) {
      floor = Math.min(floor, speed);
      const since = time - turnedAt;
      const pushed = speed > Math.max(floor * 2, floor + 14);
      const sustained = since > 1300 && speed > peak * 0.7;
      if (since < HOLD || !(pushed || sustained)) return 0;
      spent = false;
      travel = 0;
    }

    travel += delta;
    // 鼠标滚轮每格位移不是整数，一格就翻
    const notch = size >= 3.5 && !Number.isInteger(delta);
    if (time - turnedAt < HOLD || (Math.abs(travel) < TRAVEL && !notch)) return 0;
    spent = true;
    turnedAt = time;
    floor = peak = speed;
    return way;
  };
};
