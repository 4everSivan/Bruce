// 动效基础：缓动、逐帧补间与元素动画。
// 按维护者要求，全站动效强制播放，不跟随系统的「减弱动态效果」设置。

export const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
export const clamp = (value, low = 0, high = 1) => Math.min(high, Math.max(low, value));
export const mix = (from, to, t) => from + (to - from) * t;

export const EASE = {
  line: (t) => t,
  out: (t) => 1 - (1 - t) ** 3,
  inOut: (t) => (t < 0.5 ? 4 * t ** 3 : 1 - (2 - 2 * t) ** 3 / 2),
};
export const RISE = "cubic-bezier(0.2, 0.8, 0.2, 1)";

/**
 * 画布与状态项共用的状态，逐帧重画时读取：
 * open 面板展开程度；focus 滚动所在的卡片；dim 压暗未聚焦的卡片；wipe / fade 换外观进度；
 * block 出口拦截；spin 状态项旋转圈数；token / plan / agent 三张卡片各自播放到第几帧。
 */
export const V = { open: 0, focus: 0, dim: 0, wipe: 1, fade: 1, block: 0, spin: 0, token: 0, plan: 0, agent: 0 };

const tweens = new Map();
const painters = [];
let ticking = false;

/** 登记重画函数；状态变化后的每一帧都会调用。 */
export const onFrame = (paint) => painters.push(paint);

const tick = (now) => {
  for (const [key, tween] of tweens) {
    tween.start ??= now;
    const progress = clamp((now - tween.start) / tween.ms);
    V[key] = mix(tween.from, tween.to, tween.ease(progress));
    if (progress === 1) {
      tweens.delete(key);
      tween.done(true);
    }
  }
  for (const paint of painters) paint();
  if (tweens.size) requestAnimationFrame(tick);
  else ticking = false;
};

export const repaint = () => {
  if (ticking) return;
  ticking = true;
  requestAnimationFrame(tick);
};

/** 补间到目标值。同名补间后来者接管，从当前值出发，不跳变；被接管的一方得到 false。 */
export const to = (key, value, ms, ease = EASE.out) => new Promise((done) => {
  tweens.get(key)?.done(false);
  tweens.set(key, { from: V[key], to: value, ms, ease, done });
  repaint();
});

export const set = (key, value) => {
  tweens.get(key)?.done(false);
  tweens.delete(key);
  V[key] = value;
  repaint();
};

export const isMoving = (key) => tweens.has(key);

/** 元素动画，先取消该元素上的旧动画，结束后停在末帧。 */
export const animate = (element, frames, ms, { delay = 0, easing = RISE } = {}) => {
  element.getAnimations().forEach((animation) => animation.cancel());
  return element.animate(frames, { duration: ms, delay, easing, fill: "both" });
};
