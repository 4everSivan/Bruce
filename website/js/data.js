// 页面使用的固定名录，以及素材清单的读取入口。
// 状态项文本、额度、卡片坐标等随画面变化的数字一律取自 assets/panel/manifest.json，不在这里另抄。

export const REPO = "https://github.com/4everSivan/Bruce";

/** 看板的四套主题；第一套是应用默认主题，也是唯一带逐帧画面的一套（浅色）。 */
export const THEMES = [
  { id: "nothing", name: "Nothing" },
  { id: "pine", name: "松绿" },
  { id: "graphite", name: "石墨" },
  { id: "native", name: "原生" },
];

/**
 * 读取本机会话的 11 种工具。
 * icon 对应 assets/provider-icons 的 SVG；image 与 glyph 对应 assets/agent-icons 的 PNG 与 SVG。
 */
export const AGENTS = [
  { name: "Claude Code", icon: "claude", color: "#d97757" },
  { name: "Codex", image: "agent-codex", padded: true },
  { name: "Kimi Code", icon: "kimi", color: "#0a84ff" },
  { name: "Kimi Work", icon: "kimi", color: "#0a84ff" },
  { name: "OpenCode", icon: "opencode", color: "#8a63d2" },
  { name: "DeepSeek Harness", icon: "deepseek", color: "#4d6bfe" },
  { name: "ZCode", image: "agent-zcode", padded: true },
  { name: "CodeBuddy", image: "agent-codebuddy" },
  { name: "Grok", icon: "grok-icon", color: "#111" },
  { name: "Pi", glyph: "pi", color: "#ff6482" },
  { name: "Antigravity", image: "agent-antigravity", padded: true },
];

/** 联网查询额度的 14 家订阅。multicolor 表示图标自带颜色，垫白底显示。 */
export const PLANS = [
  { name: "Claude", icon: "anthropic", color: "#191919" },
  { name: "ChatGPT", icon: "openai-icon", color: "#10a37f" },
  { name: "Kimi", icon: "kimi", color: "#0a84ff" },
  { name: "DeepSeek", icon: "deepseek", color: "#4d6bfe" },
  { name: "Cline", icon: "cline", color: "#18181b" },
  { name: "火山引擎", icon: "volcengine", color: "#ff6a00" },
  { name: "Z.ai", icon: "zai-mark", color: "#2d2d2d" },
  { name: "StepFun", icon: "stepfun", color: "#0c5efc" },
  { name: "OpenCode", icon: "opencode", color: "#8a63d2" },
  { name: "Grok", icon: "grok-icon", color: "#111" },
  { name: "Grok Bot", icon: "grok-bot", color: "#111" },
  { name: "Ollama", icon: "ollama", color: "#000" },
  { name: "Google One AI", icon: "google-one", color: "#fff", multicolor: true },
  { name: "CodeBuddy", icon: "codebuddy", color: "#5b3df5" },
];

/** 素材清单，由 scripts/site-render/render.mjs 生成。loadManifest 完成后可用。 */
export let manifest = null;

export const loadManifest = async () => {
  const response = await fetch("assets/panel/manifest.json");
  if (!response.ok) throw new Error(`素材清单读取失败: HTTP ${response.status}`);
  manifest = await response.json();
};
