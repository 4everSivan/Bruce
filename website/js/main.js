// 入口：先同步系统深浅色与顶栏/边距，再读素材清单并依次就位面板与章节。

import { step, CHAPTER, setupAppearance } from "./chapters.js";
import { setupControls } from "./controls.js";
import { loadManifest } from "./data.js";
import { isMenuOpen, setupMenus } from "./menu.js";
import { CARDS, loadBlocked, loadCard, loadLook, place, skin, syncMargin } from "./panel.js";
import { setupScroll } from "./scroll.js";
import { setFoot, setupSources } from "./sources.js";
import { startWallpaper } from "./wallpaper.js";
import { preloadWindows, setupWindows } from "./windows.js";

/** 先取当前外观要播放的画面与出口拦截态，再后台预取另一套深浅色外观，切系统深浅色时不卡顿。 */
const preload = async () => {
  for (const card of CARDS) await loadCard(card);
  await loadBlocked(skin);
  const opposite = { theme: skin.theme, mode: skin.mode === "light" ? "dark" : "light" };
  await loadLook(opposite);
  loadBlocked(opposite);
  preloadWindows(opposite.mode);
};

const start = async () => {
  setupAppearance();
  syncMargin();
  startWallpaper();
  setupMenus();
  setupControls();
  setupSources();
  setupWindows();
  await loadManifest();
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
