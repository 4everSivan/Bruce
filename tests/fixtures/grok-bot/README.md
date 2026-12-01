# Grok Bot 在线周用量响应 fixture (T40)

`sand-usage-x-premium.json` 取自 2026-12-01 实机调用
`POST https://cursor.com/api/dashboard/get-sand-usage-status` 的真实响应
（The X Subscription Premium 统一周池账号），已剥离所有令牌、账号标识与带账户参数的 URL。
同一时刻维护者核对：已用约 0.24%、重置于 2026-12-07 21:57（北京时间）、Premium 共享周池，
与本 fixture 一致。规则见 `docs/devel/design/02-订阅额度与凭据安全存储.md` 规则 18。
