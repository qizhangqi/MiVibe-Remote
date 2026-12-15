import AppKit
import Foundation
import Testing
@testable import RemoteMic

@Suite("Remote buttons")
struct RemoteButtonsTests {
    @Test func presetApplicationsHaveExpectedNamesAndBundleIdentifiers() {
        let mappings = Dictionary(uniqueKeysWithValues: PresetApplication.allCases.map {
            ($0.displayName, $0.bundleIdentifier)
        })
        #expect(mappings == [
            "MiVibe Remote": "com.mivibe.remote",
            "Codex": "com.openai.codex",
            "WorkBuddy": "com.workbuddy.workbuddy",
            "Claude": "com.anthropic.claudefordesktop",
            "cmux": "com.cmuxterm.app",
            "微信": "com.tencent.xinWeChat",
            "Cursor": "com.todesktop.230313mzl4w4u92",
            "Xcode": "com.apple.dt.Xcode",
            "Slack": "com.tinyspeck.slackmacgap",
            "企业微信": "com.tencent.WeWorkMac",
            "网易云音乐": "com.netease.163music",
            "Chrome": "com.google.Chrome",
            "Chrome Beta": "com.google.Chrome.beta",
            "Safari": "com.apple.Safari",
            "Zed": "dev.zed.Zed",
            "豆包工作": "com.work.pc.doubao",
            "Grok Bot": "com.anysphere.sand",
        ])
        #expect(Set(ButtonAction.allCases.compactMap(\.presetApplication)) == Set(PresetApplication.allCases))
    }

    @Test func remoteMicApplicationActionIsAlwaysAvailable() {
        #expect(PresetApplication.installedBundleIdentifiers.contains(
            PresetApplication.remoteMic.bundleIdentifier
        ))
        #expect(ButtonAction.pickerActions(
            installedBundleIdentifiers: PresetApplication.installedBundleIdentifiers,
            current: .escape
        ).contains(.openRemoteMic))
        #expect(ButtonAction.openRemoteMic.displayName == "打开 MiVibe Remote")
    }

    @Test func pickerHidesUnavailableApplicationsAndPreservesCurrentMissingSelection() {
        let installed = Set([PresetApplication.codex.bundleIdentifier])
        let normalSelection = ButtonAction.pickerActions(
            installedBundleIdentifiers: installed,
            current: .escape
        )
        #expect(normalSelection.contains(.openCodex))
        #expect(!normalSelection.contains(.openClaude))

        let missingSelection = ButtonAction.pickerActions(
            installedBundleIdentifiers: installed,
            current: .openClaude
        )
        #expect(missingSelection.contains(.openClaude))
        #expect(!missingSelection.contains(.openXcode))
    }

    @Test func applicationActionsNeverRepeat() {
        let applicationActions = ButtonAction.allCases.filter { $0.presetApplication != nil }
        #expect(applicationActions.count == PresetApplication.allCases.count)
        #expect(applicationActions.allSatisfy { !$0.allowsRepeat })
        #expect(!ButtonAction.cyclePreset.allowsRepeat)
        #expect(!ButtonAction.cycleAIApps.allowsRepeat)
        #expect(ButtonAction.scrollUp.allowsRepeat)
        #expect(ButtonAction.scrollDown.allowsRepeat)
        #expect(ButtonAction.previousTask.allowsRepeat)
        #expect(ButtonAction.nextTask.allowsRepeat)
    }

    @Test func taskNavigationUsesTheSidebarChordOnlyInChatGPT() {
        let commandOption: CGEventFlags = [.maskCommand, .maskAlternate]
        let commandShift: CGEventFlags = [.maskCommand, .maskShift]
        #expect(KeyboardInjector.taskNavigationFlags(frontmost: PresetApplication.codex.bundleIdentifier) == commandOption)
        #expect(KeyboardInjector.taskNavigationFlags(frontmost: PresetApplication.claude.bundleIdentifier) == commandShift)
        #expect(KeyboardInjector.taskNavigationFlags(frontmost: PresetApplication.chromeBeta.bundleIdentifier) == commandShift)
        #expect(KeyboardInjector.taskNavigationFlags(frontmost: nil) == commandShift)
        #expect(ButtonAction.previousTask.displayName == "上一个任务")
        #expect(ButtonAction.nextTask.displayName == "下一个任务")
    }

    @Test func taskNavigationPostsBracketKeysForTheFrontmostApp() {
        var posted: [(CGKeyCode, CGEventFlags)] = []
        let poster: KeyboardInjector.KeyPoster = { posted.append(($0, $1)) }

        #expect(KeyboardInjector.send(
            .nextTask,
            frontmostBundleIdentifier: { PresetApplication.codex.bundleIdentifier },
            accessibilityTrusted: { true },
            keyPoster: poster
        ))
        #expect(KeyboardInjector.send(
            .previousTask,
            frontmostBundleIdentifier: { PresetApplication.chromeBeta.bundleIdentifier },
            accessibilityTrusted: { true },
            keyPoster: poster
        ))
        #expect(posted.count == 2)
        #expect(posted.first?.0 == 30)
        #expect(posted.first?.1 == [.maskCommand, .maskAlternate])
        #expect(posted.last?.0 == 33)
        #expect(posted.last?.1 == [.maskCommand, .maskShift])
        // Like every key action, it needs Accessibility to post anything.
        #expect(!KeyboardInjector.send(.nextTask, accessibilityTrusted: { false }, keyPoster: poster))
        #expect(posted.count == 2)
    }

    @Test func aiAppCycleFollowsTheChosenOrder() {
        #expect(AIAppCycle.order == [.claude, .grokBot, .codex, .doubaoWork, .chromeBeta])
        #expect(ButtonAction.cycleAIApps.displayName == "轮换打开 AI App")
    }

    @Test func aiAppCycleMovesToTheNextRunningAppAndWraps() {
        let all = Set(AIAppCycle.order.map(\.bundleIdentifier))
        let id = { (application: PresetApplication) in application.bundleIdentifier }

        #expect(AIAppCycle.next(frontmost: id(.claude), running: all) == .grokBot)
        #expect(AIAppCycle.next(frontmost: id(.codex), running: all) == .doubaoWork)
        #expect(AIAppCycle.next(frontmost: id(.chromeBeta), running: all) == .claude)
        // Not in the order (or nothing frontmost): start from the first.
        #expect(AIAppCycle.next(frontmost: "com.apple.finder", running: all) == .claude)
        #expect(AIAppCycle.next(frontmost: nil, running: all) == .claude)
    }

    @Test func aiAppCycleSkipsAppsThatAreNotRunning() {
        let id = { (application: PresetApplication) in application.bundleIdentifier }
        let running = Set([id(.claude), id(.codex), "com.apple.finder"])

        #expect(AIAppCycle.next(frontmost: id(.claude), running: running) == .codex)
        #expect(AIAppCycle.next(frontmost: id(.codex), running: running) == .claude)
        // The frontmost app in the order need not be running for the lookup.
        #expect(AIAppCycle.next(frontmost: id(.grokBot), running: running) == .codex)
        #expect(AIAppCycle.next(frontmost: "com.apple.finder", running: [id(.doubaoWork)]) == .doubaoWork)
        #expect(AIAppCycle.next(frontmost: id(.claude), running: [id(.claude)]) == .claude)
        #expect(AIAppCycle.next(frontmost: id(.claude), running: ["com.apple.finder"]) == nil)
    }

    @Test func cycleAIAppsOpensTheNextRunningApplication() {
        var opened: [PresetApplication] = []
        let opener: KeyboardInjector.ApplicationOpener = { _, application, completion in
            opened.append(application)
            completion(nil)
        }
        let url: (String) -> URL? = { _ in URL(fileURLWithPath: "/Applications/Any.app") }

        #expect(KeyboardInjector.send(
            .cycleAIApps,
            applicationURL: url,
            applicationOpener: opener,
            frontmostBundleIdentifier: { PresetApplication.codex.bundleIdentifier },
            runningBundleIdentifiers: { Set(AIAppCycle.order.map(\.bundleIdentifier)) },
            accessibilityTrusted: { false }
        ))
        #expect(KeyboardInjector.send(
            .cycleAIApps,
            applicationURL: url,
            applicationOpener: opener,
            frontmostBundleIdentifier: { "com.apple.finder" },
            runningBundleIdentifiers: { ["com.apple.finder"] },
            accessibilityTrusted: { false }
        ))
        #expect(opened == [.doubaoWork])
    }

    @Test func screenKeysWakeFirstThenToggle() {
        let next = { (action: ButtonAction, unavailable: Bool, curtain: Bool) in
            ScreenKeyStep.next(for: action, screenUnavailable: unavailable, curtainShown: curtain)
        }
        #expect(next(.toggleScreenCurtain, false, false) == .showCurtain)
        #expect(next(.toggleScreenCurtain, false, true) == .liftCurtain)
        #expect(next(.toggleDisplaySleep, false, false) == .sleepDisplays)
        #expect(next(.toggleDisplaySleep, false, true) == .sleepDisplays)
        // Asleep, just woken or locked: either key only wakes the displays.
        #expect(next(.toggleScreenCurtain, true, false) == .wakeDisplays)
        #expect(next(.toggleDisplaySleep, true, false) == .wakeDisplays)
        #expect(next(.openClaude, false, false) == nil)
    }

    @Test func screenActionsAreSingleShotAndNamed() {
        #expect(ButtonAction.allCases.filter(\.isScreenKey) == [.toggleScreenCurtain, .toggleDisplaySleep])
        #expect(!ButtonAction.toggleScreenCurtain.allowsRepeat)
        #expect(!ButtonAction.toggleDisplaySleep.allowsRepeat)
        #expect(!ButtonAction.openClaudeLastSession.allowsRepeat)
        #expect(!ButtonAction.nextAttentionTask.allowsRepeat)
        #expect(ButtonAction.toggleScreenCurtain.displayName == "黑幕（再按撤掉）")
        #expect(ButtonAction.toggleDisplaySleep.displayName == "关屏幕（再按唤醒）")
        #expect(ButtonAction.openClaudeLastSession.displayName == "回到 Claude 最后用的会话")
        #expect(ButtonAction.nextAttentionTask.displayName == "下一个要我关注的任务")
    }

    @Test func screenKeysPerformTheirStepWithoutAccessibility() {
        var steps: [ScreenKeyStep] = []
        var curtain = false
        let screen = ScreenControl(
            screenUnavailable: { false },
            curtainShown: { curtain },
            perform: { steps.append($0) }
        )

        #expect(KeyboardInjector.send(.toggleScreenCurtain, accessibilityTrusted: { false }, screen: screen))
        curtain = true
        #expect(KeyboardInjector.send(.toggleScreenCurtain, accessibilityTrusted: { false }, screen: screen))
        #expect(KeyboardInjector.send(.toggleDisplaySleep, accessibilityTrusted: { false }, screen: screen))
        #expect(steps == [.showCurtain, .liftCurtain, .sleepDisplays])
    }

    @Test func curtainDropsEveryOtherRemoteAction() {
        var scrolls: [Int32] = []
        var urls: [URL] = []
        var opened: [PresetApplication] = []
        let curtain = ScreenControl(screenUnavailable: { false }, curtainShown: { true }, perform: { _ in })

        #expect(KeyboardInjector.send(
            .scrollUp,
            accessibilityTrusted: { true },
            scrollPoster: { scrolls.append($0) },
            screen: curtain
        ))
        #expect(KeyboardInjector.send(
            .nextAttentionTask,
            screen: curtain,
            attention: AttentionControl(claudeTasks: { [] }, claudeShowing: { nil }),
            urlOpener: { urls.append($0); return true }
        ))
        #expect(KeyboardInjector.send(
            .cycleAIApps,
            applicationURL: { _ in URL(fileURLWithPath: "/Applications/Any.app") },
            applicationOpener: { _, application, completion in opened.append(application); completion(nil) },
            runningBundleIdentifiers: { Set(AIAppCycle.order.map(\.bundleIdentifier)) },
            screen: curtain
        ))
        #expect(scrolls.isEmpty)
        #expect(urls.isEmpty)
        #expect(opened.isEmpty)
    }

    @Test func attentionQueueWalksMostUrgentAndOldestFirst() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        let task = { (id: String, level: AttentionLevel, minutes: Double) in
            AttentionTask(id: id, level: level, since: t0.addingTimeInterval(minutes * 60))
        }
        let tasks = [
            task("running", .working, 0),
            task("idle", .background, 0),
            task("unreadOld", .unread, 1),
            task("decideNew", .needsDecision, 9),
            task("unreadNew", .unread, 5),
            task("decideOld", .needsDecision, 2),
        ]
        #expect(AttentionQueue.ordered(tasks).map(\.id)
            == ["decideOld", "decideNew", "unreadOld", "unreadNew", "running", "idle"])

        // Presses in a row walk the queue and wrap, skipping the session on screen.
        var last: AttentionTask?
        var showing: String? = "elsewhere"
        var visited: [String] = []
        for _ in 0..<7 {
            let next = AttentionQueue.next(after: last, showing: showing, in: tasks)!
            visited.append(next.id)
            last = next
            showing = next.id
        }
        #expect(visited == ["decideOld", "decideNew", "unreadOld", "unreadNew", "running", "idle", "decideOld"])

        // An unread task you open turns read and leaves the queue: the walk goes
        // on to the next unread one, not back to the 🔴 one at the top.
        var queue = tasks
        last = nil
        showing = "decideOld"
        visited = []
        for _ in 0..<4 {
            let next = AttentionQueue.next(after: last, showing: showing, in: queue)!
            visited.append(next.id)
            last = next
            showing = next.id
            if next.level == .unread { queue.removeAll { $0.id == next.id } }
        }
        #expect(visited == ["decideNew", "unreadOld", "unreadNew", "running"])

        let gone = task("gone", .unread, 3)
        #expect(AttentionQueue.next(after: gone, showing: nil, in: tasks)?.id == "unreadNew")
        #expect(AttentionQueue.next(after: task("last", .background, 9), showing: nil, in: tasks)?.id == "decideOld")
        #expect(AttentionQueue.next(after: nil, showing: "only", in: [task("only", .unread, 0)]) == nil)
        #expect(AttentionQueue.next(after: nil, showing: nil, in: []) == nil)
    }

    @Test func statusLightKeepsRecentSessionsThatWantYou() {
        let now = Date(timeIntervalSince1970: 100_000)
        let files: [(name: String, firstLine: String, modified: Date)] = [
            ("a", "needs", now.addingTimeInterval(-60)),
            ("b", "done", now.addingTimeInterval(-11 * 3600)),
            ("c", "working", now.addingTimeInterval(-13 * 3600)),  // stopped long ago without saying so
            ("d", "waiting", now),
            ("e", "read", now),
            ("f", "ended", now),
            ("g.81965", "needs", now),  // a write the hook never moved into place
        ]
        let tasks = StatusLight.tasks(files: files, now: now)
        #expect(tasks.map(\.id) == ["a", "b", "d"])
        #expect(tasks.map(\.level) == [.needsDecision, .unread, .background])
        #expect(tasks.first?.since == now.addingTimeInterval(-60))
    }

    @Test func claudeLogAndLinkNameTheSession() {
        let log = """
        2026-12-14 11:28:18 [info] [CCD] LocalSessions.setFocusedSession: sessionId=local_aaa-1
        2026-12-14 11:28:44 [info] [CCD] LocalSessions.setFocusedSession: sessionId=local_bbb-2
        2026-12-14 11:28:45 [info] something else
        """
        #expect(ClaudeLink.lastFocusedSession(inLog: log) == "local_bbb-2")
        #expect(ClaudeLink.lastFocusedSession(inLog: "nothing here") == nil)
        #expect(ClaudeLink.continueURL(session: "local_bbb-2").absoluteString
            == "claude://code/continue?session=local_bbb-2")
        #expect(ClaudeLink.continueURL(session: nil).absoluteString == "claude://code/continue?session=last")
    }

    @Test func homeAndMenuKeysOpenClaudeSessions() {
        KeyboardInjector.lastAttentionJump = [:]
        var urls: [String] = []
        var showing: String? = "local_last"
        var tasks = [
            AttentionTask(id: "local_unread", level: .unread, since: Date(timeIntervalSince1970: 1)),
            AttentionTask(id: "local_decide", level: .needsDecision, since: Date(timeIntervalSince1970: 2)),
        ]
        let press = { (action: ButtonAction) in
            _ = KeyboardInjector.send(
                action,
                frontmostBundleIdentifier: { "com.apple.finder" },
                accessibilityTrusted: { false },
                screen: ScreenControl(screenUnavailable: { false }, curtainShown: { false }, perform: { _ in }),
                attention: AttentionControl(claudeTasks: { tasks }, claudeShowing: { showing }),
                urlOpener: { urls.append($0.absoluteString); showing = $0.query?.components(separatedBy: "=").last; return true }
            )
        }
        let link = { (session: String) in "claude://code/continue?session=\(session)" }

        press(.openClaudeLastSession)
        press(.nextAttentionTask)
        press(.nextAttentionTask)
        press(.nextAttentionTask)
        tasks = []
        press(.nextAttentionTask)
        showing = nil
        press(.openClaudeLastSession)
        #expect(urls == [
            link("local_last"),
            link("local_decide"), link("local_unread"), link("local_decide"),
            link("local_decide"),  // nothing wants you: same as 主页
            link("last"),
        ])
        KeyboardInjector.lastAttentionJump = [:]
    }

    @Test func codexTranscriptTellsWhetherATurnIsRunning() {
        let modified = Date(timeIntervalSince1970: 5_000)
        let started = #"{"timestamp":"2026-12-14T19:48:13.795Z","ordinal":1,"type":"event_msg","payload":{"type":"task_started"}}"#
        let item = #"{"timestamp":"2026-12-14T19:50:00.000Z","type":"response_item","payload":{"type":"message"}}"#
        let complete = #"{"timestamp":"2026-12-14T19:58:06.059Z","type":"event_msg","payload":{"type":"task_complete"}}"#
        let aborted = #"{"timestamp":"2026-12-14T19:59:00.000Z","type":"event_msg","payload":{"type":"turn_aborted"}}"#
        let tail = { (lines: [String]) in lines.joined(separator: "\n") + "\n" }
        let startTime = ISO8601DateFormatter().date(from: "2026-12-14T19:48:13Z")!.addingTimeInterval(0.795)

        let running = CodexThreads.runningSince(transcriptTail: tail([complete, started, item]), modified: modified)
        #expect(abs((running ?? .distantPast).timeIntervalSince(startTime)) < 0.001)
        #expect(CodexThreads.runningSince(transcriptTail: tail([started, item, complete]), modified: modified) == nil)
        #expect(CodexThreads.runningSince(transcriptTail: tail([started, item, aborted]), modified: modified) == nil)
        // A tail cut inside one long turn still writing: running since the file last changed.
        #expect(CodexThreads.runningSince(transcriptTail: tail([item, item]), modified: modified) == modified)
        #expect(CodexThreads.threadURL("01a27619-2109").absoluteString == "codex://threads/01a27619-2109")
    }

    @Test func menuKeyFollowsTheFrontApp() {
        KeyboardInjector.lastAttentionJump = [:]
        var urls: [String] = []
        var dumped: [String] = []
        var codexTasks = [
            AttentionTask(id: "thread-running", level: .working, since: Date(timeIntervalSince1970: 1)),
            AttentionTask(id: "thread-unread", level: .unread, since: Date(timeIntervalSince1970: 2)),
        ]
        var grokJumps = 0
        var dumping = true
        let attention = AttentionControl(
            claudeTasks: { [AttentionTask(id: "local_claude", level: .needsDecision, since: Date())] },
            claudeShowing: { "local_shown" },
            codexTasks: { codexTasks },
            grokJump: { grokJumps += 1; return true },
            dumpSidebar: { app in
                guard dumping, app == PresetApplication.grokBot.bundleIdentifier else { return false }
                dumped.append(app)
                return true
            }
        )
        let press = { (action: ButtonAction, front: String) in
            _ = KeyboardInjector.send(
                action,
                frontmostBundleIdentifier: { front },
                accessibilityTrusted: { false },
                screen: ScreenControl(screenUnavailable: { false }, curtainShown: { false }, perform: { _ in }),
                attention: attention,
                urlOpener: { urls.append($0.absoluteString); return true }
            )
        }
        let codex = PresetApplication.codex.bundleIdentifier
        press(.nextAttentionTask, codex)
        press(.nextAttentionTask, codex)
        press(.nextAttentionTask, PresetApplication.grokBot.bundleIdentifier)
        press(.nextAttentionTask, PresetApplication.doubaoWork.bundleIdentifier)
        press(.openClaudeLastSession, codex)  // 主页 always goes to Claude
        codexTasks = []
        press(.nextAttentionTask, codex)  // nothing wants you in Codex: stay
        #expect(urls == [
            "codex://threads/thread-unread", "codex://threads/thread-running",
            "claude://code/continue?session=local_claude",
            "claude://code/continue?session=local_shown",
        ])
        #expect(dumped == [PresetApplication.grokBot.bundleIdentifier])
        #expect(grokJumps == 0)
        dumping = false  // the debug setting off: 菜单 in Grok walks its bots
        press(.nextAttentionTask, PresetApplication.grokBot.bundleIdentifier)
        #expect(grokJumps == 1)
        #expect(urls.count == 4)
        KeyboardInjector.lastAttentionJump = [:]
    }

    @Test func grokSidebarLabelsTellWhatEachBotWants() {
        #expect(GrokSidebar.level(label: "Grok Bot, Main Bot, Unread activity") == .unread)
        #expect(GrokSidebar.level(label: "医疗bot, Needs attention, Working") == .needsDecision)
        #expect(GrokSidebar.level(label: "e-mail, Unread activity, Working") == .unread)
        #expect(GrokSidebar.level(label: "车车bot, Working") == .working)
        #expect(GrokSidebar.level(label: "Grok Bot, Main Bot") == nil)
        #expect(GrokSidebar.level(label: "Working") == nil)  // a bot named Working, nothing to say
        #expect(GrokSidebar.name(label: "Grok Bot, Main Bot, Unread activity") == "Grok Bot")

        let tasks = GrokSidebar.tasks(labels: [
            "Grok Bot, Main Bot, Unread activity",
            "医疗bot, Working",
            "e-mail",
            "车车bot, Unread activity",
            "法律bot, Needs attention",
        ])
        // Lower rows have waited longer: oldest first within each level.
        #expect(AttentionQueue.ordered(tasks).map(\.id) == ["法律bot", "车车bot", "Grok Bot", "医疗bot"])
    }

    @Test func scrollActionsPostNativeWheelDeltas() {
        var deltas: [Int32] = []

        #expect(KeyboardInjector.send(
            .scrollUp,
            accessibilityTrusted: { true },
            scrollPoster: { deltas.append($0) }
        ))
        #expect(KeyboardInjector.send(
            .scrollDown,
            accessibilityTrusted: { true },
            scrollPoster: { deltas.append($0) }
        ))

        #expect(deltas == [KeyboardInjector.scrollWheelStep, -KeyboardInjector.scrollWheelStep])
        #expect(ButtonAction.scrollUp.displayName == "鼠标滚轮上")
        #expect(ButtonAction.scrollDown.displayName == "鼠标滚轮下")
    }

    @Test func cyclePresetMovesInDeclaredOrderAndWrapsAround() {
        #expect(VoiceShortcutProfile.codex.next == .workBuddy)
        #expect(VoiceShortcutProfile.workBuddy.next == .weChat)
        #expect(VoiceShortcutProfile.weChat.next == .custom)
        #expect(VoiceShortcutProfile.custom.next == .codex)
    }

    @Test func buttonActionsKeepRawValueCodableCompatibility() throws {
        let legacy = try JSONDecoder().decode(ButtonAction.self, from: Data(#""appSwitcher""#.utf8))
        #expect(legacy == .appSwitcher)

        let custom = try JSONDecoder().decode(ButtonAction.self, from: Data(#""customShortcut""#.utf8))
        #expect(custom == .customShortcut)

        for action in ButtonAction.allCases {
            let encoded = try JSONEncoder().encode(action)
            #expect(try JSONDecoder().decode(ButtonAction.self, from: encoded) == action)
        }
    }

    @Test func doubaoWorkActionIsStoredAsOpenDoubaoWork() throws {
        // Saved mappings store the raw value, so it must not change.
        let action = try JSONDecoder().decode(ButtonAction.self, from: Data(#""openDoubaoWork""#.utf8))
        #expect(action == .openDoubaoWork)
        #expect(action.displayName == "打开豆包工作")
        #expect(action.presetApplication == .doubaoWork)
    }

    @Test func customShortcutNormalizesDisplaysAndConvertsModifiers() throws {
        let shortcut = CustomKeyboardShortcut(
            keyCode: 40,
            modifierFlags: [.capsLock, .shift, .command],
            keyLabel: "K"
        )

        #expect(shortcut.displayName == "⇧⌘K")
        #expect(shortcut.modifierFlags == [.shift, .command])
        #expect(shortcut.cgEventFlags == [.maskShift, .maskCommand])
        #expect(try JSONDecoder().decode(
            CustomKeyboardShortcut.self,
            from: JSONEncoder().encode(shortcut)
        ) == shortcut)
    }

    @Test func standaloneModifierShortcutsDisplayAndPostAsModifierTaps() {
        let cases: [(UInt16, NSEvent.ModifierFlags, String, CGEventFlags)] = [
            (55, .command, "⌘", .maskCommand),
            (58, .option, "⌥", .maskAlternate),
            (59, .control, "⌃", .maskControl),
            (56, .shift, "⇧", .maskShift),
            (63, .function, "fn", .maskSecondaryFn),
        ]

        for (keyCode, modifier, displayName, cgFlags) in cases {
            let shortcut = CustomKeyboardShortcut(
                keyCode: keyCode,
                modifierFlags: modifier,
                keyLabel: ""
            )
            var posted: (CGKeyCode, CGEventFlags)?
            #expect(shortcut.isStandaloneModifier)
            #expect(shortcut.displayName == displayName)
            #expect(KeyboardInjector.send(
                .customShortcut,
                shortcut: shortcut,
                accessibilityTrusted: { true },
                keyPoster: { _, _ in
                    Issue.record("Standalone modifiers must not use normal key events")
                },
                modifierKeyTapPoster: { posted = ($0, $1) }
            ))
            #expect(posted?.0 == CGKeyCode(keyCode))
            #expect(posted?.1 == cgFlags)
        }
    }

    @Test func customShortcutPostsRecordedKeyAndRequiresAccessibility() {
        let shortcut = CustomKeyboardShortcut(
            keyCode: 40,
            modifierFlags: [.control, .option],
            keyLabel: "K"
        )
        var posted: (CGKeyCode, CGEventFlags)?

        #expect(KeyboardInjector.send(
            .customShortcut,
            shortcut: shortcut,
            accessibilityTrusted: { true },
            keyPoster: { posted = ($0, $1) }
        ))
        #expect(posted?.0 == 40)
        #expect(posted?.1 == [.maskControl, .maskAlternate])

        posted = nil
        #expect(!KeyboardInjector.send(
            .customShortcut,
            shortcut: shortcut,
            accessibilityTrusted: { false },
            keyPoster: { posted = ($0, $1) }
        ))
        #expect(posted == nil)
    }

    @Test func unconfiguredCustomShortcutDoesNotReportPermissionFailure() {
        #expect(KeyboardInjector.send(
            .customShortcut,
            accessibilityTrusted: { false }
        ))
    }

    @Test func deletePostsDirectlyToTheFrontmostApplication() {
        var globalPost: (CGKeyCode, CGEventFlags)?
        var frontmostPost: (CGKeyCode, CGEventFlags)?

        #expect(KeyboardInjector.send(
            .deleteBackward,
            accessibilityTrusted: { true },
            keyPoster: { globalPost = ($0, $1) },
            frontmostKeyPoster: { frontmostPost = ($0, $1) }
        ))
        #expect(globalPost == nil)
        #expect(frontmostPost?.0 == 51)
        #expect(frontmostPost?.1 == [])
    }

    @Test func missingApplicationIsHandledWithoutPermissionFailure() {
        #expect(KeyboardInjector.send(.openCodex, applicationURL: { _ in nil }))
    }

    @Test func applicationLaunchFailureIsHandledWithoutPermissionFailure() {
        struct LaunchFailure: Error {}
        var attemptedApplication: PresetApplication?

        let handled = KeyboardInjector.send(
            .openCodex,
            applicationURL: { _ in URL(fileURLWithPath: "/Applications/Codex.app") },
            applicationOpener: { _, application, completion in
                attemptedApplication = application
                completion(LaunchFailure())
            }
        )

        #expect(handled)
        #expect(attemptedApplication == .codex)
    }

    @Test func tvDefaultRemainsAppSwitcher() {
        #expect(AppSettings.defaultBindings[.tv] == .appSwitcher)
    }

    @Test func codexPresetOpensCodexAndKeepsNavigationAndSend() throws {
        #expect(AppSettings.codexBindings[.power] == .openCodex)
        #expect(AppSettings.codexBindings[.home] == .showDesktop)
        #expect(AppSettings.codexBindings[.ok] == .returnKey)
        #expect(AppSettings.codexBindings[.up] == .arrowUp)
        #expect(AppSettings.codexBindings[.down] == .arrowDown)
        #expect(AppSettings.codexBindings[.back] == .deleteBackward)
        #expect(AppSettings.codexBindings[.menu] == .escape)

        let suiteName = "RemoteMicTests.codexPreset.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        #expect(settings.customMappingEnabled)
        #expect(settings.voiceShortcutProfile == .codex)
        #expect(settings.action(for: .power) == .openCodex)
        #expect(settings.action(for: .menu) == .escape)
        settings.setAction(.openClaude, for: .power)
        settings.setAction(.openCursor, for: .tv, trigger: .doubleClick)

        settings.applyCodexPreset()
        #expect(settings.activePreset == .codex)

        #expect(settings.customMappingEnabled)
        #expect(settings.voiceShortcutProfile == .codex)
        #expect(settings.action(for: .power) == .openCodex)
        #expect(settings.action(for: .ok) == .returnKey)
        #expect(settings.action(for: .back) == .deleteBackward)
        #expect(!settings.hasSecondaryAction(for: .tv))
    }

    @Test func workBuddyPresetOpensWorkBuddyAndUsesItsVoiceProfile() throws {
        #expect(AppSettings.workBuddyBindings[.power] == .openWorkBuddy)
        #expect(AppSettings.workBuddyBindings[.home] == .showDesktop)
        #expect(AppSettings.workBuddyBindings[.ok] == .returnKey)
        #expect(AppSettings.workBuddyBindings[.back] == .deleteBackward)
        #expect(AppSettings.workBuddyBindings[.menu] == .escape)

        let suiteName = "RemoteMicTests.workBuddyPreset.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)

        settings.applyWorkBuddyPreset()
        #expect(settings.activePreset == .workBuddy)

        #expect(settings.customMappingEnabled)
        #expect(settings.voiceShortcutProfile == .workBuddy)
        #expect(settings.action(for: .power) == .openWorkBuddy)
        #expect(settings.action(for: .ok) == .returnKey)
        #expect(settings.action(for: .back) == .deleteBackward)

        let restored = AppSettings(defaults: defaults)
        #expect(restored.voiceShortcutProfile == .workBuddy)
        #expect(restored.action(for: .power) == .openWorkBuddy)
    }

    @Test func weChatPresetOpensWeChatAndUsesSystemDictation() throws {
        #expect(AppSettings.weChatBindings[.power] == .openWeChat)
        #expect(AppSettings.weChatBindings[.home] == .showDesktop)
        #expect(AppSettings.weChatBindings[.ok] == .returnKey)
        #expect(AppSettings.weChatBindings[.back] == .deleteBackward)
        #expect(AppSettings.weChatBindings[.menu] == .escape)

        let suiteName = "RemoteMicTests.weChatPreset.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)

        settings.applyWeChatPreset()
        #expect(settings.activePreset == .weChat)
        #expect(settings.voiceShortcutProfile == .weChat)
        #expect(settings.action(for: .power) == .openWeChat)
        #expect(settings.action(for: .ok) == .returnKey)
        #expect(settings.action(for: .back) == .deleteBackward)

        let restored = AppSettings(defaults: defaults)
        #expect(restored.voiceShortcutProfile == .weChat)
        #expect(restored.action(for: .power) == .openWeChat)
    }

    @Test func savedMappingsSkipUnknownActionsInsteadOfResetting() throws {
        let suiteName = "RemoteMicTests.unknownAction.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        // Mappings saved by a build that knows an action this one doesn't.
        defaults.set(
            Data(#"{"ok":"escape","tv":"actionFromNewerVersion"}"#.utf8),
            forKey: "buttonBindings"
        )
        defaults.set(
            Data(#"""
            {"menu":{"doubleClick":{"action":"returnKey"},
                     "longPress":{"action":"actionFromNewerVersion"}}}
            """#.utf8),
            forKey: "secondaryButtonBindings"
        )
        defaults.set(
            Data(#"""
            [{"id":"\#(UUID().uuidString)","name":"写作",
              "voiceShortcutProfile":"codex","customVoiceTriggerMode":"hold",
              "buttonBindings":{"ok":"escape","tv":"actionFromNewerVersion"},
              "buttonShortcuts":{},
              "secondaryButtonBindings":{"menu":{"longPress":{"action":"actionFromNewerVersion"}}}}]
            """#.utf8),
            forKey: "localPresets"
        )

        let settings = AppSettings(defaults: defaults)

        #expect(settings.action(for: .ok) == .escape)
        #expect(settings.action(for: .tv) == AppSettings.defaultBindings[.tv])
        #expect(settings.configuredAction(for: .menu, trigger: .doubleClick).action == .returnKey)
        #expect(settings.configuredAction(for: .menu, trigger: .longPress) == .disabled)
        #expect(settings.localPresets.map(\.name) == ["写作"])
        #expect(settings.localPresets.first?.buttonBindings == ["ok": .escape])

        // Applying the preset uses what was kept; the unknown entries stay off.
        let preset = try #require(settings.localPresets.first)
        settings.applyLocalPreset(id: preset.id)
        #expect(settings.action(for: .ok) == .escape)
        #expect(settings.action(for: .tv) == AppSettings.defaultBindings[.tv])
        #expect(settings.configuredAction(for: .menu, trigger: .longPress) == .disabled)
    }

    @Test func legacyCustomPresetWithAnUnknownActionIsStillMigrated() throws {
        let suiteName = "RemoteMicTests.unknownLegacyAction.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        // Custom preset stored in the keys used before local presets existed.
        defaults.set(
            Data(#"{"ok":"escape","tv":"actionFromNewerVersion"}"#.utf8),
            forKey: "customPresetBindings"
        )
        defaults.set(
            Data(#"""
            {"menu":{"doubleClick":{"action":"returnKey"},
                     "longPress":{"action":"actionFromNewerVersion"}}}
            """#.utf8),
            forKey: "customPresetSecondaryBindings"
        )

        let settings = AppSettings(defaults: defaults)

        let migrated = try #require(settings.localPresets.first)
        #expect(settings.localPresets.count == 1)
        #expect(migrated.name == "我的预设")
        #expect(migrated.buttonBindings == ["ok": .escape])
        #expect(migrated.secondaryButtonBindings.mapValues { $0.mapValues(\.action) } == [
            "menu": ["doubleClick": .returnKey],
        ])
    }

    @Test func malformedSavedMappingsStillFallBackAsAWhole() throws {
        let suiteName = "RemoteMicTests.malformedMappings.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        // Wrong shapes, not unknown actions: these are not skipped entry by entry.
        defaults.set(Data(#"["ok","escape"]"#.utf8), forKey: "buttonBindings")
        defaults.set(Data(#"{"menu":"returnKey"}"#.utf8), forKey: "secondaryButtonBindings")
        defaults.set(Data(#"[{"name":"缺少其余字段"}]"#.utf8), forKey: "localPresets")
        defaults.set(Data("not json".utf8), forKey: "customPresetBindings")

        let settings = AppSettings(defaults: defaults)

        #expect(settings.buttonBindings == AppSettings.defaultBindings)
        #expect(settings.secondaryButtonBindings.isEmpty)
        #expect(settings.localPresets.isEmpty)
    }

    @Test func cyclePresetKeepsEveryConfiguredCycleTrigger() throws {
        let suiteName = "RemoteMicTests.cyclePreset.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)

        settings.setAction(.cyclePreset, for: .tv)
        settings.setAction(.cyclePreset, for: .menu, trigger: .doubleClick)

        #expect(settings.activePreset == .codex)
        #expect(settings.cyclePreset() == .workBuddy)
        #expect(settings.voiceShortcutProfile == .workBuddy)
        #expect(settings.action(for: .power) == .openWorkBuddy)
        #expect(settings.action(for: .tv) == .cyclePreset)
        #expect(settings.configuredAction(
            for: .menu,
            trigger: .doubleClick
        ).action == .cyclePreset)
        #expect(settings.activePreset == .workBuddy)

        #expect(settings.cyclePreset() == .weChat)
        #expect(settings.action(for: .power) == .openWeChat)
        #expect(settings.action(for: .tv) == .cyclePreset)
        #expect(settings.activePreset == .weChat)

        #expect(settings.cyclePreset() == .codex)
        #expect(settings.action(for: .power) == .openCodex)
        #expect(settings.action(for: .tv) == .cyclePreset)
        #expect(settings.activePreset == .codex)

        #expect(settings.cyclePreset() == .workBuddy)
        #expect(settings.action(for: .power) == .openWorkBuddy)
        #expect(settings.action(for: .tv) == .cyclePreset)
        #expect(settings.activePreset == .workBuddy)
    }

    @Test func namedLocalPresetsCanBeCreatedEditedDeletedAndRestored() throws {
        let suiteName = "RemoteMicTests.namedLocalPresets.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        let shortcut = CustomKeyboardShortcut(
            keyCode: 8,
            modifierFlags: [.command, .shift],
            keyLabel: "C"
        )

        settings.setAction(.openClaude, for: .power)
        settings.customVoiceShortcut = shortcut
        settings.customVoiceTriggerMode = .toggle
        settings.selectVoiceShortcutProfile(.custom)
        let writing = try #require(settings.createLocalPreset(named: "写作"))

        settings.applyWorkBuddyPreset()
        settings.setAction(.openWeChat, for: .power)
        let meeting = try #require(settings.createLocalPreset(named: "会议"))

        #expect(settings.localPresets.map(\.name) == ["写作", "会议"])
        #expect(!settings.isLocalPresetNameAvailable("写作"))
        #expect(settings.renameLocalPreset(id: writing.id, to: "创作"))
        #expect(!settings.renameLocalPreset(id: meeting.id, to: "创作"))

        settings.applyLocalPreset(id: writing.id)
        #expect(settings.activeLocalPreset?.name == "创作")
        #expect(settings.action(for: .power) == .openClaude)
        #expect(settings.voiceShortcutConfiguration.customShortcut == shortcut)
        #expect(settings.voiceShortcutConfiguration.customTriggerMode == .toggle)

        settings.setAction(.openCursor, for: .tv)
        let restored = AppSettings(defaults: defaults)
        restored.applyLocalPreset(id: writing.id)
        #expect(restored.action(for: .tv) == .openCursor)
        #expect(restored.activeLocalPreset?.name == "创作")

        restored.deleteLocalPreset(id: meeting.id)
        #expect(restored.localPresets.map(\.name) == ["创作"])
    }

    @Test func cyclePresetIncludesEveryNamedLocalPresetInCreationOrder() throws {
        let suiteName = "RemoteMicTests.namedPresetCycle.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)

        let first = try #require(settings.createLocalPreset(named: "剪辑"))
        settings.applyWorkBuddyPreset()
        let second = try #require(settings.createLocalPreset(named: "会议"))
        settings.applyWeChatPreset()

        #expect(settings.cyclePreset() == .custom)
        #expect(settings.activeLocalPresetID == first.id)
        #expect(settings.cyclePreset() == .custom)
        #expect(settings.activeLocalPresetID == second.id)
        #expect(settings.cyclePreset() == .codex)
        #expect(settings.activeLocalPresetID == nil)
    }

    @Test func customPresetPersistsMappingsVoiceShortcutAndTriggerMode() throws {
        let suiteName = "RemoteMicTests.customPreset.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        let shortcut = CustomKeyboardShortcut(
            keyCode: 40,
            modifierFlags: [.control, .option],
            keyLabel: "K"
        )

        settings.setAction(.openClaude, for: .power)
        settings.customVoiceShortcut = shortcut
        settings.customVoiceTriggerMode = .toggle
        settings.saveCurrentAsCustomPreset()
        settings.applyCodexPreset()
        settings.applyCustomPreset()

        #expect(settings.activePreset == .custom)
        #expect(settings.action(for: .power) == .openClaude)
        #expect(settings.voiceShortcutProfile == .custom)
        #expect(settings.voiceShortcutConfiguration.customShortcut == shortcut)
        #expect(settings.voiceShortcutConfiguration.customTriggerMode == .toggle)

        let restored = AppSettings(defaults: defaults)
        restored.applyCustomPreset()
        #expect(restored.action(for: .power) == .openClaude)
        #expect(restored.voiceShortcutConfiguration.customShortcut == shortcut)
        #expect(restored.voiceShortcutConfiguration.customTriggerMode == .toggle)
    }

    @Test func selectingCustomVoiceDoesNotOverwriteTheSavedCustomPreset() throws {
        let suiteName = "RemoteMicTests.customVoiceKeepsPreset.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)

        settings.setAction(.openClaude, for: .power)
        settings.saveCurrentAsCustomPreset()
        settings.applyCodexPreset()

        settings.selectVoiceShortcutProfile(.custom)
        #expect(settings.action(for: .power) == .openCodex)
        #expect(settings.activePreset == nil)

        settings.applyCustomPreset()
        #expect(settings.action(for: .power) == .openClaude)
        #expect(settings.activePreset == .custom)
    }

    @Test func customizedPresetIsClearlyReportedAndPersistentVirtualInputDefaultsOn() throws {
        let suite = "RemoteButtonsTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)

        #expect(settings.activePreset == .codex)
        #expect(settings.headsetCompatibilityEnabled)

        settings.setAction(.openWorkBuddy, for: .tv)
        #expect(settings.activePreset == nil)

        settings.headsetCompatibilityEnabled = false
        let restored = AppSettings(defaults: defaults)
        #expect(!restored.headsetCompatibilityEnabled)
    }

    @Test func persistentVirtualInputKeepsTheVersion016Preference() throws {
        let suite = "RemoteButtonsTests.persistentInput-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "headsetCompatibilityEnabled")

        let settings = AppSettings(defaults: defaults)

        #expect(!settings.headsetCompatibilityEnabled)
    }

    @Test func computerMicrophonePassthroughIsPrivacyFirstAndPersistent() throws {
        let suite = "RemoteButtonsTests.microphonePassthrough-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        #expect(!settings.computerMicrophonePassthroughEnabled)

        settings.computerMicrophonePassthroughEnabled = true
        let restored = AppSettings(defaults: defaults)
        #expect(restored.computerMicrophonePassthroughEnabled)
    }

    @Test func migratesTheOriginalHomeKeyVibePresetToThePowerKey() throws {
        let suiteName = "RemoteMicTests.vibePresetMigration.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let raw = Dictionary(uniqueKeysWithValues: AppSettings.legacyVibeCodingBindings.map {
            ($0.key.rawValue, $0.value)
        })
        defaults.set(try JSONEncoder().encode(raw), forKey: "buttonBindings")

        let settings = AppSettings(defaults: defaults)

        #expect(settings.action(for: .power) == .openCodex)
        #expect(settings.action(for: .home) == .showDesktop)
        #expect(settings.action(for: .ok) == .returnKey)
        #expect(settings.action(for: .back) == .deleteBackward)
    }

    @Test func mapsActiveUsagesToButtonsForUIFeedback() {
        #expect(RemoteButton.buttons(for: [0x52, 0x65, 0xFFFF]) == Set<RemoteButton>([.up, .menu]))
    }

    @Test func HIDCallbacksDoNotDeferReportHandling() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Sources/RemoteMic/HIDRemoteMonitor.swift"), encoding: .utf8)
        #expect(!source.contains("DispatchQueue.main.async"))
    }

    @Test func parsesRC003ReportOneUsages() {
        let data = Data([0xF1, 0x00, 0x80, 0x00, 0x00, 0x00])
        #expect(RemoteHIDReportParser.usages(reportID: 1, data: data) == Set([UInt16(0xF1), UInt16(0x80)]))
    }

    @Test func acceptsFirmwareReportWithIncludedID() {
        let data = Data([0x01, 0x35, 0x00, 0x00, 0x00, 0x00, 0x00])
        #expect(RemoteHIDReportParser.usages(reportID: 1, data: data) == Set([UInt16(0x35)]))
    }

    @Test func rejectsOtherReportsAndMalformedPayloads() {
        #expect(RemoteHIDReportParser.usages(reportID: 2, data: Data([0, 0])) == nil)
        #expect(RemoteHIDReportParser.usages(reportID: 1, data: Data()) == nil)
        #expect(RemoteHIDReportParser.usages(reportID: 1, data: Data([1])) == nil)
    }

    @Test func everyKnownUsageHasDefaultBinding() {
        for button in Set(RemoteButton.usageMap.values) {
            #expect(AppSettings.defaultBindings[button] != nil, Comment(rawValue: button.rawValue))
        }
    }

    @Test func usesVerifiedRC003UsageTable() {
        #expect(RemoteButton.usageMap == [
            0x28: .ok,
            0x35: .tv,
            0x4A: .home,
            0x4F: .right,
            0x50: .left,
            0x51: .down,
            0x52: .up,
            0x65: .menu,
            0x66: .power,
            0x80: .volumeUp,
            0x81: .volumeDown,
            0xF1: .back,
        ])
    }

    @Test func HIDPermissionGateFailsClosed() {
        #expect(!HIDPermissionGate.canMonitor(
            mappingEnabled: true,
            inputMonitoringGranted: false,
            accessibilityGranted: true
        ))
        #expect(!HIDPermissionGate.canMonitor(
            mappingEnabled: true,
            inputMonitoringGranted: true,
            accessibilityGranted: false
        ))
        #expect(HIDPermissionGate.canMonitor(
            mappingEnabled: true,
            inputMonitoringGranted: true,
            accessibilityGranted: true
        ))
    }

    @Test func HIDPermissionRequestsAreSequentialAndOptIn() {
        #expect(HIDPermissionGate.nextPermissionRequest(
            mappingEnabled: false,
            inputMonitoringGranted: false,
            accessibilityGranted: false
        ) == .none)
        #expect(HIDPermissionGate.nextPermissionRequest(
            mappingEnabled: true,
            inputMonitoringGranted: false,
            accessibilityGranted: false
        ) == .inputMonitoring)
        #expect(HIDPermissionGate.nextPermissionRequest(
            mappingEnabled: true,
            inputMonitoringGranted: true,
            accessibilityGranted: false
        ) == .accessibility)
        #expect(HIDPermissionGate.nextPermissionRequest(
            mappingEnabled: true,
            inputMonitoringGranted: true,
            accessibilityGranted: true
        ) == .none)
    }

    @Test func HIDPermissionsRecoverOnlyAfterARealRuntimePermissionChange() {
        let denied = HIDPermissionSnapshot(
            inputMonitoringGranted: false,
            accessibilityGranted: false
        )
        let granted = HIDPermissionSnapshot(
            inputMonitoringGranted: true,
            accessibilityGranted: true
        )

        #expect(HIDPermissionRecoveryPolicy.shouldReapply(
            started: true,
            mappingEnabled: true,
            previous: denied,
            current: granted
        ))
        #expect(!HIDPermissionRecoveryPolicy.shouldReapply(
            started: true,
            mappingEnabled: true,
            previous: granted,
            current: granted
        ))
        #expect(!HIDPermissionRecoveryPolicy.shouldReapply(
            started: false,
            mappingEnabled: true,
            previous: denied,
            current: granted
        ))
        #expect(!HIDPermissionRecoveryPolicy.shouldReapply(
            started: true,
            mappingEnabled: false,
            previous: denied,
            current: granted
        ))
    }

    @Test func savedBindingsMergeWithDefaults() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let saved = try JSONEncoder().encode([RemoteButton.back.rawValue: ButtonAction.disabled])
        defaults.set(saved, forKey: "buttonBindings")
        let settings = AppSettings(defaults: defaults)

        #expect(settings.action(for: .back) == .disabled)
        #expect(settings.action(for: .up) == .arrowUp)
    }

    @Test func customShortcutsPersistAndResetWithBindings() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let shortcut = CustomKeyboardShortcut(
            keyCode: 8,
            modifierFlags: [.command, .shift],
            keyLabel: "C"
        )

        let settings = AppSettings(defaults: defaults)
        settings.setAction(.customShortcut, for: .tv)
        settings.setShortcut(shortcut, for: .tv)

        let restored = AppSettings(defaults: defaults)
        #expect(restored.action(for: .tv) == .customShortcut)
        #expect(restored.shortcut(for: .tv) == shortcut)

        restored.resetBindings()
        #expect(restored.action(for: .tv) == .appSwitcher)
        #expect(restored.shortcut(for: .tv) == nil)
    }

    @Test func secondaryTriggerActionsPersistAndResetWithoutChangingSingleClick() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let shortcut = CustomKeyboardShortcut(
            keyCode: 9,
            modifierFlags: [.control, .command],
            keyLabel: "V"
        )

        let settings = AppSettings(defaults: defaults)
        settings.setAction(.openCodex, for: .tv, trigger: .doubleClick)
        settings.setAction(.customShortcut, for: .tv, trigger: .longPress)
        settings.setShortcut(shortcut, for: .tv, trigger: .longPress)

        let restored = AppSettings(defaults: defaults)
        #expect(restored.action(for: .tv) == .appSwitcher)
        #expect(restored.configuredAction(for: .tv, trigger: .doubleClick) == ConfiguredButtonAction(
            action: .openCodex,
            shortcut: nil
        ))
        #expect(restored.configuredAction(for: .tv, trigger: .longPress) == ConfiguredButtonAction(
            action: .customShortcut,
            shortcut: shortcut
        ))
        #expect(restored.hasSecondaryAction(for: .tv))

        restored.setAction(.disabled, for: .tv, trigger: .doubleClick)
        #expect(restored.configuredAction(for: .tv, trigger: .doubleClick) == .disabled)
        #expect(restored.hasSecondaryAction(for: .tv))

        restored.resetBindings()
        #expect(restored.action(for: .tv) == .appSwitcher)
        #expect(!restored.hasSecondaryAction(for: .tv))
    }

    @Test func migratesLegacyExclusiveToggleToCustomMappingToggle() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(true, forKey: "exclusiveHID")
        let settings = AppSettings(defaults: defaults)

        #expect(settings.customMappingEnabled)
    }

}
