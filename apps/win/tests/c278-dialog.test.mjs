import test from "node:test";
import assert from "node:assert/strict";
import { boot, defaults, settle } from "./dom.mjs";

function dialog() { return null; }

test("provider dialog confirmations use the dialog modal layer and cancel preserves input (C278)", async () => {
  const app = await boot({
    html: "settings.html",
    accounts: [{ field: "kimiQuotaAccounts", accountId: "k1", displayName: "Kimi · 账号 1", authorizationState: "connected", usable: true }],
    settings: {
      ...defaults,
      enabledProviders: ["kimi"],
      subscriptionProviders: {
        kimi: { enabled: true, lastVerifiedAt: null, verificationStatus: "ok", failureReason: null },
      },
    },
  });
  await app.node("provider-configure-kimi").click();
  assert.equal(app.node("cfg-cancel-kimi").textContent, "关闭", "无输入时按钮为关闭");
  app.node("cfg-kimi-apiKey").value = "draft-key";
  await app.node("cfg-kimi-apiKey").dispatch("input");
  assert.equal(app.node("cfg-cancel-kimi").textContent, "取消", "有输入时按钮为取消");

  // 1. 移除账号确认挂在 .cfg-dialog 内, 不在滚动 body; 取消只关确认层保留输入.
  await app.node("cfg-remove-k1").click();
  const accountLayer = app.node("provider-dialog").querySelector(".cfg-confirm-layer");
  assert.ok(accountLayer, "账号移除确认层存在");
  assert.equal(accountLayer.parentElement.classList.contains("cfg-dialog"), true, "确认层挂在配置弹窗根节点");
  assert.equal(app.node("provider-dialog").querySelector(".cfg-body .cfg-confirm-layer"), null, "确认层不得嵌在滚动 body 内");
  await app.node("cfg-remove-cancel-k1").click();
  assert.equal(app.node("provider-dialog").querySelector(".cfg-confirm-layer"), null, "取消后确认层移除");
  assert.equal(app.node("cfg-kimi-apiKey").value, "draft-key", "取消确认保留已填输入");
  assert.equal(app.calls.some(call => call.command === "remove_credential_account"), false);

  // 2. 移除服务确认同样使用模态确认层; 取消保留输入.
  await app.node("cfg-remove-provider-kimi").click();
  assert.ok(app.node("provider-dialog").querySelector(".cfg-confirm-layer"), "移除服务确认层存在");
  await app.node("cfg-remove-cancel-kimi").click();
  assert.equal(app.node("cfg-kimi-apiKey").value, "draft-key", "取消移除服务保留已填输入");
  assert.equal(app.calls.some(call => call.command === "remove_provider_credentials"), false);

  // 3. 重命名取消只移除编辑器, 不重绘整窗.
  await app.node("cfg-rename-k1").click();
  assert.ok(app.node("cfg-rename-editor-k1"), "重命名编辑器出现");
  await app.node("cfg-rename-cancel-k1").click();
  assert.equal(app.node("cfg-rename-editor-k1"), null, "取消重命名只移除编辑器");
  assert.equal(app.node("cfg-kimi-apiKey").value, "draft-key", "取消重命名保留已填输入");

  // 4. 点击遮罩不再直接关闭配置弹窗 (避免丢输入).
  await app.node("provider-dialog").dispatch("click", { target: app.node("provider-dialog") });
  assert.equal(app.node("provider-dialog").classList.contains("hidden"), false, "遮罩点击不关闭弹窗");
});

