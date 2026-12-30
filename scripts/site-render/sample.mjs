// 官网画面使用的样例数据：固定种子，各处合计互相吻合，费用按仓库价格表计算。
//
// 一天从 07:20 走到 17:20，每 25 分钟一帧；订阅额度单独推演 14 帧（时刻不变，只有额度上涨）。
// 数字全部虚构，不读取本机用量。

import { readFileSync } from "node:fs";

export const TODAY = "2026-12-28";
const LAST_HOUR = 17;
const MONTHS = { "2026-07": 0.62e9, "2026-08": 1.24e9, "2026-09": 2.46e9, "2026-10": 3.38e9, "2026-11": 4.71e9, "2026-12": 4.42e9 };
const TODAY_PARTS = { input: 5.9e6, output: 0.6e6, cacheRead: 179.9e6 };
const TODAY_TOTAL = 186.4e6;
/** 每小时工作量的相对权重；下午三点最高，标题「原来下午三点最费 token」以此为准。 */
const HOUR_SHAPE = [0, 0, 0, 0, 0, 0, 0, 2, 9, 24, 38, 31, 12, 18, 40, 46, 33, 11, 0, 0, 0, 0, 0, 0];
const AGENTS = [
  { id: "claude-code", name: "Claude Code", share: 0.52, models: [["claude-opus-5-6", 0.72], ["claude-sonnet-5-6", 0.28]], projects: [["bruce", 0.62], ["atlas", 0.38]] },
  { id: "codex", name: "Codex", share: 0.24, models: [["gpt-6.2-sol", 0.8], ["gpt-6.2-astra", 0.2]], projects: [["atlas", 0.7], ["bruce", 0.3]] },
  { id: "kimi-code-cli", name: "Kimi Code", share: 0.15, models: [["k3", 1]], projects: [["notes", 1]] },
  { id: "opencode", name: "OpenCode", share: 0.09, models: [["deepseek-v4.1-flash", 0.55], ["glm-5.3", 0.45]], projects: [["bruce", 1]] },
];
/** 各模型在当日样例中的基准输出速率（tok/s），驱动 C334 Agent 卡模型列表速度列。 */
const MODEL_SPEED_TPS = {
  "claude-opus-5-6": 64,
  "claude-sonnet-5-6": 96,
  "gpt-6.2-sol": 88,
  "gpt-6.2-astra": 132,
  k3: 78,
  "deepseek-v4.1-flash": 148,
  "glm-5.3": 84,
};

const hoursOf = (clock) => {
  const [hour, minute] = clock.split(":").map(Number);
  return hour + minute / 60;
};
const clockOf = (hours) => {
  const minutes = Math.round(hours * 60);
  return `${String(Math.floor(minutes / 60)).padStart(2, "0")}:${String(minutes % 60).padStart(2, "0")}`;
};

/** 一天的逐帧时刻。 */
export const DAY_CLOCKS = Array.from({ length: 25 }, (_, i) => clockOf(hoursOf("07:20") + (i * 25) / 60));
export const PLAN_FRAMES = 14;
const END = hoursOf(DAY_CLOCKS.at(-1));

const tokens = (part) => part.input + part.output + part.cacheRead;
const accumulate = (into, part) => {
  for (const key of ["input", "output", "cacheRead", "costUsd", "cacheSavingsUsd"]) into[key] = (into[key] || 0) + (part[key] || 0);
  return into;
};
const toRow = (part) => ({
  input: Math.round(part.input), output: Math.round(part.output), cacheRead: Math.round(part.cacheRead), cacheCreation: 0,
  total: Math.round(tokens(part)), costUsd: part.costUsd, cacheSavingsUsd: part.cacheSavingsUsd,
});

/** 线性同余随机数，保证每次生成的样例完全相同。 */
const seeded = (seed) => () => ((seed = (seed * 1664525 + 1013904223) >>> 0) / 2 ** 32);

const daysOfSample = () => {
  const days = [];
  for (let t = Date.UTC(2026, 5, 28); t <= Date.UTC(2026, 11, 28); t += 864e5) days.push(new Date(t).toISOString().slice(0, 10));
  return days;
};

