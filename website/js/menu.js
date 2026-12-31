// 悬浮玻璃胶囊顶栏的导航菜单：左品牌回首页，中四项导航（看板 / 账目 / 数据源 / 更多），支持悬停切换与键盘导航。

import { CHAPTER, chooseTheme, step, toggleMode } from "./chapters.js";
import { openWindow } from "./controls.js";
import { REPO, THEMES } from "./data.js";
import { wait } from "./motion.js";
import { skin } from "./panel.js";
import { goTo } from "./scroll.js";

const SEPARATOR = null;
const link = (label, href) => ({ label, href });
const action = (label, run) => ({ label, run });
const choice = (label, run, isOn) => ({ label, run, isOn });

const NAVS = [
  {
    title: "看板", chapters: [0, 1, 2, 3, 4], items: [
      action("Token 用量", () => goTo(CHAPTER.themes)),
      action("订阅用量", () => goTo(CHAPTER.plans)),
      action("出口保护", () => goTo(CHAPTER.egress)),
      action("Agent 用量", () => goTo(CHAPTER.agents)),
      SEPARATOR,
      ...THEMES.map(({ id, name }) => choice(name, () => chooseTheme(id), () => skin.theme === id)),
      SEPARATOR,
      choice("深色外观", toggleMode, () => skin.mode === "dark"),
    ],
  },
  {
    title: "账目", chapters: [5], items: [
      action("模型用量", () => openWindow("usage")),
      action("月度账单", () => openWindow("billing")),
      action("请求日志", () => openWindow("log")),
    ],
  },
  { title: "数据源", chapters: [6, 7], run: () => goTo(CHAPTER.sources) },
  {
    title: "更多", chapters: [], items: [
      link("更新日志", `${REPO}/blob/main/CHANGELOG.md`),
      link("历史版本", `${REPO}/releases`),
      link("源码", REPO),
      SEPARATOR,
      link("sivan", "https://4eversivan.github.io/"),
      link("LINUX DO", "https://linux.do/"),
    ],
  },
];

const CARET = '<svg class="nav-item__caret" viewBox="0 0 12 12" fill="none" aria-hidden="true"><path d="M2.5 4.5 6 8l3.5-3.5" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/></svg>';

const bar = document.getElementById("menus");
/** 展开中的菜单：{ index, element, title }。 */
let open = null;
export const isMenuOpen = () => open !== null;

const rows = () => [...open.element.querySelectorAll("a, button")];
const highlight = (row) => {
  for (const item of rows()) item.classList.toggle("is-hot", item === row);
  row?.focus({ preventScroll: true });
};

const shut = ({ fade = true } = {}) => {
  if (!open) return;
  const { element, title } = open;
  open = null;
  title.setAttribute("aria-expanded", "false");
  if (!fade) {
    element.remove();
    return;
  }
  element.style.pointerEvents = "none";
  element.animate([{ opacity: 1 }, { opacity: 0 }], { duration: 150, fill: "forwards" }).onfinish = () => element.remove();
};

/** 选中时闪一下再收起。 */
const choose = async (row, { href, run }) => {
  row.parentElement.style.pointerEvents = "none";
  row.classList.remove("is-hot");
  await wait(55);
  row.classList.add("is-hot");
  await wait(65);
  shut();
  if (href) window.open(href, "_blank", "noopener");
  else run();
};

const rowOf = (item) => {
  if (item === SEPARATOR) return document.createElement("hr");
  const row = document.createElement(item.href ? "a" : "button");
  row.setAttribute("role", item.isOn ? "menuitemradio" : "menuitem");
  row.tabIndex = -1;
  row.textContent = item.label;
  if (item.href) row.href = item.href;
  if (item.isOn) row.setAttribute("aria-checked", String(item.isOn()));
  row.addEventListener("pointerenter", () => open && highlight(row));
  row.addEventListener("pointerleave", () => open && highlight(null));
  row.addEventListener("click", (event) => {
    event.preventDefault();
    choose(row, item);
  });
  return row;
};

const show = (index) => {
  const nav = NAVS[index];
  if (!nav.items) return;
  if (open?.index === index) return;
  const switching = open !== null;
  shut({ fade: false });
  const title = bar.children[index];
  const element = document.createElement("div");
  element.className = "menu";
  element.setAttribute("role", "menu");
  element.style.left = `${Math.round(title.getBoundingClientRect().left)}px`;
  element.append(...nav.items.map(rowOf));
  document.body.append(element);
  title.setAttribute("aria-expanded", "true");
  open = { index, element, title };
  if (!switching) element.animate([{ opacity: 0, transform: "translateY(-6px)" }, { opacity: 1, transform: "none" }], { duration: 150, easing: "ease-out" });
};

const nextMenuIndex = (from, delta) => {
  for (let offset = 1; offset <= NAVS.length; offset += 1) {
    const candidate = (from + delta * offset + NAVS.length) % NAVS.length;
    if (NAVS[candidate].items) return candidate;
  }
  return from;
};

const buttonOf = (nav, index) => {
  const button = document.createElement("button");
  button.type = "button";
  button.className = "nav-item";
  button.dataset.menu = index;
  if (nav.items) {
    button.setAttribute("aria-haspopup", "menu");
    button.setAttribute("aria-expanded", "false");
    button.innerHTML = `<span>${nav.title}</span>${CARET}`;
  } else {
    button.textContent = nav.title;
  }
  return button;
};

const markActive = (current) => {
  [...bar.children].forEach((button, i) => {
    button.classList.toggle("is-active", NAVS[i].chapters.includes(current));
  });
};

const onKey = (event) => {
  if (!open) return;
  const list = rows();
  const index = list.findIndex((row) => row.classList.contains("is-hot"));
  const moves = {
    ArrowDown: () => highlight(list[(index + 1) % list.length]),
    ArrowUp: () => highlight(list.at(index <= 0 ? -1 : index - 1)),
    ArrowRight: () => show(nextMenuIndex(open.index, 1)),
    ArrowLeft: () => show(nextMenuIndex(open.index, -1)),
    Escape: () => {
      const { title } = open;
      shut();
      title.focus();
    },
  };
  if (!(event.key in moves)) return;
  event.preventDefault();
  moves[event.key]();
};

export const setupMenus = () => {
  bar.replaceChildren(...NAVS.map(buttonOf));
  markActive(step);
  document.getElementById("brand")?.addEventListener("click", () => {
    shut();
    goTo(CHAPTER.hero);
  });
  const titleAt = (event) => event.target.closest("[data-menu]");
  bar.addEventListener("click", (event) => {
    const title = titleAt(event);
    if (!title) return;
    const index = Number(title.dataset.menu);
    const nav = NAVS[index];
    if (nav.run) {
      shut();
      nav.run();
      return;
    }
    if (open?.index === index) {
      shut();
    } else {
      show(index);
      if (event.detail === 0) highlight(rows()[0]);
    }
  });
  bar.addEventListener("pointerover", (event) => {
    const title = titleAt(event);
    if (!title || !open) return;
    const index = Number(title.dataset.menu);
    if (NAVS[index].items) show(index);
    else shut({ fade: false });
  });
  addEventListener("pointerdown", (event) => event.target.closest(".menu, #menus") || shut());
  addEventListener("keydown", onKey);
  addEventListener("blur", () => shut());
  addEventListener("chapter", ({ detail }) => markActive(detail));
};
