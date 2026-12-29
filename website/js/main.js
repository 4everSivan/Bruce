// 入口：先读素材清单，再依次就位菜单、面板与章节。

import { step, CHAPTER } from "./chapters.js";
import { setupControls } from "./controls.js";
import { loadManifest } from "./data.js";
import { isMenuOpen, setupMenus } from "./menu.js";
import { CARDS, DEFAULT_THEME, loadBlocked, loadCard, loadLook, place } from "./panel.js";
import { setupScroll } from "./scroll.js";
import { setFoot, setupSources } from "./sources.js";
import { startWallpaper } from "./wallpaper.js";
import { setupWindows } from "./windows.js";

/** 先取当前要播放的画面，再预取出口校验一章的夜间画面，避免翻到时才等待。 */
const preload = async () => {
  for (const card of CARDS) await loadCard(card);
  const night = { theme: DEFAULT_THEME, mode: "dark" };
  await loadLook(night);
  loadBlocked(night);
};

const start = async () => {
  await loadManifest();
  startWallpaper();
  setupMenus();
  setupControls();
  setupSources();
  setupWindows();
  place();
  setupScroll(isMenuOpen);
  addEventListener("resize", () => {
    place();
    if (step === CHAPTER.foot) setFoot(true);
  });
  await preload();
};

start().catch((error) => {
  // 启动失败时改用纵向排开的版式，文案与下载仍可用
  console.error(error);
  document.head.append(Object.assign(document.createElement("link"), { rel: "stylesheet", href: "css/plain.css" }));
});
