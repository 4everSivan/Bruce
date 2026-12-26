// 本文件由 scripts/gen-coding-plans.mjs 生成, 请勿手改 (T56, design/18 R1.4)。
// 事实源: config/coding-plans.json (与 Rust collector-domain 同源);
// 修改目录后运行 `node scripts/gen-coding-plans.mjs`, verify-local 以 --check 拦截漂移。

extension BuiltinCodingPlanCatalog {
    public static let builtinSchemaVersion: Int = 1
    public static let builtinUpdatedAt: String = "2026-12-25.1"
    public static let builtinFxRates = CodingPlanFxRates(usdCny: 7.2)
    public static let builtinVendors: [CodingPlanVendor] = [
        CodingPlanVendor(
            id: "claude",
            displayName: "Claude",
            region: .overseas,
            currency: .usd,
            billingKind: .subscription,
            integratedProviderId: "claude",
            aliasProviderIds: [],
            brandIconId: "claude",
            brandColor: CodingPlanBrandColor(light: "#191919", dark: "#EAE6DF"),
            modelMatching: CodingPlanModelMatching(
                vendors: ["Anthropic"],
                modelPrefixes: ["claude-"],
                agentIds: ["claude-code"]
            ),
            planAliases: [
                "pro": ["pro", "claude_pro"],
                "max": ["max", "max_5x", "max 5x"],
                "ultra": ["ultra", "max_20x", "max 20x"],
            ],
            quotaRule: "5h 滚动 + 周上限（Ultra 认证免 5h 限）",
            priceSource: "第三方公开比价（agentcat / suprmind / dupple / codingplan.org）",
            tiers: [
                CodingPlanTier(
                    id: "pro",
                    name: "Pro",
                    monthly: 20.0,
                    annualMonthly: 17.0,
                    note: "1× 基线 · Claude Code + Sonnet/Opus"
                ),
                CodingPlanTier(
                    id: "max",
                    name: "Max",
                    monthly: 100.0,
                    annualMonthly: 100.0,
                    note: "原 Max 5x · 5× Pro + $100 API Credits + Fable 50% 周额"
                ),
                CodingPlanTier(
                    id: "ultra",
                    name: "Ultra",
                    monthly: 200.0,
                    annualMonthly: 200.0,
                    note: "原 Max 20x · 10× 周额 · 免 5h 限 + $200 API Credits"
                ),
            ]
        ),
        CodingPlanVendor(
            id: "codex",
            displayName: "Codex",
            region: .overseas,
            currency: .usd,
            billingKind: .subscription,
            integratedProviderId: "codex",
            aliasProviderIds: [],
            brandIconId: "codex",
            brandColor: CodingPlanBrandColor(light: "#10a37f", dark: "#10a37f"),
            modelMatching: CodingPlanModelMatching(
                vendors: ["OpenAI / Codex", "OpenAI"],
                modelPrefixes: ["gpt-", "o1", "o3", "o4", "codex"],
                agentIds: ["codex"]
            ),
            planAliases: [
                "go": ["go", "chatgpt_go"],
                "plus": ["plus", "chatgpt_plus", "team"],
                "pro100": ["pro100", "pro_100", "pro 100"],
                "pro200": ["pro", "pro200", "pro_200", "pro 200"],
                "pro500": ["pro500", "pro_500", "pro 500"],
            ],
            quotaRule: "Plus: 5h + 周池；Pro: 仅周池",
            priceSource: "OpenAI 个人订阅方案（2026）",
            tiers: [
                CodingPlanTier(
                    id: "go",
                    name: "Go",
                    monthly: 8.0,
                    annualMonthly: 8.0,
                    note: "轻量入门 · 不含完整旗舰选型"
                ),
                CodingPlanTier(
                    id: "plus",
                    name: "Plus",
                    monthly: 20.0,
                    annualMonthly: 20.0,
                    note: "Codex CLI/IDE/Web · GPT Sol/Astra 池"
                ),
                CodingPlanTier(
                    id: "pro100",
                    name: "Pro 100",
                    monthly: 100.0,
                    annualMonthly: 100.0,
                    note: "免 5h 限 · 重度 Agent 周池 + 月 Credits"
                ),
                CodingPlanTier(
                    id: "pro200",
                    name: "Pro 200",
                    monthly: 200.0,
                    annualMonthly: 200.0,
                    note: "更高周池 · GPT-6.2 Sol Ultrafast"
                ),
                CodingPlanTier(
                    id: "pro500",
                    name: "Pro 500",
                    monthly: 500.0,
                    annualMonthly: 500.0,
                    note: "最高周限额 · 多模型 Ultrafast"
                ),
            ]
        ),
        CodingPlanVendor(
            id: "zhipu",
            displayName: "Z.ai / 智谱",
            region: .domestic,
            currency: .cny,
            billingKind: .subscription,
            integratedProviderId: "zhipu",
            aliasProviderIds: [],
            brandIconId: "zhipu",
            brandColor: CodingPlanBrandColor(light: "#2D2D2D", dark: "#999999"),
            modelMatching: CodingPlanModelMatching(
                vendors: ["智谱 AI (Zhipu)"],
                modelPrefixes: ["glm-"],
                agentIds: ["zcode"]
            ),
            planAliases: [
                "lite": ["lite", "glm_lite", "coding_lite"],
                "pro": ["pro", "glm_pro", "coding_pro"],
                "max": ["max", "glm_max", "coding_max"],
            ],
            quotaRule: "5h 滚动积分 + 周积分（非高峰 5 折）",
            priceSource: "bigmodel.cn / z.ai / aipricing.guru（2026）",
            tiers: [
                CodingPlanTier(
                    id: "lite",
                    name: "Lite",
                    monthly: 118.0,
                    annualMonthly: 106.0,
                    note: "5h 2,000 / 周 10,000 积分（国际站 $18）"
                ),
                CodingPlanTier(
                    id: "pro",
                    name: "Pro",
                    monthly: 538.0,
                    annualMonthly: 484.0,
                    note: "5h 12,000 / 周 60,000 积分（国际站 $80）"
                ),
                CodingPlanTier(
                    id: "max",
                    name: "Max",
                    monthly: 1078.0,
                    annualMonthly: 970.0,
                    note: "5h 28,000 / 周 140,000 积分（国际站 $168）"
                ),
            ]
        ),
        CodingPlanVendor(
            id: "kimi",
            displayName: "Kimi",
            region: .domestic,
            currency: .cny,
            billingKind: .subscription,
            integratedProviderId: "kimi",
            aliasProviderIds: [],
            brandIconId: "kimi",
            brandColor: CodingPlanBrandColor(light: "#0a84ff", dark: "#0a84ff"),
            modelMatching: CodingPlanModelMatching(
                vendors: ["Moonshot Kimi"],
                modelPrefixes: ["kimi-", "k3", "k2"],
                agentIds: ["kimi-code-cli", "kimi-work"]
            ),
            planAliases: [
                "plus": ["plus", "kimi_plus"],
                "pro": ["pro", "kimi_pro"],
                "max": ["max", "kimi_max"],
                "ultra": ["ultra", "kimi_ultra"],
            ],
            quotaRule: "月额度池 + 5h 频控（Plus 起含 Code）",
            priceSource: "kimi.com 新版会员体系（2026）",
            tiers: [
                CodingPlanTier(
                    id: "plus",
                    name: "Plus",
                    monthly: 99.0,
                    annualMonthly: 79.0,
                    note: "Kimi Code 起步档 · 共享月度池"
                ),
                CodingPlanTier(
                    id: "pro",
                    name: "Pro",
                    monthly: 199.0,
                    annualMonthly: 159.0,
                    note: "含高速版与大上下文窗口"
                ),
                CodingPlanTier(
                    id: "max",
                    name: "Max",
                    monthly: 699.0,
                    annualMonthly: 559.0,
                    note: "重度开发大额度池"
                ),
                CodingPlanTier(
                    id: "ultra",
                    name: "Ultra",
                    monthly: 1399.0,
                    annualMonthly: 1119.0,
                    note: "最高并发与 28× Agent 额度"
                ),
            ]
        ),
        CodingPlanVendor(
            id: "volcengine",
            displayName: "火山引擎",
            region: .domestic,
            currency: .cny,
            billingKind: .subscription,
            integratedProviderId: "volcengine",
            aliasProviderIds: [],
            brandIconId: "volcengine",
            brandColor: CodingPlanBrandColor(light: "#ff6a00", dark: "#ff6a00"),
            modelMatching: CodingPlanModelMatching(
                vendors: ["字节豆包"],
                modelPrefixes: ["doubao-"],
                agentIds: []
            ),
            planAliases: [
                "lite": ["lite", "coding_lite", "coding_plan_lite", "ark_lite"],
                "pro": ["pro", "coding_pro", "coding_plan_pro", "ark_pro"],
            ],
            quotaRule: "5h / 周 / 月三窗口 · 多模型聚合",
            priceSource: "火山方舟 / codingplanhub（2026）",
            tiers: [
                CodingPlanTier(
                    id: "lite",
                    name: "Lite",
                    monthly: 40.0,
                    annualMonthly: 40.0,
                    note: "刊例 ¥40–49（首月约 ¥9.9）· 5h ~1,200 次"
                ),
                CodingPlanTier(
                    id: "pro",
                    name: "Pro",
                    monthly: 200.0,
                    annualMonthly: 180.0,
                    note: "5× 额度（首月约 ¥49.9）· 月 9 万次"
                ),
            ]
        ),
        CodingPlanVendor(
            id: "stepfun",
            displayName: "StepFun",
            region: .domestic,
            currency: .cny,
            billingKind: .subscription,
            integratedProviderId: "stepfun",
            aliasProviderIds: [],
            brandIconId: "stepfun",
            brandColor: CodingPlanBrandColor(light: "#0c5efc", dark: "#0c5efc"),
            modelMatching: CodingPlanModelMatching(
                vendors: ["阶跃星辰 (StepFun)"],
                modelPrefixes: ["step-"],
                agentIds: []
            ),
            planAliases: [
                "plus": ["plus", "token_plus", "step_plus", "plan_plus"],
                "pro": ["pro", "token_pro", "step_pro", "plan_pro"],
                "max": ["max", "token_max", "step_max", "plan_max"],
            ],
            quotaRule: "按月发 Credit · 工作日高峰 2× 扣减",
            priceSource: "stepfun.com 开放平台（2026）",
            tiers: [
                CodingPlanTier(
                    id: "plus",
                    name: "Plus",
                    monthly: 99.0,
                    annualMonthly: 78.0,
                    note: "1,600M Credits/月 · 年付 ¥936"
                ),
                CodingPlanTier(
                    id: "pro",
                    name: "Pro",
                    monthly: 199.0,
                    annualMonthly: 155.0,
                    note: "8,000M Credits/月 · 年付 ¥1,860"
                ),
                CodingPlanTier(
                    id: "max",
                    name: "Max",
                    monthly: 399.0,
                    annualMonthly: 355.5,
                    note: "20,000M Credits/月 · 季付 ¥1,129"
                ),
            ]
        ),
        CodingPlanVendor(
            id: "opencodeGo",
            displayName: "OpenCode",
            region: .overseas,
            currency: .usd,
            billingKind: .subscription,
            integratedProviderId: "opencodeGo",
            aliasProviderIds: [],
            brandIconId: "opencodeGo",
            brandColor: CodingPlanBrandColor(light: "#8a63d2", dark: "#8a63d2"),
            modelMatching: CodingPlanModelMatching(
                vendors: [],
                modelPrefixes: [],
                agentIds: ["opencode"]
            ),
            planAliases: [
                "go": ["go", "opencode_go"],
                "go_plus": ["go_plus", "go plus", "plus"],
                "teams": ["teams", "team"],
            ],
            quotaRule: "5h / 周 / 月三窗口",
            priceSource: "opencode.ai / codingplan.org（2026）",
            tiers: [
                CodingPlanTier(
                    id: "go",
                    name: "Go",
                    monthly: 10.0,
                    annualMonthly: 9.0,
                    note: "基础三窗口限额 · 年付 $9/月"
                ),
                CodingPlanTier(
                    id: "go_plus",
                    name: "Go Plus",
                    monthly: 40.0,
                    annualMonthly: 36.0,
                    note: "高阶三窗口限额"
                ),
                CodingPlanTier(
                    id: "teams",
                    name: "Teams",
                    monthly: 20.0,
                    annualMonthly: 20.0,
                    note: "$20/人/月 · 团队版"
                ),
            ]
        ),
        CodingPlanVendor(
            id: "cline",
            displayName: "Cline",
            region: .overseas,
            currency: .usd,
            billingKind: .subscription,
            integratedProviderId: "cline",
            aliasProviderIds: [],
            brandIconId: "cline",
            brandColor: CodingPlanBrandColor(light: "#18181b", dark: "#999999"),
            modelMatching: CodingPlanModelMatching(
                vendors: ["ClinePass"],
                modelPrefixes: ["muse-"],
                agentIds: []
            ),
            planAliases: [
                "pass": ["pass", "clinepass", "cline_pass", "cline pass"],
            ],
            quotaRule: "5h / 7天 / 30天费用封顶",
            priceSource: "cline.bot / mindstudio.ai（2026）",
            tiers: [
                CodingPlanTier(
                    id: "pass",
                    name: "ClinePass",
                    monthly: 9.99,
                    annualMonthly: 9.99,
                    note: "2×–5× 限额 · 开源编程模型轮换"
                ),
            ]
        ),
        CodingPlanVendor(
            id: "ollama",
            displayName: "Ollama",
            region: .overseas,
            currency: .usd,
            billingKind: .subscription,
            integratedProviderId: "ollama",
            aliasProviderIds: [],
            brandIconId: "ollama",
            brandColor: CodingPlanBrandColor(light: "#000000", dark: "#999999"),
            modelMatching: CodingPlanModelMatching(
                vendors: [],
                modelPrefixes: [],
                agentIds: []
            ),
            planAliases: [
                "pro": ["pro", "ollama_pro", "cloud_pro"],
                "max": ["max", "ollama_max", "cloud_max"],
                "team": ["team", "teams", "ollama_team"],
            ],
            quotaRule: "月度云端 Credit 池（3× 杠杆）",
            priceSource: "ollama.com / spheron.network（2026）",
            tiers: [
                CodingPlanTier(
                    id: "pro",
                    name: "Pro",
                    monthly: 20.0,
                    annualMonthly: 20.0,
                    note: "含 $60/月 云端托管额度"
                ),
                CodingPlanTier(
                    id: "max",
                    name: "Max",
                    monthly: 100.0,
                    annualMonthly: 100.0,
                    note: "含 $300/月 云端托管额度"
                ),
                CodingPlanTier(
                    id: "team",
                    name: "Team",
                    monthly: 500.0,
                    annualMonthly: 500.0,
                    note: "含 $1,000/月 共享额度"
                ),
            ]
        ),
        CodingPlanVendor(
            id: "grok",
            displayName: "Grok",
            region: .overseas,
            currency: .usd,
            billingKind: .subscription,
            integratedProviderId: "grok",
            aliasProviderIds: ["grokBot"],
            brandIconId: "grok",
            brandColor: CodingPlanBrandColor(light: "#111111", dark: "#999999"),
            modelMatching: CodingPlanModelMatching(
                vendors: ["xAI"],
                modelPrefixes: ["grok-"],
                agentIds: ["grok"]
            ),
            planAliases: [
                "plus": ["plus", "x_plus", "supergrok_lite"],
                "premium": ["premium", "x_premium", "premium+", "premium_plus"],
                "super": ["super", "supergrok", "super_grok"],
                "ultra": ["ultra", "heavy", "supergrok_heavy"],
            ],
            quotaRule: "The X Subscription 周共享池",
            priceSource: "grok.com / aipricing.guru（2026）",
            tiers: [
                CodingPlanTier(
                    id: "plus",
                    name: "Plus",
                    monthly: 8.0,
                    annualMonthly: 6.67,
                    note: "1× 周池 · 不含 Grok Bot"
                ),
                CodingPlanTier(
                    id: "premium",
                    name: "Premium",
                    monthly: 30.0,
                    annualMonthly: 25.0,
                    note: "4× 周池 · 含 Grok Bot + X Premium+"
                ),
                CodingPlanTier(
                    id: "super",
                    name: "Super",
                    monthly: 100.0,
                    annualMonthly: 83.33,
                    note: "15× 周池 · 高峰优先"
                ),
                CodingPlanTier(
                    id: "ultra",
                    name: "Ultra",
                    monthly: 200.0,
                    annualMonthly: 166.67,
                    note: "50× 周池 · 最高限额"
                ),
            ]
        ),
        CodingPlanVendor(
            id: "bailian",
            displayName: "阿里云百炼",
            region: .domestic,
            currency: .cny,
            billingKind: .subscription,
            integratedProviderId: nil,
            aliasProviderIds: [],
            brandIconId: "bailian",
            brandColor: CodingPlanBrandColor(light: "#615ced", dark: "#7d79ff"),
            modelMatching: CodingPlanModelMatching(
                vendors: ["阿里通义千问"],
                modelPrefixes: ["qwen"],
                agentIds: []
            ),
            planAliases: [:],
            quotaRule: "百炼 Token Plan · 按月刷新无周限",
            priceSource: "aliyun.com / codingplan.org（2026）",
            tiers: [
                CodingPlanTier(
                    id: "lite",
                    name: "Lite",
                    monthly: 39.0,
                    annualMonthly: 39.0,
                    note: "新客首月约 ¥19.5"
                ),
                CodingPlanTier(
                    id: "essential",
                    name: "Essential",
                    monthly: 79.0,
                    annualMonthly: 79.0,
                    note: "日常多模型编码"
                ),
                CodingPlanTier(
                    id: "standard",
                    name: "Standard",
                    monthly: 139.0,
                    annualMonthly: 139.0,
                    note: "中高强度多模型切换"
                ),
                CodingPlanTier(
                    id: "pro",
                    name: "Pro",
                    monthly: 312.0,
                    annualMonthly: 312.0,
                    note: "重度生产力（原 ¥499）"
                ),
            ]
        ),
        CodingPlanVendor(
            id: "minimax",
            displayName: "MiniMax",
            region: .domestic,
            currency: .cny,
            billingKind: .subscription,
            integratedProviderId: nil,
            aliasProviderIds: [],
            brandIconId: "minimax",
            brandColor: CodingPlanBrandColor(light: "#f23f5e", dark: "#ff5c77"),
            modelMatching: CodingPlanModelMatching(
                vendors: ["MiniMax"],
                modelPrefixes: ["minimax-", "abab"],
                agentIds: []
            ),
            planAliases: [:],
            quotaRule: "M Plan · 年付买 10 送 2",
            priceSource: "minimax.io / ssdnodes（2026）",
            tiers: [
                CodingPlanTier(
                    id: "go",
                    name: "Go",
                    monthly: 49.0,
                    annualMonthly: 40.83,
                    note: "1× 基础（国际站 $22）"
                ),
                CodingPlanTier(
                    id: "explore",
                    name: "Explore",
                    monthly: 119.0,
                    annualMonthly: 99.17,
                    note: "3× 用量（国际站 $55）"
                ),
                CodingPlanTier(
                    id: "build",
                    name: "Build",
                    monthly: 469.0,
                    annualMonthly: 390.83,
                    note: "7.5× 用量（国际站 $132）"
                ),
                CodingPlanTier(
                    id: "scale",
                    name: "Scale",
                    monthly: 1299.0,
                    annualMonthly: 1082.5,
                    note: "最高档位（国际站 $200）"
                ),
            ]
        ),
        CodingPlanVendor(
            id: "tencent",
            displayName: "腾讯云",
            region: .domestic,
            currency: .cny,
            billingKind: .subscription,
            integratedProviderId: nil,
            aliasProviderIds: [],
            brandIconId: "tencent",
            brandColor: CodingPlanBrandColor(light: "#006eff", dark: "#3b8eff"),
            modelMatching: CodingPlanModelMatching(
                vendors: ["腾讯混元"],
                modelPrefixes: ["hy3", "hy4", "hunyuan"],
                agentIds: ["codebuddy"]
            ),
            planAliases: [:],
            quotaRule: "TokenHub 积分制月套餐",
            priceSource: "tencent.com / codingplan.org（2026）",
            tiers: [
                CodingPlanTier(
                    id: "hy",
                    name: "Hy Plan",
                    monthly: 28.0,
                    annualMonthly: 28.0,
                    note: "混元 Hy4 主力"
                ),
                CodingPlanTier(
                    id: "general",
                    name: "通用 Plan",
                    monthly: 39.0,
                    annualMonthly: 39.0,
                    note: "聚合 GLM/Kimi/MiniMax"
                ),
            ]
        ),
        CodingPlanVendor(
            id: "copilot",
            displayName: "Copilot",
            region: .overseas,
            currency: .usd,
            billingKind: .subscription,
            integratedProviderId: nil,
            aliasProviderIds: [],
            brandIconId: "copilot",
            brandColor: CodingPlanBrandColor(light: "#24292f", dark: "#c9d1d9"),
            modelMatching: CodingPlanModelMatching(
                vendors: [],
                modelPrefixes: [],
                agentIds: []
            ),
            planAliases: [:],
            quotaRule: "AI Credits（1 Credit = $0.01）",
            priceSource: "GitHub AI Credits 定价体系（2026）",
            tiers: [
                CodingPlanTier(
                    id: "pro",
                    name: "Pro",
                    monthly: 10.0,
                    annualMonthly: 10.0,
                    note: "1,500 Credits（约 $15 价值）"
                ),
                CodingPlanTier(
                    id: "pro_plus",
                    name: "Pro+",
                    monthly: 39.0,
                    annualMonthly: 39.0,
                    note: "7,000 Credits（约 $70 价值）"
                ),
                CodingPlanTier(
                    id: "max",
                    name: "Max",
                    monthly: 100.0,
                    annualMonthly: 100.0,
                    note: "20,000 Credits（约 $200 价值）"
                ),
            ]
        ),
        CodingPlanVendor(
            id: "cursor",
            displayName: "Cursor",
            region: .overseas,
            currency: .usd,
            billingKind: .subscription,
            integratedProviderId: nil,
            aliasProviderIds: [],
            brandIconId: "cursor",
            brandColor: CodingPlanBrandColor(light: "#18181b", dark: "#e4e4e7"),
            modelMatching: CodingPlanModelMatching(
                vendors: [],
                modelPrefixes: [],
                agentIds: []
            ),
            planAliases: [:],
            quotaRule: "共享池 + 前沿模型另计",
            priceSource: "creditforstartups / sessionwatcher（2026）",
            tiers: [
                CodingPlanTier(
                    id: "legacy_pro",
                    name: "Pro(老)",
                    monthly: 20.0,
                    annualMonthly: 16.0,
                    note: "老用户保留套餐"
                ),
                CodingPlanTier(
                    id: "premium",
                    name: "Premium",
                    monthly: 30.0,
                    annualMonthly: 25.0,
                    note: "新版 X Subscription 共享池"
                ),
                CodingPlanTier(
                    id: "super",
                    name: "Super",
                    monthly: 100.0,
                    annualMonthly: 83.33,
                    note: "重度并发池"
                ),
            ]
        ),
        CodingPlanVendor(
            id: "google_ai",
            displayName: "Google One AI",
            region: .overseas,
            currency: .usd,
            billingKind: .subscription,
            integratedProviderId: "googleOne",
            aliasProviderIds: ["google_one", "google-one"],
            brandIconId: "googleOne",
            brandColor: CodingPlanBrandColor(light: "#4285f4", dark: "#669df6"),
            modelMatching: CodingPlanModelMatching(
                vendors: ["Google"],
                modelPrefixes: ["gemini-"],
                agentIds: ["antigravity"]
            ),
            planAliases: [
                "plus": ["plus", "ai_plus", "ai plus", "g1-plus-tier", "google_ai_plus"],
                "pro": ["pro", "ai_pro", "ai pro", "g1-pro-tier", "standard-tier", "google_ai_pro"],
                "ultra": ["ultra", "ai_ultra", "ai ultra", "g1-ultra-tier", "helium", "google_ai_ultra"],
            ],
            quotaRule: "含 Gemini CLI / Antigravity 双池（5h + 周）",
            priceSource: "blog.google / creditforstartups（2026）",
            tiers: [
                CodingPlanTier(
                    id: "plus",
                    name: "AI Plus",
                    monthly: 4.99,
                    annualMonthly: 4.99,
                    note: "2× 限额 + 400GB"
                ),
                CodingPlanTier(
                    id: "pro",
                    name: "AI Pro",
                    monthly: 19.99,
                    annualMonthly: 19.99,
                    note: "4× 限额 + Antigravity"
                ),
                CodingPlanTier(
                    id: "ultra",
                    name: "AI Ultra",
                    monthly: 149.99,
                    annualMonthly: 149.99,
                    note: "$99.99–$199.99/月 · 20×"
                ),
            ]
        ),
        CodingPlanVendor(
            id: "deepseek",
            displayName: "DeepSeek",
            region: .domestic,
            currency: .cny,
            billingKind: .balance,
            integratedProviderId: "deepseek",
            aliasProviderIds: [],
            brandIconId: "deepseek",
            brandColor: CodingPlanBrandColor(light: "#4d6bfe", dark: "#4d6bfe"),
            modelMatching: CodingPlanModelMatching(
                vendors: ["DeepSeek"],
                modelPrefixes: ["deepseek-"],
                agentIds: ["dsh"]
            ),
            planAliases: [:],
            quotaRule: "官方按量余额扣费（自动差分记账）",
            priceSource: "DeepSeek 官方开放平台（余额实扣）",
            tiers: []
        ),
    ]
}
