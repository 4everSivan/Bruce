// 看板面板：把应用渲染图画在画布上。顶栏与底栏固定，中间滚动，与应用一致。
//
// 画面切成 Token、订阅、Agent 三张卡片，各走各的时间线，只有当前聚焦的那张会变。
// 默认外观有逐帧画面；其余七种外观只有首末两帧，播放时淡接，时长也相应缩短。

import { manifest, THEMES } from "./data.js";
import { clamp, EASE, isMoving, mix, onFrame, repaint, set, to, V } from "./motion.js";

export const CARDS = ["token", "plan", "agent"];
export const DEFAULT_THEME = THEMES[0].id;
export const panel = document.getElementById("panel");
const canvas = document.getElementById("canvas");
const ctx = canvas.getContext("2d");

const WIDTH = 380;
/** 悬浮玻璃胶囊顶栏占位由 --bar 提供，面板距顶栏 12px，底部留 48px。 */
const reservedOf = () => (parseFloat(getComputedStyle(document.documentElement).getPropertyValue("--bar")) || 64) + 12 + 48;
/** 窄桌面下全页最小左右边距，保证数据源图标墙与页脚底栏单行宽裕不拥挤。 */
const MIN_MARGIN = 108;
/** 宽屏下整页内容的最大视觉宽度，面板随右缘向版心收拢，避免与标题距离过远。 */
const MAX_STAGE = 1140;

/** 当前外观。默认跟随系统深浅色，可手动切换。 */
export let skin = { theme: DEFAULT_THEME, mode: "light" };
export const initMode = (mode) => {
  skin = { ...skin, mode };
};
let previous = null;
let height = 700;
let dpr = 1;

const isFull = ({ theme, mode }) => theme === DEFAULT_THEME && mode === "light";
const lastOf = (card) => (card === "plan" ? manifest.quota : manifest.usage).length - 1;

// ---------------------------------------------------------------- 图片
const images = new Map();
const load = (name) => {
  if (!images.has(name)) {
    const image = new Image();
    image.src = `assets/panel/${name}.webp`;
    // 单张失败时沿用相邻画面，见 nearest
    image.ready = image.decode().then(() => (image.ok = true), () => (image.ok = false));
    images.set(name, image);
  }
  return images.get(name);
};
const frameName = (card, look, index) => `${card}-${look.theme}-${look.mode}-${String(index).padStart(2, "0")}`;
const extraName = (kind, look) => `${kind}-${look.theme}-${look.mode}`;
const extra = (kind, look) => {
  const image = load(extraName(kind, look));
  return image.ok ? image : null;
};

const framesOf = (card, look) => (isFull(look) ? Array.from({ length: lastOf(card) + 1 }, (_, i) => i) : [0, lastOf(card)]);
export const loadCard = (card, look = skin) => Promise.all(framesOf(card, look).map((i) => load(frameName(card, look, i)).ready));
/** 换外观前要就绪的画面：当前帧与末帧；若正处于出口拦截态则一并预载拦截与告警画面。 */
export const loadLook = (look = skin) => Promise.all([
  ...CARDS.flatMap((card) => {
    const indexes = isFull(look) ? [Math.round(V[card]), lastOf(card)] : framesOf(card, look);
    return indexes.map((i) => load(frameName(card, look, i)).ready);
  }),
  ...(V.block > 0 ? ["blocked", "alarm"].map((kind) => load(extraName(kind, look)).ready) : []),
]);
export const loadBlocked = (look) => Promise.all(["blocked", "alarm"].map((kind) => load(extraName(kind, look)).ready));

/** 画面未就绪时用最近的已就绪画面，不留白。 */
const nearest = (card, look, index) => {
  for (let distance = 0; distance <= lastOf(card); distance += 1) {
    for (const i of [index - distance, index + distance]) {
      const image = images.get(frameName(card, look, i));
      if (image?.ok) return image;
    }
  }
  return null;
};

// ---------------------------------------------------------------- 版面
/** 出口拦截时订阅卡片变高，其下整体下移；extraHeight 为当前多出的高度。 */
const layoutOf = (look) => {
  const base = manifest.skins[look.theme];
  const extraHeight = base.grow * (look.block ?? V.block);
  const [token, plan, agent] = base.cards;
  return {
    ...base, extraHeight, height: base.height + extraHeight,
    cards: [token, [plan[0], plan[1] + extraHeight], [agent[0] + extraHeight, agent[1] + extraHeight]],
  };
};
/** 首尾两张卡片贴住上下边，中间一张居中。 */
const scrollOf = (layout) => {
  const max = Math.max(0, layout.height - height);
  const [top, bottom] = layout.cards[1];
  const middle = clamp((top + bottom) / 2 - (layout.head + height - layout.foot) / 2, 0, max);
  const stops = [0, middle, max];
  const index = Math.min(1, Math.floor(V.focus));
  return mix(stops[index], stops[index + 1], V.focus - index);
};
/** 切口对齐到设备像素，否则拼接处会透出细线。 */
const snap = (value) => Math.round(value * dpr) / dpr;

