import Foundation

/// Local addition: what the 主页 and 菜单 keys need to know about Claude's
/// sessions and Codex's threads. Tests swap in fixed answers.
struct AttentionControl {
    /// Claude sessions that want you, by desktop session id (local_…).
    var claudeTasks: () -> [AttentionTask]
    /// The desktop session you last opened in Claude.
    var claudeShowing: () -> String?
    /// Codex threads that want you, by thread id.
    var codexTasks: () -> [AttentionTask] = { [] }
    /// Presses the next Grok bot that wants you; false when Grok is not running.
    var grokJump: () -> Bool = { false }
    /// Writes the front app's sidebar to a file when the debug setting is on.
    var dumpSidebar: (String) -> Bool = { _ in false }

    static let live = AttentionControl(
        claudeTasks: { ClaudeSessions.attentionTasks() },
        claudeShowing: { ClaudeSessions.lastFocused() },
        codexTasks: { CodexSessions.attentionTasks() },
        grokJump: { SidebarNavigator.jumpToNextGrokTask() },
        dumpSidebar: { SidebarNavigator.dumpSidebar(bundleIdentifier: $0) }
    )
}

/// Reads the status light (~/.claude/status-light), Claude's session files and
/// Claude's log. The status light names sessions by Claude Code session id;
/// Claude's links take the desktop id (local_…), and each desktop session file
/// records the Claude Code session it runs as `cliSessionId`.
enum ClaudeSessions {
    private static let home = FileManager.default.homeDirectoryForCurrentUser
    static let statusLightDirectory = home.appendingPathComponent(".claude/status-light/sessions")
    static let desktopSessionsDirectory = home.appendingPathComponent(
        "Library/Application Support/Claude/claude-code-sessions"
    )
    static let logFile = home.appendingPathComponent("Library/Logs/Claude/main.log")
    private static let logTail: UInt64 = 512 * 1024
    /// Desktop session files untouched for longer belong to sessions the status light has dropped.
    private static let desktopWindow: TimeInterval = 24 * 3600

    private struct DesktopSession {
        let modified: Date
        let cliSessionId: String?
        let archived: Bool
    }

    private static var desktopSessions: [URL: DesktopSession] = [:]
    private static let lock = NSLock()

    /// Parses the session files once in the background, so the first press is quick.
    static func warm() {
        DispatchQueue.global(qos: .utility).async { _ = desktopSessionIds() }
    }

    static func attentionTasks(now: Date = Date()) -> [AttentionTask] {
        let tasks = StatusLight.tasks(files: statusLightFiles(), now: now)
        guard !tasks.isEmpty else { return [] }
        let desktopIds = desktopSessionIds(now: now)
        return tasks.compactMap { task in
            desktopIds[task.id].map { AttentionTask(id: $0, level: task.level, since: task.since) }
        }
    }

    static func lastFocused() -> String? {
        guard let handle = try? FileHandle(forReadingFrom: logFile) else { return nil }
        defer { try? handle.close() }
        let end = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: end > logTail ? end - logTail : 0)
        guard let data = try? handle.readToEnd() else { return nil }
        return ClaudeLink.lastFocusedSession(inLog: String(decoding: data, as: UTF8.self))
    }

    private static func statusLightFiles() -> [(name: String, firstLine: String, modified: Date)] {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: statusLightDirectory, includingPropertiesForKeys: Array(keys)
        )) ?? []
        return urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
                  let modified = values.contentModificationDate,
                  let text = try? String(contentsOf: url, encoding: .utf8)
            else { return nil }
            return (url.lastPathComponent, String(text.prefix { $0 != "\n" }), modified)
        }
    }

    /// Claude Code session id → desktop session id, archived sessions left out.
    /// A session file is parsed again only when it changed.
    private static func desktopSessionIds(now: Date = Date()) -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        guard let walker = FileManager.default.enumerator(
            at: desktopSessionsDirectory, includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return [:] }
        var seen: [URL: DesktopSession] = [:]
        var ids: [String: String] = [:]
        for case let url as URL in walker {
            let name = url.lastPathComponent
            guard name.hasPrefix("local_"), name.hasSuffix(".json"),
                  let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  now.timeIntervalSince(modified) <= desktopWindow
            else { continue }
            let session: DesktopSession
            if let cached = desktopSessions[url], cached.modified == modified {
                session = cached
            } else {
                let object = (try? Data(contentsOf: url)).flatMap {
                    try? JSONSerialization.jsonObject(with: $0) as? [String: Any]
                }
                session = DesktopSession(
                    modified: modified,
                    cliSessionId: object?["cliSessionId"] as? String,
                    archived: object?["isArchived"] as? Bool ?? false
                )
            }
            seen[url] = session
            if let cli = session.cliSessionId, !session.archived {
                ids[cli] = String(name.dropLast(".json".count))
            }
        }
        desktopSessions = seen
        return ids
    }
}
