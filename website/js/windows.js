// 账目一章的三个设置窗口：错落叠放，可置前、拖动、关闭。
//
// 三个档位从左上到右下铺满左右边距。点后排窗口，它滑到最前档，其余依次退一档。

import { RISE, wait } from "./motion.js";

const desk = document.getElementById("desk");
const windows = [...desk.querySelectorAll(".window")];
/** 由后到前，只含打开的窗口。 */
let order = [];
/** 当前是否停留在账目章，离开后不再自动复原已关闭窗口。 */
let active = false;
/** 每个打开的窗口占用的档位。 */
const slots = new Map();
const SLOTS = [0, 1, 2];
const GLIDE = "cubic-bezier(0.6, 0, 0.2, 1)";

const spotOf = (slot) => {
  const width = windows[0].offsetWidth;
  return [Math.round(((desk.clientWidth - width) / 2) * slot), Math.round(width * 0.064 * slot)];
};
const positionOf = (win) => {
  const [x = 0, y = 0] = (getComputedStyle(win).translate.match(/-?[\d.]+/g) ?? []).map(Number);
  return [x, y];
};
const translate = ([x, y]) => `${x}px ${y}px`;
const put = (win, spot) => (win.style.translate = translate(spot));

/** 同名动画后来者替换先来者，不同名的可以叠加（滑动、展开、放大互不影响）。 */
const play = (win, id, frames, options) => {
  win.getAnimations().filter((animation) => animation.id === id).forEach((animation) => animation.cancel());
  return Object.assign(win.animate(frames, options), { id });
};
const slide = (win, spot) => {
  const from = positionOf(win);
  put(win, spot);
  play(win, "slide", [{ translate: translate(from) }, { translate: translate(spot) }], { duration: 680, easing: GLIDE });
};
const restack = () => order.forEach((win, i) => {
  win.style.zIndex = i + 1;
  win.classList.toggle("is-front", i === order.length - 1);
});
/** 打开的窗口按前后顺序占用档位，各自滑过去。 */
const settle = () => {
  const used = order.map((win) => slots.get(win)).sort((a, b) => a - b);
  order.forEach((win, i) => {
    slots.set(win, used[i]);
    slide(win, spotOf(used[i]));
  });
};

/**
 * 置前时从原先露出的部分开始展开，不会突然跳出来。
 * 须在滑动过半前展开完，否则原先盖着它的窗口已经移开，会露出缺角。
 */
const reveal = (win, from, covers) => {
  const pad = 160;
  const right = win.offsetWidth + pad;
  const bottom = win.offsetHeight + pad;
  const x = Math.min(...covers.map((cover) => cover[0] - from[0]));
  const y = Math.min(...covers.map((cover) => cover[1] - from[1]));
  const shape = (cx, cy) => `polygon(${-pad}px ${-pad}px, ${right}px ${-pad}px, ${right}px ${cy}px, ${cx}px ${cy}px, ${cx}px ${bottom}px, ${-pad}px ${bottom}px)`;
  if (x >= 0 && y >= 0) play(win, "reveal", [{ clipPath: shape(x, y) }, { clipPath: shape(right, bottom) }], { duration: 250, easing: "cubic-bezier(0.3, 0, 0.6, 1)" });
  else play(win, "reveal", [{ opacity: 0.3 }, { opacity: 1 }], { duration: 300, easing: "ease-out" });
};

/** 置前。拖动时只换前后顺序，不归位。 */
const bring = (win, tidy = true) => {
  if (order.at(-1) === win) return;
  const from = positionOf(win);
  const covers = order.slice(order.indexOf(win) + 1).map(positionOf);
  order = [...order.filter((other) => other !== win), win];
  restack();
  reveal(win, from, covers);
  if (!tidy) return;
  settle();
  play(win, "lift", [{ scale: 1 }, { scale: 1.035, offset: 0.4 }, { scale: 1 }], { duration: 680, easing: "ease-in-out" });
};

