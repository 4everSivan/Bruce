// 面板与主题按钮上的操作。

import { CHAPTER, chooseTheme, focusedCard, reserveWindow, step, stopTimeline, toggleMode, windowsSettled } from "./chapters.js";
import { THEMES } from "./data.js";
import { wait } from "./motion.js";
import { closePanel, isOpen, markTheme, panel, replay } from "./panel.js";
import { goTo } from "./scroll.js";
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
  document.getElementById("brand")?.addEventListener("click", () => goTo(CHAPTER.hero));
  const themes = document.getElementById("themes");
  themes.replaceChildren(...THEMES.map(({ id, name }) => {
    const button = document.createElement("button");
    button.dataset.theme = id;
    button.textContent = name;
    button.addEventListener("click", () => chooseTheme(id));
    return button;
  }));
  markTheme();
  panel.addEventListener("click", (event) => ACTIONS[event.target.closest("[data-do]")?.dataset.do]?.());
  addEventListener("pointerdown", (event) => {
    if (step >= CHAPTER.books && isOpen() && !event.target.closest("#panel")) closePanel();
  });
};
