// 数据源一章的两面图标墙，以及从底边升起的页脚。

import { AGENTS, PLANS } from "./data.js";
import { animate, clamp } from "./motion.js";

const barHeight = () => parseFloat(getComputedStyle(document.documentElement).getPropertyValue("--bar")) || 64;
const section = document.getElementById("sources");
const foot = document.getElementById("foot");
const LISTS = { agents: AGENTS, plans: PLANS };
let walls = [];
let shown = false;

const tileOf = ({ name, icon, image, glyph, color, padded, multicolor }) => {
  const item = document.createElement("li");
  const tile = document.createElement("span");
  const picture = document.createElement("img");
  tile.className = ["tile", image && "tile--full", padded && "tile--padded", multicolor && "tile--color"].filter(Boolean).join(" ");
  if (color) tile.style.background = color;
  picture.src = icon ? `assets/provider-icons/${icon}.svg` : `assets/agent-icons/${image ? `${image}.png` : `${glyph}.svg`}`;
  picture.alt = "";
  tile.append(picture);
  item.append(tile, name);
  item.style.opacity = 0;
  return item;
};

export const setupSources = () => {
  walls = [...section.querySelectorAll(".tiles")].map((list) => {
    list.replaceChildren(...LISTS[list.dataset.tiles].map(tileOf));
    return [...list.children];
  });
};

/** 数据源与页脚两章共用同一面图标墙，来回翻时不重播。 */
export const enterTiles = (direction) => {
  if (shown) return;
  shown = true;
  for (const items of walls) {
    items.forEach((item, i) => animate(
      item, [{ opacity: 0, transform: `translateY(${30 * direction}px) scale(0.72)` }, { opacity: 1, transform: "none" }],
      640, { delay: i * 34, easing: "cubic-bezier(0.2, 1.15, 0.4, 1)" },
    ));
  }
};
export const leaveTiles = (direction) => {
  shown = false;
  for (const item of walls.flat()) {
    const { opacity, transform } = getComputedStyle(item);
    animate(item, [{ opacity, transform }, { opacity: 0, transform: `translateY(${-24 * direction}px)` }], 240, { easing: "ease-in" });
  }
};

/** 页脚升起时，图标墙整组移到剩余空间的正中；窗口太矮才略微缩小。 */
export const setFoot = (up) => {
  const groups = [...section.children];
  if (up && !foot.classList.contains("is-up")) {
    [...foot.children].forEach((part, i) => animate(part, [{ opacity: 0, transform: "translateY(26px)" }, { opacity: 1, transform: "none" }], 760, { delay: 140 + i * 90 }));
  }
  foot.classList.toggle("is-up", up);
  if (!up) {
    for (const element of [section, ...groups]) element.style.transform = "";
    return;
  }
  const bar = barHeight();
  const room = innerHeight - foot.offsetHeight - bar;
  const tallest = Math.max(...groups.map((group) => group.offsetHeight));
  section.style.transform = `translateY(${bar + room / 2 - (section.offsetTop + section.offsetHeight / 2)}px)`;
  for (const group of groups) group.style.transform = `scale(${clamp((room - 56) / tallest)})`;
};