/** 按月总量摊到每天：工作日起伏，周末偏低，个别周末为零。 */
const dailyTotals = (days, random) => {
  const weights = days.map((day, i) => {
    const weekday = new Date(`${day}T00:00:00Z`).getUTCDay();
    const weekend = weekday === 0 || weekday === 6;
    const weight = (weekend ? 0.38 : 1) * (0.62 + 0.76 * random()) * (0.7 + i / days.length);
    return weekend && random() < 0.18 ? 0 : weight;
  });
  const totals = {};
  for (const [month, target] of Object.entries(MONTHS)) {
    const indexes = days.map((day, i) => (day.startsWith(month) && day !== TODAY ? i : -1)).filter((i) => i >= 0);
    const goal = target - (month === TODAY.slice(0, 7) ? TODAY_TOTAL : 0);
    const sum = indexes.reduce((acc, i) => acc + weights[i], 0);
    for (const i of indexes) totals[days[i]] = (goal * weights[i]) / sum;
  }
  totals["2026-12-27"] = 171e6;
  for (const day of days) if (day.startsWith("2026-06")) totals[day] = 18e6 * random();
  return totals;
};

const vendorOf = (agent, model) => {
  if (agent === "opencode") return model.startsWith("glm") ? "zhipu" : "deepseek";
  return { "claude-code": "claude", codex: "codex", "kimi-code-cli": "kimi" }[agent];
};

/**
 * 某一时刻的完整样例。
 * @param {string} repo 仓库根目录，用于读取价格表
 * @param {string} clock 当天时刻 HH:MM
 */