// ---------------------------------------------------------------- 绘制
const withAlpha = (alpha, draw) => {
  const before = ctx.globalAlpha;
  ctx.globalAlpha = before * alpha;
  draw();
  ctx.globalAlpha = before;
};

const paintCard = (card, look, top, tall) => {
  const position = V[card];
  const last = lastOf(card);
  const index = isFull(look) ? Math.floor(position) : 0;
  const next = isFull(look) ? Math.min(index + 1, last) : last;
  const blend = isFull(look) ? clamp((position - index - 0.45) / 0.55) : position / last;
  const base = nearest(card, look, blend === 1 ? next : index);
  const upper = blend > 0 && blend < 1 ? nearest(card, look, next) : null;
  if (base) ctx.drawImage(base, 0, top, WIDTH, tall);
  if (upper && upper !== base) withAlpha(blend, () => ctx.drawImage(upper, 0, top, WIDTH, tall));
};

const paintLook = (look) => {
  if (look.shot) {
    ctx.drawImage(look.shot, 0, 0, WIDTH, height);
    return;
  }
  const layout = layoutOf(look);
  const scroll = scrollOf(layout);
  const block = look.block ?? V.block;
  const tone = layout.tone[look.mode];

  ctx.save();
  ctx.beginPath();
  ctx.rect(0, layout.head, WIDTH, height - layout.head - layout.foot);
  ctx.clip();
  ctx.fillStyle = `rgb(${tone})`;
  ctx.fillRect(0, 0, WIDTH, height);
  CARDS.forEach((card, k) => {
    const shift = k === 2 ? layout.extraHeight : 0;
    const growth = k === 1 ? layout.extraHeight : 0;
    const top = snap(layout.cuts[k] + shift - scroll);
    const tall = snap(layout.cuts[k + 1] + shift - scroll) - top;
    if (top > height || top + tall + growth < 0) return;
    paintCard(card, look, top, tall);
    const blocked = k === 1 && block > 0 ? extra("blocked", look) : null;
    if (blocked) withAlpha(block, () => ctx.drawImage(blocked, 0, 0, WIDTH * 2, (tall + growth) * 2, 0, top, WIDTH, tall + growth));
    // 未聚焦的卡片整张压暗，换焦点时整张渐变
    const veil = V.dim * 0.62 * clamp(Math.abs(V.focus - k));
    if (veil > 0.004) {
      ctx.fillStyle = `rgba(${tone},${veil})`;
      ctx.fillRect(0, top, WIDTH, tall + growth);
    }
  });
  ctx.restore();

  const header = nearest("token", look, lastOf("token"));
  const footer = nearest("agent", look, lastOf("agent"));
  const alarm = block > 0 ? extra("alarm", look) : null;
  if (header) ctx.drawImage(header, 0, 0, WIDTH * 2, layout.head * 2, 0, 0, WIDTH, layout.head);
  if (alarm) withAlpha(block, () => ctx.drawImage(alarm, 0, 0, WIDTH * 2, layout.head * 2, 0, 0, WIDTH, layout.head));
  if (footer) ctx.drawImage(footer, 0, footer.naturalHeight - layout.foot * 2, WIDTH * 2, layout.foot * 2, 0, height - layout.foot, WIDTH, layout.foot);
};

/** 换主题：新外观自上而下展开，边缘带一道投影。 */
const paintWipe = () => {
  const edge = V.wipe * height;
  paintLook(previous);
  ctx.save();
  ctx.beginPath();
  ctx.rect(0, 0, WIDTH, edge);
  ctx.clip();
  ctx.clearRect(0, 0, WIDTH, edge);
  paintLook(skin);
  ctx.restore();
  const shade = ctx.createLinearGradient(0, edge, 0, edge + 26);
  shade.addColorStop(0, "rgba(0, 0, 0, 0.2)");
  shade.addColorStop(1, "rgba(0, 0, 0, 0)");
  ctx.fillStyle = shade;
  ctx.fillRect(0, edge, WIDTH, 26);
};

