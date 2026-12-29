// 各章文字的进出场：同一位置逐行翻动。

import { animate } from "./motion.js";

const blocks = [...document.querySelectorAll(".say")];
const partsOf = (block) => [...block.querySelectorAll(".ln > span, [data-rise]")];
const isLine = (part) => !part.matches("[data-rise]");
let current = null;

const enterBlock = (block, direction, delay) => partsOf(block).forEach((part, i) => {
  if (isLine(part)) animate(part, [{ transform: `translateY(${112 * direction}%)` }, { transform: "none" }], 880, { delay: delay + i * 85 });
  else animate(part, [{ opacity: 0, transform: `translateY(${26 * direction}px)` }, { opacity: 1, transform: "none" }], 800, { delay: delay + i * 85 });
});

/** 都从当前位置接着走，翻得快也不跳。换到整幅版面时改为淡出，不与窗口叠在一起。 */
const leaveBlock = (block, direction, fade) => {
  for (const part of partsOf(block)) {
    const { opacity, transform } = getComputedStyle(part);
    if (fade || !isLine(part)) animate(part, [{ opacity, transform }, { opacity: 0, transform }], 200, { easing: "ease-out" });
    else animate(part, [{ transform }, { transform: `translateY(${-112 * direction}%)` }], 280, { easing: "cubic-bezier(0.5, 0, 0.9, 0.5)" });
  }
  setTimeout(() => current !== block && block.classList.remove("is-on"), 290);
};

/** 换到第 index 段文字；direction 为 1 表示向后翻，-1 表示向前翻。 */
export const say = (index, direction) => {
  const next = blocks[index];
  if (next === current) return;
  const old = current;
  current = next;
  if (old) leaveBlock(old, direction, [old, next].some((block) => block.matches(".say--wide")));
  next.classList.add("is-on");
  enterBlock(next, direction, old ? 170 : 0);
};
