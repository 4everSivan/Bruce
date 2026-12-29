// 菜单栏左侧的下拉菜单。点按展开、按住拖选、悬停切换与键盘操作都与系统菜单一致。

import { CHAPTER, chooseTheme, toggleMode } from "./chapters.js";
import { openWindow } from "./controls.js";
import { REPO, THEMES } from "./data.js";
import { wait } from "./motion.js";
import { skin } from "./panel.js";
import { goTo } from "./scroll.js";

const SEPARATOR = null;
const link = (label, href) => ({ label, href });
const action = (label, run) => ({ label, run });
const choice = (label, run, isOn) => ({ label, run, isOn });

const MENUS = [
  { logo: true, items: [link("sivan", "https://4eversivan.github.io/"), link("LINUX DO", "https://linux.do/")] },
  {
    title: "Bruce", app: true, items: [
      action("回到开头", () => goTo(CHAPTER.hero)),
      SEPARATOR,
      link("更新日志", `${REPO}/blob/main/CHANGELOG.md`),
      link("历史版本", `${REPO}/releases`),
      link("源码", REPO),
    ],
  },
  {
    title: "看板", items: [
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
    title: "账目", items: [
      action("模型用量", () => openWindow("usage")),
      action("月度账单", () => openWindow("billing")),
      action("请求日志", () => openWindow("log")),
    ],
  },
  { title: "数据源", items: [action("本地会话", () => goTo(CHAPTER.sources)), action("云端订阅", () => goTo(CHAPTER.sources))] },
  { title: "下载", items: [link("macOS 版", document.querySelector(".download").href), SEPARATOR, link("历史版本", `${REPO}/releases`)] },
];

const bar = document.getElementById("menus");
/** 展开中的菜单：{ index, element, title, dragging }。 */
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
  element.animate([{ opacity: 1 }, { opacity: 0 }], { duration: 180, fill: "forwards" }).onfinish = () => element.remove();
};

/** 选中时闪一下再收起。 */
const choose = async (row, { href, run }) => {
  row.parentElement.style.pointerEvents = "none";
  row.classList.remove("is-hot");
  await wait(70);
  row.classList.add("is-hot");
  await wait(80);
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
  // 从标题按住拖到这一项再松手
  row.addEventListener("pointerup", () => open?.dragging && choose(row, item));
  return row;
};

const show = (index) => {
  if (open?.index === index) return;
  const switching = open !== null;
  shut({ fade: false });
  const title = bar.children[index];
  const element = document.createElement("div");
  element.className = "menu";
  element.setAttribute("role", "menu");
  element.style.left = `${title.getBoundingClientRect().left}px`;
  element.append(...MENUS[index].items.map(rowOf));
  document.body.append(element);
  title.setAttribute("aria-expanded", "true");
  open = { index, element, title, dragging: false };
  if (!switching) element.animate([{ opacity: 0, transform: "translateY(-5px)" }, { opacity: 1, transform: "none" }], { duration: 130, easing: "ease-out" });
};

const titleOf = ({ title, logo, app }, index) => {
  const button = document.createElement("button");
  button.className = ["title", app && "title--app", logo && "title--logo"].filter(Boolean).join(" ");
  button.dataset.menu = index;
  button.setAttribute("aria-haspopup", "menu");
  button.setAttribute("aria-expanded", "false");
  if (logo) {
    button.setAttribute("aria-label", "作者");
    button.append(Object.assign(new Image(), { src: "assets/bruce-icon.png", alt: "" }));
  } else {
    button.textContent = title;
  }
  return button;
};

const onKey = (event) => {
  if (!open) return;
  const list = rows();
  const index = list.findIndex((row) => row.classList.contains("is-hot"));
  const moves = {
    ArrowDown: () => highlight(list[(index + 1) % list.length]),
    ArrowUp: () => highlight(list.at(index <= 0 ? -1 : index - 1)),
    ArrowRight: () => show((open.index + 1) % MENUS.length),
    ArrowLeft: () => show((open.index + MENUS.length - 1) % MENUS.length),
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
  bar.replaceChildren(...MENUS.map(titleOf));
  const titleAt = (event) => event.target.closest("[data-menu]");
  bar.addEventListener("pointerdown", (event) => {
    const title = titleAt(event);
    if (!title || event.button) return;
    event.preventDefault();
    if (open?.title === title) {
      shut();
      return;
    }
    show(Number(title.dataset.menu));
    // 按住超过 260ms 视为拖选，松手即选中；短按则保持展开
    const mine = open;
    const hold = setTimeout(() => (mine.dragging = true), 260);
    addEventListener("pointerup", () => {
      clearTimeout(hold);
      setTimeout(() => open && (open.dragging = false));
    }, { once: true });
  });
  bar.addEventListener("pointerover", (event) => {
    const title = titleAt(event);
    if (!title || !open) return;
    const { dragging } = open;
    show(Number(title.dataset.menu));
    open.dragging = dragging;
  });
  // 键盘触发的点击没有指针事件，detail 为 0
  bar.addEventListener("click", (event) => {
    const title = titleAt(event);
    if (!title || event.detail !== 0) return;
    show(Number(title.dataset.menu));
    highlight(rows()[0]);
  });
  addEventListener("pointerdown", (event) => event.target.closest(".menu, #menus") || shut());
  addEventListener("keydown", onKey);
  addEventListener("blur", () => shut());
};
