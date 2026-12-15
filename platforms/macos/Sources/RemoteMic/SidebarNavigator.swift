import AppKit
import ApplicationServices

/// 上一个 / 下一个任务 for apps that have no shortcut for it: read the sidebar
/// through Accessibility on the key press and press the neighbouring entry.
/// Nothing runs while idle. When the layout is not recognised it presses
/// nothing and logs why.
enum SidebarNavigator {
    struct Entry: Equatable {
        let title: String
        let frame: CGRect
    }

    /// Doubao Work appends its hover actions (and an unread count before them)
    /// to every task in the sidebar: "每周文档整理 1 归档对话 更多".
    static let doubaoTaskMarker = " 归档对话"
    static let doubaoWindowSuffix = " - 豆包工作"

    static func handles(_ bundleIdentifier: String) -> Bool {
        bundleIdentifier == PresetApplication.grokBot.bundleIdentifier
            || bundleIdentifier == PresetApplication.doubaoWork.bundleIdentifier
    }

    /// The entry to press, or nil at either end of the list (it stops there).
    static func neighbour(of current: Int, count: Int, forward: Bool) -> Int? {
        let next = current + (forward ? 1 : -1)
        return (0..<count).contains(next) ? next : nil
    }

    /// Grok Bot names the open bot in a heading. Its sidebar entries are the
    /// buttons in the same column (same x and width) as the one with that name.
    static func grokSidebar(buttons: [Entry], headings: [String]) -> (entries: [Entry], current: Int)? {
        guard let anchor = buttons.first(where: { headings.contains($0.title) }) else { return nil }
        let column = buttons
            .filter { abs($0.frame.minX - anchor.frame.minX) < 2 && abs($0.frame.width - anchor.frame.width) < 2 }
            .sorted { $0.frame.minY < $1.frame.minY }
        guard let current = column.firstIndex(of: anchor) else { return nil }
        return (column, current)
    }

    /// Doubao Work titles its window "<task> - 豆包工作"; its sidebar tasks are
    /// the links that carry the hover-action marker.
    static func doubaoSidebar(links: [Entry], windowTitle: String) -> (entries: [Entry], current: Int)? {
        guard windowTitle.hasSuffix(doubaoWindowSuffix) else { return nil }
        let task = String(windowTitle.dropLast(doubaoWindowSuffix.count))
        let tasks = links
            .filter { $0.title.contains(doubaoTaskMarker) }
            .sorted { $0.frame.minY < $1.frame.minY }
        guard let current = tasks.firstIndex(where: {
            let name = $0.title.components(separatedBy: doubaoTaskMarker)[0]
            return name == task || name.hasPrefix(task + " ")  // " 1": unread count
        }) else { return nil }
        return (tasks, current)
    }

    /// The entry pressed last. The app shows it only once it has loaded it
    /// (Doubao Work takes up to about 1.2 s), so a press within `pressedHold`
    /// continues from it instead of pressing it again.
    struct Pressed: Equatable {
        let app: String
        let title: String
        let at: UInt64  // uptime nanoseconds
    }
    static let pressedHold: UInt64 = 2_000_000_000

    static func recentlyPressedTitle(_ pressed: Pressed?, app: String, now: UInt64) -> String? {
        guard let pressed, pressed.app == app, now - pressed.at < pressedHold else { return nil }
        return pressed.title
    }

    /// Where to step from: the entry pressed last while it is still in the list,
    /// else the one the app shows as open.
    static func startIndex(in entries: [Entry], shown: Int, pressedTitle: String?) -> Int {
        pressedTitle.flatMap { title in entries.firstIndex { $0.title == title } } ?? shown
    }

    /// Presses run one at a time, so `lastPressed` is only touched on this queue.
    private static let queue = DispatchQueue(label: "SidebarNavigator", qos: .userInitiated)
    private static var lastPressed: Pressed?

    /// Debug aid, on while `defaults write com.mivibe.remote debugSidebarDump -bool true`:
    /// the 菜单 key writes the left part of the app's window (its sidebar) as a
    /// tree to ~/Library/Logs/RemoteMic/sidebar-<app>.txt, with every attribute
    /// that could mark a task unread or running.
    static let dumpSetting = "debugSidebarDump"

