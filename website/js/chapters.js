// 八章的编排：每章的画面、文字与离场。滚动只决定当前是第几章，进章后按自己的时间线完整播放。
//
// 面板只往下走一遍：Token（顺带主题）→ 订阅（含出口校验）→ Agent；随后收起，换成窗口与数据源，最后升起页脚。

import { THEMES } from "./data.js";
import { set, to, wait, EASE } from "./motion.js";
import { say } from "./headlines.js";
import {
  CARDS, closePanel, DEFAULT_THEME, dimOthers, finish, focusCard, hasPlayed, initMode, isOpen,
  loadBlocked, loadLook, openPanel, playCard, setSkin, skin,
} from "./panel.js";
import { enterTiles, leaveTiles, setFoot } from "./sources.js";
import { setNight } from "./wallpaper.js";
import { enterWindows, leaveWindows, setWindowMode } from "./windows.js";

export const CHAPTER = { hero: 0, themes: 1, plans: 2, egress: 3, agents: 4, books: 5, sources: 6, foot: 7 };
export const LAST_CHAPTER = CHAPTER.foot;
/** 各章聚焦的卡片；其余章节面板收起。 */
const FOCUS = [0, 0, 1, 1, 2];

/** 当前章，-1 表示尚未开始。 */
export let step = -1;
let direction = 1;
/** 正在自动轮换主题。 */
let touring = false;
/** 访客已手动挑选主题，进入主题章时不再自动轮播覆盖。 */
let themePinned = false;
/** 从菜单指定要放在最前的窗口。 */
let frontWindow = null;
let windowsReady = Promise.resolve();

// ---------------------------------------------------------------- 时间线
class Interrupted extends Error {}
let running = 0;
/** 停掉当前章的时间线；访客自己动手时也用它，避免自动播放抢走画面。 */
export const stopTimeline = () => (running += 1);
const runTimeline = async (scene) => {
  const id = stopTimeline();
  const at = async (ms) => {
    await wait(ms);
    if (id !== running) throw new Interrupted();
  };
  try {
    await scene(at);
  } catch (error) {
    if (!(error instanceof Interrupted)) throw error;
  }
};

const enterSources = async (at) => {
  closePanel(380);
  await at(120);
  enterTiles(direction);
};
const SCENES = [
  async (at) => {
    dimOthers(false);
    if (!isOpen()) {
      await at(650);
      await loadLook();
      openPanel();
      await at(700);
    }
    await playCard("token", 6800);
  },
  // 四套主题走一轮，回到默认即停
  async (at) => {
    openPanel();
    dimOthers(false);
    finish("token", 1400);
    for (const theme of THEMES) loadLook({ ...skin, theme: theme.id });
    await at(900);
    if (themePinned || skin.theme !== DEFAULT_THEME) return; // 访客已自选主题
    touring = true;
    for (const theme of [...THEMES.slice(1), THEMES[0]]) {
      setSkin({ theme: theme.id });
      await at(1900);
    }
    touring = false;
  },
  async (at) => {
    openPanel();
    dimOthers(true);
    await at(750);
    playCard("plan", 2400);
  },
  // 保持当前深浅色，直接显示出口国家不符的拦截状态，不等待刷新倒计时
  async (at) => {
    openPanel();
    dimOthers(true);
    finish("plan", 420);
    await loadBlocked(skin);
    await at(0);
    set("block", 1);
  },
  async (at) => {
    openPanel();
    dimOthers(true);
    await at(750);
    playCard("agent", 2800);
  },
  async (at) => {
    closePanel(380);
    await at(120);
    windowsReady = enterWindows(direction, frontWindow, at);
    frontWindow = null;
    await windowsReady;
  },
  enterSources,
  enterSources, // 页脚：数据源留在上方，不再打开面板
];

// ---------------------------------------------------------------- 换章
const leave = (from, next) => {
  if (from === CHAPTER.themes && touring) {
    touring = false;
    setSkin({ theme: DEFAULT_THEME }, "fade", 360);
  }
  if (from === CHAPTER.egress) to("block", 0, 400);
  if (from === CHAPTER.books) leaveWindows(direction);
  if (from >= CHAPTER.sources && next < CHAPTER.sources) leaveTiles(direction);
};

const topbar = document.getElementById("topbar");
const wordmark = topbar?.querySelector(".topbar__wordmark");

export const enter = (next) => {
  if (next === step) return;
  const from = step;
  const focus = FOCUS[next];
  const isHome = next === CHAPTER.hero;
  direction = next > from ? 1 : -1;
  step = next;
  stopTimeline();
  topbar?.classList.toggle("is-home", isHome);
  wordmark?.setAttribute("aria-hidden", String(isHome));
  dispatchEvent(new CustomEvent("chapter", { detail: next }));
  leave(from, next);
  // 已翻过去的卡片，以及离开时还没播完的卡片，停到最终状态
  CARDS.forEach((card, i) => {
    if (i !== focus && (focus === undefined || i < focus || hasPlayed(card))) finish(card);
  });
  if (focus !== undefined) focusCard(focus);
  say(Math.min(next, CHAPTER.sources), direction);
  setFoot(next === CHAPTER.foot);
  runTimeline(SCENES[next]);
};

/** 当前章聚焦的卡片名，面板上的刷新按钮重放它。 */
export const focusedCard = () => CARDS[FOCUS[step] ?? 0];

// ---------------------------------------------------------------- 外观
const colorQuery = matchMedia("(prefers-color-scheme: dark)");

const applyMode = (mode, { immediate = false, persist = false } = {}) => {
  const dark = mode === "dark";
  if (persist) document.documentElement.dataset.mode = mode;
  else delete document.documentElement.dataset.mode;
  document.body.classList.toggle("is-dark", dark);
  setNight(dark, { immediate });
  setWindowMode(mode);
  if (immediate) initMode(mode);
  else setSkin({ mode }, "fade", 520);
};

/** 启动时按系统深浅色就位，并持续监听系统外观切换。 */
export const setupAppearance = () => {
  applyMode(colorQuery.matches ? "dark" : "light", { immediate: true });
  colorQuery.addEventListener("change", (event) => {
    applyMode(event.matches ? "dark" : "light");
  });
};

export const chooseTheme = (id) => {
  touring = false;
  themePinned = true;
  if (step === CHAPTER.themes) stopTimeline(); // 不让自动轮换盖过访客的选择
  setSkin({ theme: id });
  if (step < CHAPTER.books && !isOpen()) openPanel();
};
export const toggleMode = () => {
  applyMode(skin.mode === "light" ? "dark" : "light", { persist: true });
};

// ---------------------------------------------------------------- 窗口
/** 预定账目一章最前面的窗口，须在进章之前调用。 */
export const reserveWindow = (id) => (frontWindow = id);
/** 三个窗口全部到位；中途离开则返回 false。 */
export const windowsSettled = () => windowsReady.then(() => true, () => false);
