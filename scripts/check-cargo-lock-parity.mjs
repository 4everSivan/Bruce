#!/usr/bin/env node
// 三份 Cargo.lock 的共享依赖版本一致性检查 (C269)。
//
// 本项目保留三个独立构建图 (collector workspace / Windows viewmodel / Tauri 壳),
// 不合并 workspace 的理由见 design/00 §3.1; 但共享 crate 的解析版本不得分叉。
// 本脚本只比较双方都出现的共享直接依赖, 平台专属间接依赖 (windows-sys 等)
// 不在比较范围。

import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const repoRoot = join(dirname(fileURLToPath(import.meta.url)), "..");
const locks = [
  ["collector", "core/collector/Cargo.lock"],
  ["viewmodel", "apps/win/viewmodel/Cargo.lock"],
  ["src-tauri", "apps/win/src-tauri/Cargo.lock"],
];

const tracked = new Set([
  "chrono",
  "serde",
  "serde_json",
  "rusqlite",
  "uuid",
  "ureq",
  "sha2",
  "base64",
  "tauri",
  "tauri-build",
  "tauri-plugin-global-shortcut",
  "tauri-plugin-dialog",
  "tauri-plugin-updater",
  "tauri-plugin-single-instance",
]);

function parseLock(relativePath) {
  const text = readFileSync(join(repoRoot, relativePath), "utf8");
  const versions = new Map();
  let name = null;
  for (const line of text.split("\n")) {
    const nameMatch = /^name = "(.+)"$/.exec(line.trim());
    if (nameMatch) {
      name = nameMatch[1];
      continue;
    }
    const versionMatch = /^version = "(.+)"$/.exec(line.trim());
    if (versionMatch && name) {
      if (!versions.has(name)) versions.set(name, new Set());
      versions.get(name).add(versionMatch[1]);
      name = null;
    }
  }
  return versions;
}

const parsed = locks.map(([label, path]) => ({ label, versions: parseLock(path) }));
const names = new Set();
for (const { versions } of parsed) {
  for (const name of versions.keys()) if (tracked.has(name)) names.add(name);
}

let mismatches = 0;
for (const name of [...names].sort()) {
  const entries = parsed.map(({ label, versions }) => ({
    label,
    versions: [...(versions.get(name) || [])].sort(),
  }));
  const present = entries.filter((entry) => entry.versions.length > 0);
  if (present.length < 2) continue;
  // 传递依赖可能并存多个主版本 (tauri 生态常见); 只要求各构建图存在共同版本,
  // 避免把合法的多版本共存误报为分叉。
  const [first, ...rest] = present;
  const common = first.versions.filter((version) =>
    rest.every((entry) => entry.versions.includes(version))
  );
  if (common.length === 0) {
    mismatches += 1;
    console.error(
      `共享依赖版本分叉: ${name} — ${present
        .map((entry) => `${entry.label}=${entry.versions.join("/")}`)
        .join(", ")}`
    );
  }
}

if (mismatches > 0) {
  console.error(
    `Cargo.lock 共享依赖存在 ${mismatches} 处分叉; 请在对应 crate 运行 cargo update -p <name> --precise <version> 对齐。`
  );
  process.exit(1);
}
console.log("ok: 三份 Cargo.lock 的共享直接依赖版本一致");