test("save succeeds closes dialog, failure preserves inputs and shows reason; removal failure stays (C278)", async () => {
  const failed = await boot({
    html: "settings.html",
    settings: { ...defaults, enabledProviders: ["kimi"] },
    verify: () => ({ status: "failed", reason: "API key 无效" }),
  });
  await failed.node("provider-configure-kimi").click();
  failed.node("cfg-kimi-apiKey").value = "draft-kimi";
  await failed.node("cfg-kimi-apiKey").dispatch("input");
  await failed.node("cfg-save-kimi").click();
  assert.equal(failed.node("provider-dialog").classList.contains("hidden"), false, "验证失败保留弹窗");
  assert.equal(failed.node("cfg-kimi-apiKey").value, "draft-kimi", "验证失败保留输入");
  assert.match(failed.node("cfg-status").textContent, /API key 无效/, "就地显示失败原因");

  const saveError = await boot({
    html: "settings.html",
    settings: { ...defaults, enabledProviders: ["kimi"] },
    reject: { save_credential_account: "凭证写入失败" },
  });
  await saveError.node("provider-configure-kimi").click();
  saveError.node("cfg-kimi-apiKey").value = "draft-kimi-2";
  await saveError.node("cfg-kimi-apiKey").dispatch("input");
  await saveError.node("cfg-save-kimi").click();
  assert.equal(saveError.node("provider-dialog").classList.contains("hidden"), false, "保存失败保留弹窗");
  assert.equal(saveError.node("cfg-kimi-apiKey").value, "draft-kimi-2", "保存失败保留输入");
  assert.match(saveError.node("cfg-status").textContent, /保存失败：凭证写入失败/);

  const subscriptionEntry = {
    kimi: { enabled: true, lastVerifiedAt: null, verificationStatus: "ok", failureReason: null },
  };
  const removeFail = await boot({
    html: "settings.html",
    settings: { ...defaults, enabledProviders: ["kimi"], subscriptionProviders: structuredClone(subscriptionEntry) },
    reject: { remove_provider_credentials: "删除失败" },
  });
  await removeFail.node("provider-configure-kimi").click();
  await removeFail.node("cfg-remove-provider-kimi").click();
  await removeFail.node("cfg-remove-confirm-kimi").click();
  await settle();
  assert.equal(removeFail.node("provider-dialog").classList.contains("hidden"), false, "移除失败留窗重试");
  assert.match(removeFail.node("cfg-status").textContent, /移除失败：删除失败/);
  assert.ok(removeFail.state.settings.subscriptionProviders.kimi, "移除失败不得移出已添加集合");

  const removeOk = await boot({
    html: "settings.html",
    settings: { ...defaults, enabledProviders: ["kimi"], subscriptionProviders: structuredClone(subscriptionEntry) },
  });
  await removeOk.node("provider-configure-kimi").click();
  await removeOk.node("cfg-remove-provider-kimi").click();
  await removeOk.node("cfg-remove-confirm-kimi").click();
  await settle();
  assert.equal(removeOk.node("provider-dialog").classList.contains("hidden"), true, "移除成功关闭配置窗");
  assert.equal(removeOk.state.settings.subscriptionProviders.kimi, undefined, "移除成功移出已添加集合");
});

test("CC Switch import and Codex discovery confirmations stay in the dialog layer (C278)", async () => {
  const volc = await boot({
    html: "settings.html",
    settings: { ...defaults, enabledProviders: ["volcengine"] },
  });
  await volc.node("provider-configure-volcengine").click();
  volc.node("cfg-volcengine-accessKeyId").value = "AKLTfixture";
  await volc.node("cfg-volcengine-accessKeyId").dispatch("input");
  await volc.node("cfg-volcengine-ccswitch").click();
  assert.ok(volc.node("provider-dialog").querySelector(".cfg-confirm-layer"), "导入确认层存在");
  await volc.node("cfg-ccswitch-cancel").click();
  assert.equal(volc.node("provider-dialog").querySelector(".cfg-confirm-layer"), null);
  assert.equal(volc.node("cfg-volcengine-accessKeyId").value, "AKLTfixture", "取消导入保留输入");
  assert.equal(volc.calls.some(c => c.command === "import_volcengine_from_ccswitch"), false);
  await volc.node("cfg-volcengine-ccswitch").click();
  await volc.node("cfg-ccswitch-confirm").click();
  await settle();
  assert.ok(volc.calls.some(c => c.command === "import_volcengine_from_ccswitch"), "确认后调用导入命令");
  assert.equal(volc.node("provider-dialog").classList.contains("hidden"), true, "导入并验证成功关闭配置窗");

  const codex = await boot({
    html: "settings.html",
    settings: { ...defaults, enabledProviders: ["codex"] },
  });
  await codex.node("provider-configure-codex").click();
  assert.equal(codex.node("cfg-save-codex"), null, "Codex 配置窗不显示保存并验证按钮");
  await codex.node("cfg-codex-discover-ccswitch").click();
  assert.ok(codex.node("provider-dialog").querySelector(".cfg-confirm-layer"), "Codex 发现确认层存在");
  await codex.node("cfg-codex-discover-cancel").click();
  assert.equal(codex.calls.some(c => c.command === "codex_import_discovered"), false);
  await codex.node("cfg-codex-discover-ccswitch").click();
  await codex.node("cfg-codex-discover-confirm").click();
  await settle();
  assert.ok(codex.calls.some(c => c.command === "codex_import_discovered"));
});

