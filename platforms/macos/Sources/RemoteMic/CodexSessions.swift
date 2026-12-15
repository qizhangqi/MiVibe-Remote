import Foundation
import SQLite3

/// Local addition: Codex threads that want you, for the 菜单 key while Codex
/// is in front. Read-only: the state database for each thread's unread mark,
/// its transcript for whether a turn is running.
enum CodexSessions {
    static let stateDatabase = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".codex/state_5.sqlite").path
    private static let transcriptTail: UInt64 = 64 * 1024

    static func attentionTasks(now: Date = Date()) -> [AttentionTask] {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(stateDatabase, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [] }
        sqlite3_busy_timeout(db, 200)
        // Subagent threads (thread_source guardian_review and the like) stay out of the sidebar.
        let sql = """
            SELECT t.id, t.updated_at_ms, r.first_unread_turn IS NOT NULL, t.rollout_path
            FROM threads t LEFT JOIN thread_read_receipts r ON r.thread_id = t.id
            WHERE t.archived = 0 AND t.thread_source = 'user' AND t.updated_at_ms >= ?
            """
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        sqlite3_bind_int64(statement, 1, Int64((now.timeIntervalSince1970 - StatusLight.window) * 1000))
        var tasks: [AttentionTask] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let id = sqlite3_column_text(statement, 0).map({ String(cString: $0) }) else { continue }
            let updated = Date(timeIntervalSince1970: Double(sqlite3_column_int64(statement, 1)) / 1000)
            let unread = sqlite3_column_int(statement, 2) != 0
            let transcript = sqlite3_column_text(statement, 3).map { String(cString: $0) }
            if let started = transcript.flatMap({ runningSince(transcript: $0) }) {
                tasks.append(AttentionTask(id: id, level: .working, since: started))
            } else if unread {
                tasks.append(AttentionTask(id: id, level: .unread, since: updated))
            }
        }
        return tasks
    }

    private static func runningSince(transcript path: String) -> Date? {
        let url = URL(fileURLWithPath: path)
        guard let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
              let handle = try? FileHandle(forReadingFrom: url)
        else { return nil }
        defer { try? handle.close() }
        let end = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: end > transcriptTail ? end - transcriptTail : 0)
        guard let data = try? handle.readToEnd() else { return nil }
        return CodexThreads.runningSince(transcriptTail: String(decoding: data, as: UTF8.self), modified: modified)
    }
}
