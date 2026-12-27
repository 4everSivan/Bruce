import Foundation

// MARK: - SubscriptionCredentialAccount

/// 订阅 provider 的 Keychain account 键. 当前 service 为
/// com.bruce.dashboard.credentials.v2; 无配置时只在用户主动迁移中读取旧 service.
public enum SubscriptionCredentialAccount {
    /// Kimi For Coding API key 字符串
    public static let kimiAPIKey = "kimi:api-key"
    /// DeepSeek API key 字符串
    public static let deepseekAPIKey = "deepseek:api-key"
    /// 火山引擎 AccessKey 字符串
    public static let volcengineAccessKey = "volcengine:ak"
    /// 火山引擎 SecretKey 字符串
    public static let volcengineSecretKey = "volcengine:sk"
    /// 智谱 API key 字符串 (id.secret 形式)
    public static let zhipuAPIKey = "zhipu:api-key"
    /// 智谱推理 Base URL (国内站 open.bigmodel.cn 或国外站 api.z.ai)
    public static let zhipuBaseURL = "zhipu:base-url"
    /// CC Switch 同构 JSON {"accounts": {id: {email, refresh_token, access_token, id_token}}}
    public static let codexAccounts = "codex:accounts"
    /// Codex 当前账号 id 字符串
    public static let codexActiveAccount = "codex:active-account"
    /// Claude 手动导入凭证: claudeAiOauth 同构 JSON (Phase 2)
    public static let claudeOAuth = "claude:oauth"
    /// Grok 手动导入凭证: scope 映射同构 JSON (Phase 2)
    public static let grokOAuth = "grok:oauth"
    /// OpenCode 手动导入凭证: {"access_token", "refresh_token", "expiry"} JSON
    public static let opencodeGoOAuth = "opencode-go:oauth"
    /// StepFun (Step Plan) 旧版单条网页登录令牌槽 (C278 起仅用于清理, 不再写入)
    public static let stepfunToken = "stepfun:token"
    /// TypeSafe Jev API key 字符串
    public static let jevAPIKey = "jev:api-key"
    /// Cline / ClinePass API key 字符串 (app.cline.bot Settings > API Keys 创建)
    public static let clineAPIKey = "cline:api-key"
    /// Grok Bot 独立 PKCE OAuth 多账号凭证槽 (T40 / design/02 规则 18; 沿用账户索引键名)
    public static let grokBotAccount = "grok-bot:account"
    /// Ollama 旧/单条 API Key 槽 (T41; 运行时走多账号裸 key 库)
    public static let ollamaAPIKey = "ollama:api-key"
    /// Google One AI 多账号凭据槽 (T63 / design/02 规则 22)
    public static let googleOneAccount = "google-one:account"
}

/// Codex 旧 Keychain 键别名 (旧键只供迁移读取; 其余 v2 键直接经 CodexCredentialKeys 引用).
extension SubscriptionCredentialAccount {
    public static let codexLegacyAccounts = CodexCredentialKeys.legacyAccounts
}