test("newly added provider rolls back on close without saved credentials, but keeps saved ones (C278)", async () => {
  const app = await boot({
    html: "settings.html",
    accounts: [],
    settings: { ...defaults, enabledProviders: [], subscriptionProviders: {} },
  });
  const pickProvider = async name => {
    const option = [...app.document.querySelectorAll("#provider-add-row .cfg-picker-option")]
      .find(node => node.textContent.includes(name));
    assert.ok(option, `找不到 Provider 选项 ${name}`);
    await option.click();
    await app.node("provider-add-confirm").click();
    await settle();
  };

  await pickProvider("Kimi");
  assert.ok(app.state.settings.subscriptionProviders.kimi, "添加后先写入空条目");
  assert.equal(app.node("cfg-cancel-kimi").textContent, "关闭");
  await app.node("cfg-cancel-kimi").click();
  await settle();
  assert.equal(app.node("provider-dialog").classList.contains("hidden"), true);
  assert.equal(app.state.settings.subscriptionProviders.kimi, undefined, "未保存凭据关闭时回滚空条目");

  await pickProvider("Kimi");
  app.node("cfg-kimi-apiKey").value = "sk-kimi-saved";
  await app.node("cfg-kimi-apiKey").dispatch("input");
  await app.node("cfg-save-kimi").click();
  await settle();
  assert.equal(app.node("provider-dialog").classList.contains("hidden"), true, "保存成功关闭弹窗");
  assert.ok(app.state.settings.subscriptionProviders.kimi, "已保存凭据的 Provider 不回滚");
  assert.equal(app.state.settings.subscriptionProviders.kimi.enabled, true);
});

test("account rows expose reauthorization entry while busy/remove controls are gated (C278)", async () => {
  const codex = await boot({
    html: "settings.html",
    accounts: [{ field: "codexQuotaAccounts", accountId: "acct-1", displayName: "Codex · a", authorizationState: "reauthRequired", usable: false }],
    settings: { ...defaults, enabledProviders: ["codex"] },
    codexPoll: [],
  });
  await codex.node("provider-configure-codex").click();
  const reauth = codex.node("cfg-reauth-acct-1");
  assert.ok(reauth, "Codex 待授权账号显示重新授权入口");
  assert.equal(reauth.textContent, "重新授权");
  await reauth.click();
  assert.ok(codex.calls.some(call => call.command === "codex_device_start"), "重新授权走设备码登录");
  await codex.node("cfg-cancel-codex").click();
  await settle();

  const grokBot = await boot({
    html: "settings.html",
    accounts: [{ field: "grokBotQuotaAccounts", accountId: "gb-1", displayName: "Grok Bot · 账号 1", authorizationState: "reauthRequired", usable: false }],
    settings: { ...defaults, enabledProviders: ["grokBot"] },
  });
  await grokBot.node("provider-configure-grokBot").click();
  const botReauth = grokBot.node("cfg-reauth-gb-1");
  assert.ok(botReauth, "Grok Bot 待重新登录账号显示重新登录入口");
  assert.equal(botReauth.textContent, "重新登录");
});