const paint = () => {
  panel.style.visibility = V.open > 0 ? "visible" : "hidden";
  panel.style.height = `${mix(20, height, V.open)}px`;
  panel.style.opacity = clamp(V.open * 5);
  if (V.open <= 0) return;
  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  ctx.clearRect(0, 0, WIDTH, height);
  ctx.globalAlpha = 1;
  if (previous && V.wipe < 1) {
    paintWipe();
  } else if (previous && V.fade < 1) {
    paintLook(previous);
    withAlpha(V.fade, () => paintLook(skin));
  } else {
    previous = null;
    paintLook(skin);
  }
};
onFrame(paint);

// ---------------------------------------------------------------- 外观
const themeButtons = document.getElementById("themes");
export const markTheme = () => {
  for (const button of themeButtons.children) button.setAttribute("aria-pressed", String(button.dataset.theme === skin.theme));
};

const snapshot = () => {
  const shot = Object.assign(document.createElement("canvas"), { width: canvas.width, height: canvas.height });
  shot.getContext("2d").drawImage(canvas, 0, 0);
  return { shot };
};

/** 换主题走 wipe，换深浅色走 fade。前一次还没换完时，以当前画面为底继续。 */
export const setSkin = async (change, how = "wipe", ms = 620) => {
  const next = { ...skin, ...change };
  if (next.theme === skin.theme && next.mode === skin.mode) return;
  previous = previous ? snapshot() : { ...skin, block: V.block };
  skin = next;
  panel.dataset.theme = next.theme;
  markTheme();
  set("wipe", 1);
  set("fade", 1);
  set(how, 0);
  await loadLook(next);
  if (skin !== next) return;
  for (const card of CARDS) {
    // 只有首末两帧的外观撑不起几秒的播放，正在播放的卡片直接收尾
    if (isMoving(card) && !isFull(next)) finish(card, 700);
    if (V[card] !== lastOf(card)) loadCard(card, next);
  }
  await to(how, 1, ms, EASE.inOut);
};

// ---------------------------------------------------------------- 开合与播放
let opened = false;
export const isOpen = () => opened;
export const openPanel = () => {
  opened = true;
  return to("open", 1, 340);
};
export const closePanel = (ms = 190) => {
  opened = false;
  return to("open", 0, ms, EASE.inOut);
};
/** 面板收着时直接就位，打开着才滚动。 */
export const focusCard = (index) => {
  if (V.open === 0) set("focus", index);
  else if (V.focus !== index) to("focus", index, 900, EASE.inOut);
};
export const dimOthers = (on) => to("dim", on ? 1 : 0, 500);

const played = new Set();
const pace = (ms) => (isFull(skin) ? ms : Math.min(ms, 900));
/** 每张卡片轮到时播放一次，播完停在最终状态。 */
export const playCard = async (card, ms) => {
  if (played.has(card)) return;
  played.add(card);
  await loadCard(card);
  await to(card, lastOf(card), pace(ms), EASE.line);
};
export const finish = (card, ms = 420) => {
  played.add(card);
  if (V[card] === lastOf(card)) return;
  if (V.open > 0) to(card, lastOf(card), ms);
  else set(card, lastOf(card));
};
export const hasPlayed = (card) => played.has(card);

export const replay = async (card) => {
  await loadCard(card);
  played.add(card);
  await to(card, 0, 420, EASE.inOut);
  await to(card, lastOf(card), pace(card === "token" ? 5200 : 2600), EASE.line);
};

/** 同步全页对称左右边距与面板水平位置，可在清单就绪前立即调用。 */
export const syncMargin = () => {
  const viewWidth = document.documentElement.clientWidth;
  const margin = Math.max(MIN_MARGIN, (viewWidth - MAX_STAGE) / 2);
  const left = clamp(Math.round(viewWidth - margin - WIDTH), 8, innerWidth - WIDTH - 8);
  panel.style.left = `${left}px`;
  document.documentElement.style.setProperty("--m", `${viewWidth - left - WIDTH}px`);
};

/** 按稳定舞台宽度计算全页左右对称边距与面板尺寸。 */
export const place = () => {
  dpr = Math.min(2, devicePixelRatio || 1);
  syncMargin();
  const shortest = Math.min(...Object.values(manifest.skins).map((item) => item.height));
  height = Math.min(shortest, Math.max(420, innerHeight - reservedOf()));
  canvas.width = WIDTH * dpr;
  canvas.height = height * dpr;
  canvas.style.height = `${height}px`;
  repaint();
};