export const sampleAt = (repo, clock) => {
  const catalog = new Map(JSON.parse(readFileSync(`${repo}/config/pricing-catalog.json`, "utf8")).models.map((m) => [m.model, m]));
  const priced = (model, part) => {
    const rate = catalog.get(model);
    if (!rate) throw new Error(`价格表缺少 ${model}`);
    return {
      ...part,
      costUsd: (part.input * rate.input + part.output * rate.output + part.cacheRead * rate.cacheRead) / 1e6,
      cacheSavingsUsd: (part.cacheRead * (rate.input - rate.cacheRead)) / 1e6,
    };
  };

  const random = seeded(20261228);
  const now = hoursOf(clock);
  // 每小时用量以 17:20 的成品为终点，早于该时刻按已过时长取比例。
  const elapsed = (hour, at = now) => Math.min(1, Math.max(0, (at - hour) / (Math.min(hour + 1, END) - hour || 1)));
  const worked = (at) => HOUR_SHAPE.reduce((sum, weight, hour) => sum + (hour > LAST_HOUR ? 0 : weight * elapsed(hour, at)), 0);

  const days = daysOfSample();
  const totals = dailyTotals(days, random);
  let totalCost = 0;

  const agents = AGENTS.map((agent, agentIndex) => {
    const daily = [];
    const dailyModels = [];
    const todayModels = [];
    const monthly = new Map();
    const hourModels = [];
    const hours = Array(24).fill(0);
    let today;
    let todayCost = 0;

    days.forEach((day, i) => {
      const isToday = day === TODAY;
      const wobble = isToday ? 1 : 1 + 0.35 * Math.sin(i / 9 + agentIndex * 2.1) * (agentIndex ? 1 : 0.4);
      let parts;
      if (isToday) {
        parts = Object.fromEntries(Object.entries(TODAY_PARTS).map(([key, value]) => [key, value * agent.share]));
      } else {
        const total = totals[day] * agent.share * wobble;
        const fresh = 0.026 + 0.014 * random();
        const output = 0.0026 + 0.001 * random();
        parts = { input: total * fresh, output: total * output, cacheRead: total * (1 - fresh - output) };
      }

      // 当天各模型的逐小时形状；share 为到此刻已完成的比例。
      const shapes = [];
      let kept = 0;
      if (isToday) {
        for (const [, modelShare] of agent.models) {
          const full = HOUR_SHAPE.map((weight, hour) => (hour > LAST_HOUR ? 0 : weight * (0.75 + 0.5 * random()) * (agentIndex === 2 && hour < 14 ? 0.25 : 1)));
          const whole = full.reduce((a, b) => a + b, 0);
          const cut = full.map((weight, hour) => (weight * elapsed(hour)) / whole);
          const share = cut.reduce((a, b) => a + b, 0);
          shapes.push({ cut, share });
          kept += modelShare * share;
        }
        for (const key in parts) parts[key] *= kept;
      }

      daily.push({
        date: day, input: Math.round(parts.input + parts.cacheRead), output: Math.round(parts.output),
        total: Math.round(tokens(parts)), cacheRead: Math.round(parts.cacheRead), cacheCreation: 0,
      });
      for (const [modelIndex, [model, modelShare]] of agent.models.entries()) {
        const share = isToday ? (modelShare * shapes[modelIndex].share) / kept : modelShare;
        const part = priced(model, { input: parts.input * share, output: parts.output * share, cacheRead: parts.cacheRead * share });
        if (i >= days.length - 62 && Math.round(tokens(parts)) > 0) dailyModels.push({ date: day, model, ...toRow(part) });
        const key = `${day.slice(0, 7)}|${model}`;
        monthly.set(key, accumulate(monthly.get(key) || {}, part));
        if (!isToday) continue;
        todayCost += part.costUsd;
        const todayRow = toRow(part);
        const baseSpeed = MODEL_SPEED_TPS[model];
        const drift = 1 + 0.04 * Math.sin((now - 7) * 0.65 + agentIndex * 1.3 + modelIndex * 2.1);
        const speedOutput = Math.max(200, Math.round(todayRow.output * 0.85));
        const speedLatencyMs = baseSpeed ? Math.max(1000, Math.round((speedOutput * 1000) / (baseSpeed * drift))) : 0;
        todayModels.push({
          model, total: todayRow.total, input: todayRow.input, output: todayRow.output, costUsd: part.costUsd,
          ...(baseSpeed ? { speedOutput, speedLatencyMs } : {}),
        });
        shapes[modelIndex].cut.forEach((weight, hour) => {
          if (!weight) return;
          const done = shapes[modelIndex].share;
          const slice = priced(model, { input: (part.input * weight) / done, output: (part.output * weight) / done, cacheRead: (part.cacheRead * weight) / done });
          const row = { hour, model, ...toRow(slice) };
          hours[hour] += row.total;
          hourModels.push(row);
        });
      }
      if (isToday) today = toRow({ ...parts, costUsd: 0, cacheSavingsUsd: 0 });
    });

    delete today.costUsd;
    delete today.cacheSavingsUsd;
    totalCost += todayCost;
    todayModels.sort((a, b) => b.total - a.total);
    return {
      id: agent.id, name: agent.name, status: "ok", note: null, today, daily, hours, todayCostUsd: todayCost,
      todayModels,
      projects: agent.projects.map(([name, share]) => ({ name, total: Math.round(today.total * share) })), dailyModels,
      monthModels: [...monthly].map(([key, part]) => {
        const [month, model] = key.split("|");
        return { month, model, ...toRow(part) };
      }),
      hourModels,
    };
  });

  const captured = at(28, clockOf(now - 7 / 60));
  // 5 小时窗口随工作量累积，到点归零；周窗口全天缓慢上涨。
  const fiveHours = (first, peaks) => {
    let index = 0;
    while (now >= first + 5 * (index + 1)) index += 1;
    const from = first + 5 * index;
    const to = Math.min(from + 5, END);
    const used = Math.round((peaks[index] * (worked(now) - worked(from))) / (worked(to) - worked(from)));
    return quota("5h", Math.max(1, used), at(28, clockOf(from + 5)));
  };
  const sevenDays = (from, to, resetsAt) => quota("7d", Math.round(from + ((to - from) * worked(now)) / worked(END)), resetsAt);
  const services = (blocked) => subscriptions({ captured, fiveHours, sevenDays, blocked });

  const billing = Object.keys(MONTHS).map((month) => billingOf(month, agents));
  const week = agents.flatMap((agent) => agent.dailyModels).filter((row) => row.date >= "2026-12-22");
  const weekTokens = week.reduce((sum, row) => sum + row.total, 0);
  return {
    requestLog: { tokens: weekTokens, costUsd: week.reduce((sum, row) => sum + row.costUsd, 0), requests: Math.round(weekTokens / 147800) },
    artifact: { schemaVersion: 1, module: "agent-usage", generatedAt: captured, agents, services: services(false), totalCostUsd: totalCost },
    blockedServices: services(true),
    billing,
  };
};

const at = (day, clock) => `2026-12-${day}T${clock}:00+08:00`;
const quota = (label, usedPercent, resetsAt) => ({ label, windowMinutes: { "5h": 300, "7d": 10080 }[label], usedPercent, resetsAt });