    static func dumpSidebar(bundleIdentifier: String) -> Bool {
        guard UserDefaults.standard.bool(forKey: dumpSetting), handles(bundleIdentifier),
              let pid = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
                  .first?.processIdentifier
        else { return false }
        queue.async {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            guard let window = attribute(app, kAXFocusedWindowAttribute) else {
                AppLogger.shared.write("SIDEBAR DUMP app=\(bundleIdentifier) result=no_window")
                return
            }
            let windowFrame = frame(of: window as! AXUIElement)
            var lines = ["window \(attribute(window as! AXUIElement, kAXTitleAttribute) as? String ?? "") \(windowFrame)"]
            var visited = 0
            func text(_ element: AXUIElement, _ name: String) -> String {
                guard let value = attribute(element, name) else { return "" }
                if let string = value as? String { return string }
                if let strings = value as? [String] { return strings.joined(separator: ".") }
                if let number = value as? NSNumber { return number.stringValue }
                return ""
            }
            func walk(_ element: AXUIElement, depth: Int) {
                visited += 1
                guard visited <= 6000, depth <= 40 else { return }
                let box = frame(of: element)
                if box.width > 0, box.minX >= windowFrame.minX + 420 { return }
                let fields = [
                    ("sub", text(element, kAXSubroleAttribute)), ("t", text(element, kAXTitleAttribute)),
                    ("d", text(element, kAXDescriptionAttribute)), ("v", String(text(element, kAXValueAttribute).prefix(80))),
                    ("help", text(element, kAXHelpAttribute)), ("id", text(element, "AXIdentifier")),
                    ("cls", text(element, "AXDOMClassList")), ("sel", text(element, kAXSelectedAttribute)),
                ].filter { !$0.1.isEmpty }.map { "\($0.0)=\($0.1)" }.joined(separator: " ")
                let origin = "\(Int(box.minX - windowFrame.minX)),\(Int(box.minY - windowFrame.minY))"
                lines.append(String(repeating: " ", count: depth)
                    + "\(text(element, kAXRoleAttribute)) [\(origin) \(Int(box.width))x\(Int(box.height))] \(fields)")
                for child in (attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
                    walk(child, depth: depth + 1)
                }
            }
            walk(window as! AXUIElement, depth: 0)
            let file = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Logs/RemoteMic/sidebar-\(bundleIdentifier).txt")
            let written = (try? lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)) != nil
            AppLogger.shared.write("SIDEBAR DUMP app=\(bundleIdentifier) elements=\(visited) written=\(written)")
        }
        return true
    }

    /// 菜单 in Grok Bot: press the next bot that wants you, in the order the
    /// other apps use (AttentionQueue). Only touched on `queue`.
    private static var lastGrokJump: AttentionTask?

    static func jumpToNextGrokTask() -> Bool {
        let bundleIdentifier = PresetApplication.grokBot.bundleIdentifier
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
            .first?.processIdentifier
        else { return false }
        queue.async {
            let start = DispatchTime.now().uptimeNanoseconds
            let result = pressNextGrokTask(pid: pid)
            let end = DispatchTime.now().uptimeNanoseconds
            AppLogger.shared.write("GROK BOT \(result) ms=\((end - start) / 1_000_000)")
        }
        return true
    }

    private static func pressNextGrokTask(pid: pid_t) -> String {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        guard let window = attribute(app, kAXFocusedWindowAttribute) else { return "no_window" }
        var rows: [(label: String, element: AXUIElement)] = []
        var showing: String?
        var queue = [window as! AXUIElement]
        var index = 0
        while index < queue.count, index < 3000 {
            let element = queue[index]
            index += 1
            let role = attribute(element, kAXRoleAttribute) as? String
            // The open bot's chat: note its name, skip its transcript.
            if attribute(element, kAXSubroleAttribute) as? String == "AXLandmarkMain" {
                showing = attribute(element, kAXTitleAttribute) as? String
                continue
            }
            if role == kAXButtonRole,
               let classes = attribute(element, "AXDOMClassList") as? [String], classes.contains("sand-agent-item"),
               let label = attribute(element, kAXDescriptionAttribute) as? String, !label.isEmpty {
                rows.append((label, element))
                continue
            }
            queue.append(contentsOf: (attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? [])
        }
        let tasks = GrokSidebar.tasks(labels: rows.map(\.label))
        guard let task = AttentionQueue.next(after: lastGrokJump, showing: showing, in: tasks) else {
            return "none_waiting rows=\(rows.count) showing=\(showing ?? "none")"
        }
        guard let row = rows.first(where: { GrokSidebar.name(label: $0.label) == task.id }) else { return "not_found" }
        let pressed = AXUIElementPerformAction(row.element, kAXPressAction as CFString)
        guard pressed == .success else { return "press_failed \(pressed.rawValue)" }
        lastGrokJump = task
        return "pressed level=\(task.level) waiting=\(tasks.count) rows=\(rows.count) visited=\(index)"
    }

    /// Returns false when the app is not one this navigator handles.
    static func navigate(bundleIdentifier: String, forward: Bool) -> Bool {
        guard handles(bundleIdentifier),
              let pid = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
                  .first?.processIdentifier
        else { return false }
        queue.async {
            let start = DispatchTime.now().uptimeNanoseconds
            let (result, pressedTitle) = pressNeighbour(
                pid: pid, bundleIdentifier: bundleIdentifier, forward: forward,
                lastPressedTitle: recentlyPressedTitle(lastPressed, app: bundleIdentifier, now: start)
            )
            let end = DispatchTime.now().uptimeNanoseconds
            if let pressedTitle { lastPressed = Pressed(app: bundleIdentifier, title: pressedTitle, at: end) }
            AppLogger.shared.write(
                "TASK NAV action=\(forward ? "nextTask" : "previousTask") app=\(bundleIdentifier) via=sidebar result=\(result) ms=\((end - start) / 1_000_000)"
            )
        }
        return true
    }

    /// Returns the log result and, when an entry was pressed, its title.
    private static func pressNeighbour(
        pid: pid_t, bundleIdentifier: String, forward: Bool, lastPressedTitle: String?
    ) -> (String, String?) {
        let app = AXUIElementCreateApplication(pid)
        // Electron builds its web accessibility tree only when a client asks.
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        guard let window = attribute(app, kAXFocusedWindowAttribute) else { return ("no_window", nil) }
        let isGrok = bundleIdentifier == PresetApplication.grokBot.bundleIdentifier
        // Grok's open-bot heading sits mid-window, so only Doubao can skip the right side.
        let (elements, visited) = collect(
            in: window as! AXUIElement,
            skippingRightOf: isGrok ? nil : sidebarLimit(window: frame(of: window as! AXUIElement))
        )
        let sidebar: (entries: [Entry], current: Int)?
        if isGrok {
            sidebar = grokSidebar(
                buttons: elements.filter { $0.role == kAXButtonRole }.map(\.entry),
                headings: elements.filter { $0.role == "AXHeading" }.map(\.entry.title)
            )
        } else {
            sidebar = doubaoSidebar(
                links: elements.filter { $0.role == "AXLink" }.map(\.entry),
                windowTitle: attribute(window as! AXUIElement, kAXTitleAttribute) as? String ?? ""
            )
        }
        guard let sidebar else { return ("not_found visited=\(visited)", nil) }
        let from = startIndex(in: sidebar.entries, shown: sidebar.current, pressedTitle: lastPressedTitle)
        let note = from == sidebar.current ? "" : " from=last_press"
        guard let target = neighbour(of: from, count: sidebar.entries.count, forward: forward) else {
            return ("at_end\(note) visited=\(visited)", nil)
        }
        let entry = sidebar.entries[target]
        guard let element = elements.first(where: { $0.entry == entry })?.element else {
            return ("not_found visited=\(visited)", nil)
        }
        let pressed = AXUIElementPerformAction(element, kAXPressAction as CFString)
        guard pressed == .success else { return ("press_failed \(pressed.rawValue) visited=\(visited)", nil) }
        return ("pressed \(target + 1)/\(sidebar.entries.count)\(note) visited=\(visited)", entry.title)
    }

    private struct Found {
        let element: AXUIElement
        let role: String
        let entry: Entry
    }

    /// Sidebar entries start at the window's left edge (Doubao's at about +8 pt)
    /// and the panes beside them at about +240 pt, whatever the window's width.
    static func sidebarLimit(window: CGRect) -> CGFloat? {
        window.width > 0 ? window.minX + 120 : nil
    }

    /// Whole subtrees right of the sidebar (chat, open document) are not walked.
    /// An element without a frame is always walked.
    static func isRightOfSidebar(_ frame: CGRect, limit: CGFloat?) -> Bool {
        guard let limit else { return false }
        return frame.width > 0 && frame.minX >= limit
    }

    /// Breadth-first walk of the window, keeping only titled buttons, links and headings.
    private static func collect(in window: AXUIElement, skippingRightOf limit: CGFloat?) -> (found: [Found], visited: Int) {
        let names = [kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXPositionAttribute,
                     kAXSizeAttribute, kAXChildrenAttribute] as CFArray
        var queue = [window]
        var index = 0
        var found: [Found] = []
        while index < queue.count, index < 6000 {
            let element = queue[index]
            index += 1
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, names, [], &values) == .success,
                  let list = values as? [AnyObject], list.count == 6
            else { continue }
            var origin = CGPoint.zero
            var size = CGSize.zero
            if CFGetTypeID(list[3]) == AXValueGetTypeID() { AXValueGetValue(list[3] as! AXValue, .cgPoint, &origin) }
            if CFGetTypeID(list[4]) == AXValueGetTypeID() { AXValueGetValue(list[4] as! AXValue, .cgSize, &size) }
            let frame = CGRect(origin: origin, size: size)
            if isRightOfSidebar(frame, limit: limit) { continue }
            if let children = list[5] as? [AXUIElement] { queue.append(contentsOf: children) }
            guard let role = list[0] as? String, ["AXButton", "AXLink", "AXHeading"].contains(role) else { continue }
            let title = (list[1] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (list[2] as? String) ?? ""
            guard !title.isEmpty else { continue }
            found.append(Found(element: element, role: role, entry: Entry(title: title, frame: frame)))
        }
        return (found, index)
    }

    private static func frame(of element: AXUIElement) -> CGRect {
        var origin = CGPoint.zero
        var size = CGSize.zero
        if let value = attribute(element, kAXPositionAttribute) { AXValueGetValue(value as! AXValue, .cgPoint, &origin) }
        if let value = attribute(element, kAXSizeAttribute) { AXValueGetValue(value as! AXValue, .cgSize, &size) }
        return CGRect(origin: origin, size: size)
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
}
