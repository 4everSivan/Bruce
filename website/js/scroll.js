// 翻章：滚轮与触控板一次手势一章，按键一次一章，菜单直接到位，拖动滚动条按位置换章。
// 页面仍有真实的滚动距离，因此滚动条、刷新后的位置恢复都照常可用。

import { createGesture } from "./gesture.js";
import { enter, LAST_CHAPTER, step } from "./chapters.js";
import { clamp, EASE, mix } from "./motion.js";
import { drift } from "./wallpaper.js";

/** 每章占 80vh 的滚动距离，与 chapters.css 中 .story 的高度一致。 */
const pitch = () => innerHeight * 0.8;
/** 正在前往的章；期间不按滚动位置换章，途经的章节不会逐个闪过。 */
let target = null;
let gliding = 0;

const glide = async (top) => {
  gliding += 1;
  const id = gliding;
  const from = scrollY;
  const ms = clamp(Math.abs(top - from) * 0.3, 300, 900);
  const start = performance.now();
  while (id === gliding) {
    const progress = clamp((performance.now() - start) / ms);
    scrollTo(0, mix(from, top, EASE.inOut(progress)));
    if (progress === 1) return true;
    await new Promise(requestAnimationFrame);
  }
  return false;
};

export const goTo = async (chapter) => {
  target = chapter;
  enter(chapter);
  if (await glide(chapter * pitch())) target = null;
};
const goBy = (offset) => {
  const next = clamp(step + offset, 0, LAST_CHAPTER);
  if (next !== step) goTo(next);
};

const followScroll = () => {
  const position = scrollY / pitch();
  drift(position / LAST_CHAPTER);
  // 偏离当前章过半再多一点才换，停在交界处不会来回跳
  if (target === null && (step < 0 || Math.abs(position - step) > 0.55)) enter(clamp(Math.round(position), 0, LAST_CHAPTER));
};

const onKey = (event) => {
  if (event.metaKey || event.ctrlKey || event.altKey) return;
  if (event.key === " " && event.target.closest("button, a")) return;
  const moves = { ArrowDown: 1, PageDown: 1, ArrowUp: -1, PageUp: -1, " ": event.shiftKey ? -1 : 1, Home: -LAST_CHAPTER, End: LAST_CHAPTER };
  if (!(event.key in moves)) return;
  event.preventDefault();
  if (!event.repeat) goBy(moves[event.key]);
};

/**
 * @param {() => boolean} isMenuOpen 菜单展开时滚轮不翻章，方向键归菜单使用
 */
export const setupScroll = (isMenuOpen) => {
  const recognize = createGesture();
  addEventListener("wheel", (event) => {
    // 双指缩放与左右滑返回照旧
    if (event.ctrlKey || Math.abs(event.deltaX) > Math.abs(event.deltaY)) return;
    event.preventDefault();
    if (!event.deltaY || isMenuOpen()) return;
    const unit = [1, 16, innerHeight][event.deltaMode];
    const turn = recognize(event.deltaY * unit, event.timeStamp);
    if (turn) goBy(turn);
  }, { passive: false });
  addEventListener("keydown", (event) => isMenuOpen() || onKey(event));
  addEventListener("touchstart", () => {
    gliding += 1;
    target = null;
  }, { passive: true });
  addEventListener("scroll", followScroll, { passive: true });
  addEventListener("resize", () => scrollTo(0, step * pitch()));
  followScroll();
};
