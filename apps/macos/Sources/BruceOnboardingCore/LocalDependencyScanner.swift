import Foundation

// MARK: - LocalDependencyScanPaths

/// 扫描所需的全部本机路径, 显式注入, 不存在读取真实用户目录的隐式全局状态.
public struct LocalDependencyScanPaths: Sendable {
    /// 会话目录候选: 展示名 (不含完整路径) 和目录 URL.
    public struct SessionDirectory: Sendable, Equatable {
        public let displayName: String
        public let url: URL

        public init(displayName: String, url: URL) {
            self.displayName = displayName
            self.url = url
        }
    }

    public var sessionDirectories: [SessionDirectory]

    public init(sessionDirectories: [SessionDirectory] = []) {
        self.sessionDirectories = sessionDirectories
    }

    /// 基于显式传入的 home 目录构造标准候选集合.
    /// 调用方负责提供 home; 本函数不隐式读取真实用户目录.
    public static func standard(home: URL) -> LocalDependencyScanPaths {
        LocalDependencyScanPaths(
            sessionDirectories: [
                SessionDirectory(
                    displayName: "Kimi Work",
                    url: home.appendingPathComponent(
                        "Library/Application Support/kimi-desktop"
                    )
                ),
                SessionDirectory(
                    displayName: "Kimi Code CLI",
                    url: home.appendingPathComponent(".kimi-code/sessions")
                ),
                SessionDirectory(
                    displayName: "Claude Code",
                    url: home.appendingPathComponent(".claude/projects")
                ),
                SessionDirectory(
                    displayName: "Codex CLI",
                    url: home.appendingPathComponent(".codex/sessions")
                ),
                // opencode 会话库 (db 文件, agent 用量只读来源)
                SessionDirectory(
                    displayName: "OpenCode",
                    url: home.appendingPathComponent(
                        ".local/share/opencode/opencode.db"
                    )
                ),
                // Pi (badlogic 终端 agent) 会话目录
                SessionDirectory(
                    displayName: "Pi",
                    url: home.appendingPathComponent(".pi/agent/sessions")
                ),
                // ZCode CLI 会话库 (db 文件, agent 用量只读来源, 与 opencode 同构)
                SessionDirectory(
                    displayName: "ZCode",
                    url: home.appendingPathComponent(".zcode/cli/db/db.sqlite")
                ),
                // CodeBuddy CLI 会话树 (jsonl 目录, agent 用量只读来源)
                SessionDirectory(
                    displayName: "CodeBuddy",
                    url: home.appendingPathComponent(".codebuddy/projects")
                ),
                // DSH (DeepSeek Harness) 会话树 (jsonl 目录, agent 用量只读来源, C189)
                SessionDirectory(
                    displayName: "DSH",
                    url: home.appendingPathComponent(".dsh/sessions")
                ),
                // Antigravity CLI / IDE 双根 (同一 Agent 统一计量, 两个 root 都可缺省)
                SessionDirectory(
                    displayName: "Antigravity CLI",
                    url: home.appendingPathComponent(".gemini/antigravity-cli/brain")
                ),
                SessionDirectory(
                    displayName: "Antigravity IDE",
                    url: home.appendingPathComponent(".gemini/antigravity/brain")
                ),
            ]
        )
    }
}

// MARK: - LocalDependencyScanner

/// 异步, 非 MainActor 的本机只读扫描服务.
/// 扫描各 Agent 会话目录与会话文件的存在性.
/// 不检查 gh 登录态 (属于 ProviderConnectionVerifier), 不发出任何网络请求.
public struct LocalDependencyScanner: Sendable {
    private let paths: LocalDependencyScanPaths

    public init(paths: LocalDependencyScanPaths) {
        self.paths = paths
    }

    /// 执行完整本机扫描, 返回所有探测项.
    public func scan() async -> [DependencyProbe] {
        scanSessionDirectories()
    }

    /// 扫描会话目录存在性, 只读.
    /// opencode / zcode 会话源是 db 文件而非目录, 按文件存在性判断.
    public func scanSessionDirectories() -> [DependencyProbe] {
        paths.sessionDirectories.map { candidate in
            var isDirectory: ObjCBool = false
            let fm = FileManager.default
            let exists = fm.fileExists(atPath: candidate.url.path, isDirectory: &isDirectory)
                && isDirectory.boolValue
                // opencode / zcode 会话库是文件: 文件存在即视为可用
                || (!isDirectory.boolValue && fm.fileExists(atPath: candidate.url.path))
            return DependencyProbe(
                kind: .sessionDirectory,
                status: exists ? .available : .missing,
                detail: candidate.displayName
            )
        }
    }
}
