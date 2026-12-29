// 菜单栏右侧的 Bruce 状态项与时钟。
// 用量、费用与时钟跟随 Token 卡片播放，余量与配额环跟随订阅卡片播放。

import { manifest } from "./data.js";
import { mix, onFrame, V } from "./motion.js";

const byId = (id) => document.getElementById(id);
export const status = byId("status");
const arc = byId("arc");
const satellite = byId("satellite");
const metric = byId("metric");
const clock = byId("clock");

const FONT = "600 12.5px 'SF Mono', ui-monospace, Menlo, monospace";
const ruler = document.createElement("canvas").getContext("2d");
/** 宽度按 4px 取整，数字逐帧变化时状态项不会来回抖动。 */
const widthOf = (text) => {
  ruler.font = FONT;
  return Math.max(64, Math.ceil((25 + ruler.measureText(text).width + 8) / 4) * 4);
};
const textAt = (usage, quota) => [manifest.quota[quota][0], ...manifest.usage[usage]].join(" / ");
/** 播放到末尾时的宽度：面板按它居中，播放过程中不移动。 */
export const settledWidth = () => widthOf(textAt(manifest.usage.length - 1, manifest.quota.length - 1));

/** 余量充足、偏低、告急三档颜色，各含浅色与夜间两种。 */
const COLORS = { good: ["#15803d", "#30d158"], low: ["#d97706", "#ffb800"], critical: ["#dc2626", "#ff453a"] };
const colorOf = (ratio) => (ratio > 0.5 ? COLORS.good : ratio >= 0.2 ? COLORS.low : COLORS.critical);

const paintGauge = () => {
  const night = Number(document.body.classList.contains("is-dark"));
  const { quota, blockedRatio } = manifest;
  const [before, after] = [quota[Math.floor(V.plan)][1], quota[Math.ceil(V.plan)][1]];
  const ratio = mix(mix(before, after, V.plan % 1), blockedRatio, V.block);
  const spinning = V.spin % 1 > 0;
  const color = colorOf(ratio)[night];
  const angle = ((spinning ? V.spin : ratio) * 360 - 90) * (Math.PI / 180);
  arc.style.display = spinning ? "none" : "";
  arc.setAttribute("stroke", color);
  arc.setAttribute("stroke-dasharray", `${ratio * 100} 100`);
  satellite.setAttribute("transform", `translate(${13 + 6.4 * Math.cos(angle)} ${11 + 6.4 * Math.sin(angle)})`);
  satellite.firstElementChild.setAttribute("fill", spinning ? COLORS.good[night] : color);
};

let shown = "";
const paintMetric = () => {
  const text = textAt(Math.round(V.token), Math.round(V.plan));
  if (text === shown) return;
  shown = text;
  metric.innerHTML = text.replaceAll(" / ", "<em> / </em>");
  status.style.width = `${widthOf(text)}px`;
};

const minutesOf = (time) => {
  const [hour, minute] = time.split(":").map(Number);
  return hour * 60 + minute;
};
const paintClock = () => {
  const [first, second] = manifest.clocks.map(minutesOf);
  const minutes = Math.round(first + V.token * (second - first));
  const day = new Date(`${manifest.date}T00:00:00`);
  const time = [Math.floor(minutes / 60), minutes % 60].map((n) => String(n).padStart(2, "0")).join(":");
  const text = `${day.getMonth() + 1}月${day.getDate()}日 周${"日一二三四五六"[day.getDay()]}  ${time}`;
  if (clock.textContent !== text) clock.textContent = text;
};

onFrame(() => {
  paintMetric();
  paintGauge();
  paintClock();
});
