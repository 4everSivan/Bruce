import Foundation

// MARK: - StepFunCredential

/// C278: StepFun (Step Plan) 个人 API Key 凭据的规范化存储形状.
/// 多账号 record 的 `credentialJSON` 固定为 `{"api_key":"..."}` (对齐
/// Kimi / DeepSeek / Cline / OpenCode 的 API Key 模型); 旧网页登录令牌记录
/// (裸字符串或旧 token/site/is_global 形状) 统一视为 legacy, 由启动清理删除.
public enum StepFunCredential {
    /// 规范化编码为 `{"api_key":"<trimmed>"}` (sortedKeys 稳定输出).
    public static func encode(apiKey: String) -> String {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload: [String: String] = ["api_key": trimmed]
        guard let data = try? JSONSerialization.data(
            withJSONObject: payload, options: [.sortedKeys]
        ), let json = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return json
    }

    /// 从 `credentialJSON` 提取非空 API Key; 非新形状或空值返回 nil.
    public static func apiKey(from credentialJSON: String) -> String? {
        guard let data = credentialJSON.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = object["api_key"] as? String else {
            return nil
        }
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty ? nil : key
    }

    /// 是否为旧网页登录令牌记录 (非新 API Key 形状).
    public static func isLegacy(_ credentialJSON: String) -> Bool {
        apiKey(from: credentialJSON) == nil
    }
}
