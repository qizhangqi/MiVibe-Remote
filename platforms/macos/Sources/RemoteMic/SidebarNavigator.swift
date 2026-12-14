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

    /// Returns false when the app is not one this navigator handles.
    static func navigate(bundleIdentifier: String, forward: Bool) -> Bool {
        guard handles(bundleIdentifier),
              let pid = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
                  .first?.processIdentifier
        else { return false }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = pressNeighbour(pid: pid, bundleIdentifier: bundleIdentifier, forward: forward)
            AppLogger.shared.write(
                "TASK NAV action=\(forward ? "nextTask" : "previousTask") app=\(bundleIdentifier) via=sidebar result=\(result)"
            )
        }
        return true
    }

    private static func pressNeighbour(pid: pid_t, bundleIdentifier: String, forward: Bool) -> String {
        let app = AXUIElementCreateApplication(pid)
        // Electron builds its web accessibility tree only when a client asks.
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        guard let window = attribute(app, kAXFocusedWindowAttribute) else { return "no_window" }
        let elements = collect(in: window as! AXUIElement)
        let sidebar: (entries: [Entry], current: Int)?
        if bundleIdentifier == PresetApplication.grokBot.bundleIdentifier {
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
        guard let sidebar else { return "not_found" }
        guard let target = neighbour(of: sidebar.current, count: sidebar.entries.count, forward: forward) else {
            return "at_end"
        }
        let entry = sidebar.entries[target]
        guard let element = elements.first(where: { $0.entry == entry })?.element else { return "not_found" }
        let pressed = AXUIElementPerformAction(element, kAXPressAction as CFString)
        return pressed == .success ? "pressed \(target + 1)/\(sidebar.entries.count)" : "press_failed \(pressed.rawValue)"
    }

    private struct Found {
        let element: AXUIElement
        let role: String
        let entry: Entry
    }

    /// Breadth-first walk of the window, keeping only titled buttons, links and headings.
    private static func collect(in window: AXUIElement) -> [Found] {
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
            if let children = list[5] as? [AXUIElement] { queue.append(contentsOf: children) }
            guard let role = list[0] as? String, ["AXButton", "AXLink", "AXHeading"].contains(role) else { continue }
            let title = (list[1] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (list[2] as? String) ?? ""
            guard !title.isEmpty else { continue }
            var origin = CGPoint.zero
            var size = CGSize.zero
            if CFGetTypeID(list[3]) == AXValueGetTypeID() { AXValueGetValue(list[3] as! AXValue, .cgPoint, &origin) }
            if CFGetTypeID(list[4]) == AXValueGetTypeID() { AXValueGetValue(list[4] as! AXValue, .cgSize, &size) }
            found.append(Found(element: element, role: role, entry: Entry(title: title, frame: CGRect(origin: origin, size: size))))
        }
        return found
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
}
