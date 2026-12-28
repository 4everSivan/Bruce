import Foundation

// MARK: - APIKeyFieldDescriptor

/// 单个凭证输入框的描述 (API key / AK / SK 共用同一组件).
package struct APIKeyFieldDescriptor: Identifiable, Sendable {
    package let id: String // 取值键, 如 "apiKey" / "accessKey" / "secretKey"
    package let label: String // 字段标题, 显示在输入框上方
    package let placeholder: String
    package let accessibilityLabel: String
    package let isOptional: Bool

    init(
        id: String,
        label: String,
        placeholder: String,
        accessibilityLabel: String,
        isOptional: Bool = false
    ) {
        self.id = id
        self.label = label
        self.placeholder = placeholder
        self.accessibilityLabel = accessibilityLabel
        self.isOptional = isOptional
    }
}

// MARK: - APIKeyForm

/// API Key 类服务的录入与编辑规则 (C320): 有哪些输入框, 填的内容存成什么, 编辑时哪些沿用原值.
/// 界面只负责画输入框; 写入凭据文件与在线校验由 App 层统一执行.
package struct APIKeyForm: Sendable {
    /// 输入框取值, 键为 `APIKeyFieldDescriptor.id`; 智谱另带 `baseURL`.
    package typealias Values = [String: String]

    package enum Entry: Sendable, Equatable {
        /// 还没填全: 只提示, 不改变服务状态.
        case incomplete(message: String)
        /// 格式不对: 服务记为校验未通过.
        case rejected(SubscriptionVerificationStatus)
        case ready(accountID: String, credentialJSON: String)
    }

    /// 编辑页提交的改动, 均已去首尾空白; 空串表示没有填写.
    package struct Edit: Sendable {
        package let key: String
        package let secret: String
        package let workspaceID: String
        package let zhipuSiteIsCN: Bool

        package init(key: String, secret: String, workspaceID: String, zhipuSiteIsCN: Bool) {
            self.key = key
            self.secret = secret
            self.workspaceID = workspaceID
            self.zhipuSiteIsCN = zhipuSiteIsCN
        }
    }

    package enum EditOutcome: Sendable, Equatable {
        /// 凭证没有变化, 只需处理名称.
        case unchanged
        case incomplete(message: String)
        /// 用这组取值重新保存.
        case save(Values)
    }

    package let fields: [APIKeyFieldDescriptor]
    package let encode: @Sendable (Values) -> Entry
    package let merge: @Sendable (_ storedCredentialJSON: String?, Edit) -> EditOutcome

    /// 以一把 API Key 为主的表单: 编辑时填了新密钥才重新保存.
    static func singleKey(
        placeholder: String,
        accessibilityLabel: String,
        extraFields: [APIKeyFieldDescriptor] = [],
        merge: @escaping @Sendable (String?, Edit) -> EditOutcome = { _, edit in
            edit.key.isEmpty ? .unchanged : .save(["apiKey": edit.key])
        },
        encode: @escaping @Sendable (_ key: String, Values) -> Entry
    ) -> APIKeyForm {
        let field = APIKeyFieldDescriptor(
            id: "apiKey", label: "API Key",
            placeholder: placeholder, accessibilityLabel: accessibilityLabel
        )
        return APIKeyForm(
            fields: [field] + extraFields,
            encode: { encode($0.trimmed("apiKey"), $0) },
            merge: merge
        )
    }
}

extension APIKeyForm.Entry {
    /// 格式校验通过才可保存.
    static func checked(
        _ status: SubscriptionVerificationStatus, accountID: String, credentialJSON: String
    ) -> APIKeyForm.Entry {
        status == .ok ? .ready(accountID: accountID, credentialJSON: credentialJSON) : .rejected(status)
    }
}

extension APIKeyForm.Values {
    func trimmed(_ field: String) -> String {
        (self[field] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - ZhipuSite

/// 智谱个人版的两个站点.
package enum ZhipuSite {
    package static func baseURL(isCN: Bool) -> String {
        isCN ? "https://open.bigmodel.cn/api/paas/v4" : "https://api.z.ai/api/paas/v4"
    }
}