const subscriptions = ({ captured, fiveHours, sevenDays, blocked }) => {
  const service = (fields) => ({ isCurrent: true, status: "ok", kind: "windows", freshness: "fresh", capturedAt: captured, windows: [], ...fields });
  const mismatch = {
    status: "error", freshness: "stale", failureKind: "egress",
    egress: { status: "blocked", expected: "JP", observed: "HK", reason: "EGRESS_COUNTRY_MISMATCH", maskedIp: "203.104.***.***" },
  };
  const codex = [
    ["c1", "个人", 24, 36, at(31, "10:00")],
    ["c2", "工作", 48, 57, at(30, "15:00")],
  ].map(([id, owner, from, to, resetsAt], i) => service({
    id: `codex_${id}`, name: `Codex · ${owner}`, provider: "codex", app: "codex", plan: "Pro 100", isCurrent: i === 0,
    windows: [sevenDays(from, to, resetsAt)],
    ...(blocked ? mismatch : { egress: { status: "allowed", expected: "JP", observed: "JP" } }),
  }));
  return [
    service({
      id: "claude", name: "Claude", provider: "claude", app: "claude", plan: "Max 20x",
      egress: { status: "allowed", expected: "SG", observed: "SG" },
      windows: [fiveHours(hoursOf("04:10"), [14, 78, 62]), sevenDays(29, 41, at(31, "09:00"))],
    }),
    ...codex,
    service({ id: "kimi", name: "Kimi", provider: "kimi", app: "kimi", plan: "Pro", windows: [fiveHours(hoursOf("05:25"), [6, 21, 8]), sevenDays(17, 23, "2027-01-02T00:00:00+08:00")] }),
    service({ id: "zhipu", name: "智谱 GLM", provider: "zhipu", app: "zhipu", plan: "Pro", windows: [fiveHours(hoursOf("06:05"), [26, 44, 17]), sevenDays(76, 84, at(29, "22:00"))] }),
    service({ id: "deepseek", name: "DeepSeek", provider: "deepseek", app: "deepseek", kind: "balance", balance: 128.4, currency: "CNY", toppedUpBalance: 100, grantedBalance: 28.4, isAvailable: true }),
  ];
};

const billingOf = (month, agents) => {
  const sum = {};
  const vendors = {};
  for (const agent of agents) {
    for (const row of agent.monthModels) {
      if (row.month !== month) continue;
      const vendor = vendorOf(agent.id, row.model);
      accumulate(sum, row);
      vendors[vendor] = accumulate(vendors[vendor] || {}, row);
    }
  }
  return {
    month, tokens: Math.round(tokens(sum)), equivUsd: sum.costUsd, savingsUsd: sum.cacheSavingsUsd,
    hitRate: sum.cacheRead / (sum.cacheRead + sum.input),
    vendors: Object.entries(vendors).map(([id, part]) => ({ id, tokens: Math.round(tokens(part)), equivUsd: part.costUsd })),
  };
};

/** 订阅额度的逐帧推演：时刻与重置时间不变，额度从低位涨到当天末尾的实际值。 */
export const planFrames = (sample) => Array.from({ length: PLAN_FRAMES }, (_, k) => {
  const frame = structuredClone(sample);
  const progress = 0.12 + (0.88 * k) / (PLAN_FRAMES - 1);
  for (const service of frame.artifact.services) {
    for (const window of service.windows) window.usedPercent = Math.max(1, Math.round(window.usedPercent * progress));
  }
  return frame;
});

/** 页面标题引用的两个数字：当天用量最高的小时，与近 7 天的缓存命中率（百分比，一位小数）。 */
export const highlights = (sample) => {
  const hours = Array(24).fill(0);
  let input = 0;
  let cacheRead = 0;
  for (const agent of sample.artifact.agents) {
    agent.hours.forEach((value, hour) => (hours[hour] += value));
    for (const row of agent.dailyModels) {
      if (row.date < "2026-12-22") continue;
      input += row.input;
      cacheRead += row.cacheRead;
    }
  }
  return { peakHour: hours.indexOf(Math.max(...hours)), cacheHitPercent: Math.round((cacheRead / (cacheRead + input)) * 1000) / 10 };
};