const reopen = (win) => {
  slots.set(win, SLOTS.find((slot) => ![...slots.values()].includes(slot)));
  order.push(win);
  put(win, spotOf(slots.get(win)));
  settle();
  restack();
  win.style.visibility = "visible";
  play(win, "grow", [{ opacity: 0, scale: 0.86 }, { opacity: 1, scale: 1 }], { duration: 420, easing: "cubic-bezier(0.2, 0.9, 0.25, 1.08)" });
};
/** 动画结束时窗口可能已被重新打开，此时不隐藏。 */
const hideAfter = (animation, win) => {
  animation.onfinish = () => {
    if (!order.includes(win)) win.style.visibility = "hidden";
  };
};
const close = (win) => {
  order = order.filter((other) => other !== win);
  slots.delete(win);
  win.classList.remove("is-front");
  restack();
  const closing = play(win, "grow", [{ opacity: 1, scale: 1 }, { opacity: 0, scale: 0.92 }], { duration: 190, easing: "ease-in" });
  hideAfter(closing, win);
  // 全部关闭后若仍停留在账目章，自动轻柔复原三窗，避免无菜单重开而停留在空白页
  if (order.length === 0) {
    wait(360).then(() => {
      if (active && order.length === 0) enterWindows(1, null);
    });
  }
};

/** 打开指定窗口；已打开则置前。 */
export const showWindow = (id) => {
  const win = windows.find((item) => item.dataset.window === id);
  if (order.includes(win)) bring(win);
  else reopen(win);
};

/** 入场：与文字同向升起，依次到位。front 指定最后到位、停在最前的窗口。 */
export const enterWindows = async (direction, front, pause = wait) => {
  active = true;
  order = [];
  slots.clear();
  const queue = [...windows].sort((a, b) => (a.dataset.window === front) - (b.dataset.window === front));
  for (const [slot, win] of queue.entries()) {
    win.getAnimations().forEach((animation) => animation.cancel());
    slots.set(win, slot);
    order.push(win);
    put(win, spotOf(slot));
    restack();
    win.style.visibility = "visible";
    play(win, "grow", [{ opacity: 0, transform: `translateY(${70 * direction}px) scale(0.94)` }, { opacity: 1, transform: "none" }], { duration: 760, easing: RISE });
    await pause(130);
  }
};
export const leaveWindows = (direction) => {
  active = false;
  const leaving = order;
  order = [];
  for (const win of leaving) {
    const { opacity, transform } = getComputedStyle(win);
    const frames = [{ opacity, transform }, { opacity: 0, transform: `translateY(${-44 * direction}px) scale(0.97)` }];
    hideAfter(play(win, "grow", frames, { duration: 260, easing: "cubic-bezier(0.5, 0, 0.9, 0.5)", fill: "forwards" }), win);
  }
};

/** 移动超过 4px 算拖动，否则算点击。 */
const makeDraggable = (win) => {
  let grab = null;
  win.addEventListener("pointerdown", (event) => {
    if (event.button || event.target.closest("button")) return;
    grab = { x: event.clientX, y: event.clientY, from: null };
    win.setPointerCapture(event.pointerId);
  });
  win.addEventListener("pointermove", (event) => {
    if (!grab) return;
    const dx = event.clientX - grab.x;
    const dy = event.clientY - grab.y;
    if (!grab.from) {
      if (Math.hypot(dx, dy) < 4) return;
      bring(win, false);
      grab.from = positionOf(win);
      win.getAnimations().filter((animation) => animation.id === "slide").forEach((animation) => animation.cancel());
    }
    put(win, [grab.from[0] + dx, grab.from[1] + dy]);
  });
  win.addEventListener("pointerup", () => {
    if (grab && !grab.from) bring(win);
    grab = null;
  });
  win.addEventListener("pointercancel", () => (grab = null));
};

/** 随整页深浅色切换设置窗口画面。 */
export const setWindowMode = (mode) => {
  const suffix = mode === "dark" ? "-dark" : "";
  for (const win of windows) {
    const img = win.querySelector("img");
    const next = `assets/windows/${win.dataset.window}${suffix}.webp`;
    if (img.getAttribute("src") !== next) img.src = next;
  }
};

/** 后台预取另一套深浅色的设置窗口画面，切系统深浅色时无闪烁。 */
export const preloadWindows = (mode) => {
  const suffix = mode === "dark" ? "-dark" : "";
  return Promise.all(windows.map((win) => {
    const img = new Image();
    img.src = `assets/windows/${win.dataset.window}${suffix}.webp`;
    return img.decode().catch(() => {});
  }));
};

export const setupWindows = () => {
  for (const win of windows) {
    win.insertAdjacentHTML("beforeend", '<i></i><i></i><i></i><button aria-label="关闭窗口"></button>');
    win.querySelector("button").addEventListener("click", () => close(win));
    makeDraggable(win);
  }
  addEventListener("resize", () => order.forEach((win) => put(win, spotOf(slots.get(win)))));
};
