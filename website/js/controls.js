// 面板、状态项与主题名上的操作。

import { CHAPTER, chooseTheme, focusedCard, reserveWindow, step, stopTimeline, toggleMode, windowsSettled } from "./chapters.js";
import { THEMES } from "./data.js";
import { wait } from "./motion.js";
import { closePanel, isOpen, markTheme, openPanel, panel, replay } from "./panel.js";
import { goTo } from "./scroll.js";
import { status } from "./statusbar.js";
import { showWindow } from "./windows.js";

/** 前往账目一章并把指定窗口放到最前。 */
export const openWindow = async (id) => {
  if (step !== CHAPTER.books) reserveWindow(id);
  goTo(CHAPTER.books);
  await wait(140);
  if (await windowsSettled()) showWindow(id);
};

const ACTIONS = {
  refresh: () => {
    stopTimeline();
    replay(focusedCard());
  },
  mode: toggleMode,
  settings: () => openWindow("usage"),
  close: () => {
    stopTimeline();
    closePanel();
  },
};

export const setupControls = () => {
  const themes = document.getElementById("themes");
  themes.replaceChildren(...THEMES.map(({ id, name }) => {
    const button = document.createElement("button");
    button.dataset.theme = id;
    button.textContent = name;
    button.addEventListener("click", () => chooseTheme(id));
    return button;
  }));
  markTheme();
  status.addEventListener("click", () => {
    stopTimeline();
    if (isOpen()) closePanel();
    else openPanel();
  });
  panel.addEventListener("click", (event) => ACTIONS[event.target.closest("[data-do]")?.dataset.do]?.());
  // 账目及以后各章面板本应收起；手动打开后，点外面即收起
  addEventListener("pointerdown", (event) => {
    if (step >= CHAPTER.books && isOpen() && !event.target.closest("#panel, #status, .menu, #menus")) closePanel();
  });
};
