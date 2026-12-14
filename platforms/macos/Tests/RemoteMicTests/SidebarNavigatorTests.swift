import AppKit
import Testing
@testable import RemoteMic

@Suite("Sidebar task navigation")
struct SidebarNavigatorTests {
    private func entry(_ title: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> SidebarNavigator.Entry {
        .init(title: title, frame: CGRect(x: x, y: y, width: w, height: h))
    }

    @Test func onlyGrokBotAndDoubaoWorkUseTheSidebar() {
        #expect(SidebarNavigator.handles(PresetApplication.grokBot.bundleIdentifier))
        #expect(SidebarNavigator.handles(PresetApplication.doubaoWork.bundleIdentifier))
        #expect(!SidebarNavigator.handles(PresetApplication.claude.bundleIdentifier))
        #expect(!SidebarNavigator.handles(PresetApplication.codex.bundleIdentifier))
    }

    @Test func neighbourStopsAtEitherEnd() {
        #expect(SidebarNavigator.neighbour(of: 0, count: 3, forward: true) == 1)
        #expect(SidebarNavigator.neighbour(of: 1, count: 3, forward: false) == 0)
        #expect(SidebarNavigator.neighbour(of: 2, count: 3, forward: true) == nil)
        #expect(SidebarNavigator.neighbour(of: 0, count: 3, forward: false) == nil)
    }

    /// Layout read from Grok Bot on 12-13: header buttons, the bot's avatar,
    /// then the sidebar's bots in one column; the open bot is a heading.
    @Test func grokSidebarIsTheColumnOfTheOpenBot() throws {
        let buttons = [
            entry("Toggle compact sidebar", 113, 14, 18, 18),
            entry("Search", 139, 9, 27, 27),
            entry("Grok Bot", 70, 53, 73, 70),
            entry("e-mail", 9, 226, 195, 41),
            entry("Random bot", 9, 137, 195, 41),
            entry("性能优化bot", 9, 314, 195, 41),
            entry("Share", 1100, 9, 60, 27),
        ]
        let sidebar = try #require(SidebarNavigator.grokSidebar(buttons: buttons, headings: ["结论", "Random bot"]))
        #expect(sidebar.entries.map(\.title) == ["Random bot", "e-mail", "性能优化bot"])
        #expect(sidebar.current == 0)
        #expect(SidebarNavigator.grokSidebar(buttons: buttons, headings: ["结论"]) == nil)
    }

    /// Links read from Doubao Work on 12-13: fixed entries, the pinned chat,
    /// then tasks carrying the hover actions (one with an unread count).
    @Test func doubaoSidebarIsTheTaskLinks() throws {
        let links = [
            entry("工作台", 8, 115, 224, 27),
            entry("AI 同事", 8, 144, 224, 27),
            entry("和豆包工作的对话 更多", 8, 380, 224, 27),
            entry("杂事回答 归档对话 更多", 8, 516, 224, 27),
            entry("每周文档整理 1 归档对话 更多", 8, 462, 224, 27),
            entry("AI工具文档/代码权限调研及方案对比 归档对话 更多", 8, 489, 224, 27),
        ]
        let open = try #require(SidebarNavigator.doubaoSidebar(
            links: links, windowTitle: "AI工具文档/代码权限调研及方案对比 - 豆包工作"
        ))
        #expect(open.entries.map { String($0.title.prefix(1)) } == ["每", "A", "杂"])
        #expect(open.current == 1)
        // The unread count after a task's name still matches its window title.
        #expect(SidebarNavigator.doubaoSidebar(links: links, windowTitle: "每周文档整理 - 豆包工作")?.current == 0)
        #expect(SidebarNavigator.doubaoSidebar(links: links, windowTitle: "工作台 - 豆包工作") == nil)
        #expect(SidebarNavigator.doubaoSidebar(links: links, windowTitle: "豆包工作") == nil)
    }

    /// Doubao Work's window on 12-13: 1444 wide at x 178; tasks at x 186, the
    /// chat from about x 420 and the open document from about x 860.
    @Test func doubaoWalkSkipsOnlyWholeSubtreesRightOfTheSidebar() throws {
        let limit = try #require(SidebarNavigator.sidebarLimit(window: CGRect(x: 178, y: 44, width: 1444, height: 1119)))
        #expect(SidebarNavigator.isRightOfSidebar(CGRect(x: 860, y: 44, width: 760, height: 1119), limit: limit))
        #expect(SidebarNavigator.isRightOfSidebar(CGRect(x: 420, y: 44, width: 440, height: 1119), limit: limit))
        #expect(!SidebarNavigator.isRightOfSidebar(CGRect(x: 186, y: 489, width: 224, height: 27), limit: limit))
        // Containers that start at the left edge span the sidebar too.
        #expect(!SidebarNavigator.isRightOfSidebar(CGRect(x: 178, y: 44, width: 1444, height: 1119), limit: limit))
        // No frame: never skipped.
        #expect(!SidebarNavigator.isRightOfSidebar(.zero, limit: limit))
        // Grok walks everything (no limit).
        #expect(!SidebarNavigator.isRightOfSidebar(CGRect(x: 860, y: 44, width: 760, height: 1119), limit: nil))
        #expect(SidebarNavigator.sidebarLimit(window: .zero) == nil)
    }

    /// Doubao Work retitles its window up to about 1.2 s after a press; on 12-14
    /// presses faster than that pressed the same task twice.
    @Test func quickPressesContinueFromTheTaskPressedLast() {
        let tasks = [
            entry("每周文档整理 1 归档对话 更多", 8, 462, 224, 27),
            entry("AI工具文档/代码权限调研及方案对比 归档对话 更多", 8, 489, 224, 27),
            entry("杂事回答 归档对话 更多", 8, 516, 224, 27),
        ]
        // The window still shows task 0 while task 1, pressed last, loads.
        #expect(SidebarNavigator.startIndex(in: tasks, shown: 0, pressedTitle: tasks[1].title) == 1)
        #expect(SidebarNavigator.startIndex(in: tasks, shown: 0, pressedTitle: nil) == 0)
        // Opening a task can drop its unread count; then the window has caught up.
        #expect(SidebarNavigator.startIndex(in: tasks, shown: 0, pressedTitle: "每周文档整理 2 归档对话 更多") == 0)

        let doubao = PresetApplication.doubaoWork.bundleIdentifier
        let pressed = SidebarNavigator.Pressed(app: doubao, title: tasks[1].title, at: 10_000_000_000)
        #expect(SidebarNavigator.recentlyPressedTitle(pressed, app: doubao, now: 11_900_000_000) == tasks[1].title)
        #expect(SidebarNavigator.recentlyPressedTitle(pressed, app: doubao, now: 12_000_000_000) == nil)
        #expect(SidebarNavigator.recentlyPressedTitle(pressed, app: PresetApplication.grokBot.bundleIdentifier, now: 10_500_000_000) == nil)
        #expect(SidebarNavigator.recentlyPressedTitle(nil, app: doubao, now: 10_500_000_000) == nil)
    }

    @Test func taskKeysUseTheSidebarInGrokAndKeysElsewhere() {
        var routed: [(String, Bool)] = []
        var posted = 0
        let navigator: (String, Bool) -> Bool = { routed.append(($0, $1)); return SidebarNavigator.handles($0) }

        #expect(KeyboardInjector.send(
            .nextTask,
            frontmostBundleIdentifier: { PresetApplication.grokBot.bundleIdentifier },
            sidebarNavigator: navigator,
            accessibilityTrusted: { true },
            keyPoster: { _, _ in posted += 1 }
        ))
        #expect(posted == 0)
        #expect(routed.first?.0 == PresetApplication.grokBot.bundleIdentifier)
        #expect(routed.first?.1 == true)

        #expect(KeyboardInjector.send(
            .previousTask,
            frontmostBundleIdentifier: { PresetApplication.claude.bundleIdentifier },
            sidebarNavigator: navigator,
            accessibilityTrusted: { true },
            keyPoster: { _, _ in posted += 1 }
        ))
        #expect(posted == 1)
    }
}
