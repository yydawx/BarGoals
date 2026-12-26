import AppKit
import Foundation
import SwiftUI
import Testing
@testable import BarGoalsKit

@MainActor
struct TabSwitchAndInputTests {
    private func waitUntil(timeout: TimeInterval = 1.0, _ condition: @MainActor () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    @Test func popoverPinRestoresOriginSynchronouslyOnResizeAndMove() async throws {
        let win = NSWindow(
            contentRect: NSRect(x: 800, y: 300, width: 340, height: 400),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.isReleasedWhenClosed = false
        defer { win.close() }

        let pin = PopoverPinController()
        pin.attach(to: win)
        let captured = await waitUntil { pin.hasCapturedAnchorForTesting }
        #expect(captured)

        let pinnedX = win.frame.minX
        let pinnedTop = win.frame.maxY

        // 切 tab 变矮：AppKit 默认保持左下原点导致顶边下移；期望同步恢复顶边而不需要等 runloop
        win.setContentSize(NSSize(width: 340, height: 300))
        #expect(abs(win.frame.maxY - pinnedTop) < 0.5, "resize 后同一帧内顶边就偏移了（会闪一帧错误位置）")
        #expect(abs(win.frame.minX - pinnedX) < 0.5)

        // 外部把窗口重锚定到别处（MenuBarExtra 行为）：应立即拉回
        win.setFrameOrigin(NSPoint(x: 1200, y: 900))
        #expect(abs(win.frame.minX - pinnedX) < 0.5, "外部移动后同一帧内位置未恢复")
        #expect(abs(win.frame.maxY - pinnedTop) < 0.5)

        // 切 tab 变高：顶边依旧不动
        win.setContentSize(NSSize(width: 340, height: 470))
        #expect(abs(win.frame.maxY - pinnedTop) < 0.5)
        #expect(abs(win.frame.minX - pinnedX) < 0.5)

        pin.reset()
        win.setFrameOrigin(NSPoint(x: 123, y: 456))
        #expect(win.frame.minX == 123)
        #expect(win.frame.minY == 456)
    }

    private func findScrollViewAndTextView(_ view: NSView) -> (NSScrollView, NSTextView)? {
        for sub in view.subviews {
            if let sv = sub as? NSScrollView, let tv = sv.documentView as? NSTextView {
                return (sv, tv)
            }
            if let found = findScrollViewAndTextView(sub) { return found }
        }
        return nil
    }

    @Test func autoGrowInputGrowsThenCapsHeightAndKeepsSelection() throws {
        final class Box { var text = "第一行" }
        let box = Box()
        let maxH: CGFloat = 108

        func makeView(_ text: String) -> AutoGrowInput {
            AutoGrowInput(
                text: Binding(get: { box.text }, set: { box.text = $0 }),
                placeholder: "输入消息…",
                minHeight: 32,
                maxHeight: maxH,
                isEnabled: true,
                onSubmit: {}
            )
        }
        box.text = "第一行"
        let host = NSHostingView(rootView: makeView(box.text).frame(width: 260))
        host.frame = NSRect(x: 0, y: 0, width: 260, height: 40)
        let h1 = host.fittingSize.height
        #expect(h1 >= 28 && h1 <= 38, "单行高度应接近 minHeight，实际 \(h1)")

        box.text = "第一行\n第二行\n第三行\n第四行"
        host.rootView = makeView(box.text).frame(width: 260)
        host.layoutSubtreeIfNeeded()
        let h4 = host.fittingSize.height
        #expect(h4 > h1 + 30, "四行应明显变高，实际 \(h4) vs \(h1)")

        let twentyLines = (0..<20).map { "第 \($0) 行内容" }.joined(separator: "\n")
        box.text = twentyLines
        host.rootView = makeView(box.text).frame(width: 260)
        host.layoutSubtreeIfNeeded()
        let h20 = host.fittingSize.height
        #expect(abs(h20 - maxH) < 1.0, "超长内容应封顶在 maxHeight，实际 \(h20)")

        guard let (scrollView, textView) = findScrollViewAndTextView(host) else {
            Issue.record("AutoGrowInput should contain NSScrollView + NSTextView")
            return
        }
        #expect(textView.string == twentyLines)
        #expect(scrollView.contentSize.height > 0)
        let docHeight = textView.frame.height
        #expect(docHeight > scrollView.contentView.bounds.height, "超长文本应在输入框内部滚动（文档高于可视区）")

        // 相同文本重渲染不应重置光标/选区
        textView.setSelectedRange(NSRange(location: 2, length: 4))
        box.text = twentyLines
        host.rootView = makeView(box.text).frame(width: 260)
        host.layoutSubtreeIfNeeded()
        #expect(textView.selectedRange == NSRange(location: 2, length: 4))
    }

    @Test func returnKeySendsPlainReturnButLeavesShiftAndIMEMarkedTextAlone() {
        #expect(ChatInputTextView.shouldSubmitOnReturn(shift: false, hasMarkedText: false))
        #expect(!ChatInputTextView.shouldSubmitOnReturn(shift: true, hasMarkedText: false))
        #expect(!ChatInputTextView.shouldSubmitOnReturn(shift: false, hasMarkedText: true))
        #expect(!ChatInputTextView.shouldSubmitOnReturn(shift: true, hasMarkedText: true))

        var submits = 0
        let tv = ChatInputTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 32))
        tv.isRichText = false
        tv.font = .systemFont(ofSize: 12.5)
        tv.string = "你好"
        tv.onSubmitKey = { submits += 1 }

        let plainReturn = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
            isARepeat: false, keyCode: 36
        )!
        tv.keyDown(with: plainReturn)
        #expect(submits == 1)
        #expect(tv.string == "你好", "普通回车发送时不能在文本末尾插入换行")
    }
}

extension TabSwitchAndInputTests {
    @Test func switchingFromTodosToAssistantLandsAtBottomOnFirstFrameAndStaysThere() async throws {
        let suite = "bg-tab-scroll-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bg-tab-scroll-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = Store(fileURL: dir.appendingPathComponent("data.json"))
        let messages: [AssistantMessage] = (0..<40).map {
            AssistantMessage(role: $0 % 2 == 0 ? "user" : "assistant", content: "第 \($0) 条消息：\n- 示例内容一\n- 示例内容二，保证气泡高度足够撑出滚动区\n")
        }
        let chatURL = dir.appendingPathComponent("assistant.json")
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        try enc.encode(messages).write(to: chatURL)

        let coord = InspectionCoordinator(
            store: store,
            reportStore: ReportStore(dir: dir.appendingPathComponent("reports")),
            config: AppConfig(),
            state: RuntimeState(),
            chatFileURL: chatURL,
            configFileURL: dir.appendingPathComponent("config.json"),
            stateFileURL: dir.appendingPathComponent("state.json"),
            profileFileURL: dir.appendingPathComponent("profile.md"),
            imagesDirURL: dir.appendingPathComponent("images"),
            promptOverrideURL: dir.appendingPathComponent("prompt.md")
        )

        defaults.set("todos", forKey: "selectedTab")
        let hosting = NSHostingView(rootView: ContentView(store: store, coordinator: coord, defaults: defaults))
        let win = NSWindow(
            contentRect: NSRect(x: -20000, y: -20000, width: 340, height: 650),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.isReleasedWhenClosed = false
        win.contentView = hosting
        defer { win.close() }

        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

        func innerChatScrollView(_ view: NSView) -> NSScrollView? {
            var list: [NSScrollView] = []
            func collect(_ v: NSView) {
                if let sv = v as? NSScrollView { list.append(sv) }
                for sub in v.subviews { collect(sub) }
            }
            collect(view)
            return list.max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) })
        }
        func assertAtBottom(_ stage: String) throws {
            let inner = try #require(innerChatScrollView(hosting))
            let v = inner.contentView.bounds
            let d = try #require(inner.documentView?.bounds)
            #expect(d.height > v.height, "\(stage): 对话内容应超出可视高度")
            #expect(abs(v.maxY - d.maxY) < 3, "\(stage): 应停在最后一条消息")
        }

        // Switch tab via isolated defaults and let SwiftUI apply AppStorage update on next tick
        defaults.set("assistant", forKey: "selectedTab")
        // Drive SwiftUI update via isolated UserDefaults notification without sleeping
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.001))
        hosting.layoutSubtreeIfNeeded()
        hosting.display()
        // Let one coalesced async apply run on main queue via GCD without sleeping
                RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
        hosting.layoutSubtreeIfNeeded()
        try assertAtBottom("切 tab 后首轮布局完成")

        // Later settling retries must keep it at the bottom (no second jump)
        let end = Date().addingTimeInterval(0.35)
        while Date() < end {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        hosting.layoutSubtreeIfNeeded()
        try assertAtBottom("350ms 后")

        #expect(defaults.string(forKey: "selectedTab") == "assistant")
    }

    private final class FixedReplyLLM: LLMCompleting, @unchecked Sendable {
        func complete(system: String, user: String, jsonMode: Bool) async throws -> String {
            "{\"reply\":\"新回复内容\",\"actions\":[]}"
        }
    }

    @Test func bottomPinReleasesForManualScrollAndReengagesOnNewMessage() async throws {
        let suite = "bg-pin-release-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("assistant", forKey: "selectedTab")

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bg-pin-rel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = Store(fileURL: dir.appendingPathComponent("data.json"))
        let messages: [AssistantMessage] = (0..<40).map {
            AssistantMessage(role: $0 % 2 == 0 ? "user" : "assistant", content: "第 \($0) 条消息：\n- 示例内容一\n- 示例内容二\n")
        }
        let chatURL = dir.appendingPathComponent("assistant.json")
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        try enc.encode(messages).write(to: chatURL)

        var cfg = AppConfig()
        cfg.llmAPIKey = "sk-test"
        try ConfigStore.save(cfg, to: dir.appendingPathComponent("config.json"))
        let llm = FixedReplyLLM()
        let coord = InspectionCoordinator(
            store: store,
            reportStore: ReportStore(dir: dir.appendingPathComponent("reports")),
            config: cfg,
            state: RuntimeState(),
            chatFileURL: chatURL,
            configFileURL: dir.appendingPathComponent("config.json"),
            stateFileURL: dir.appendingPathComponent("state.json"),
            profileFileURL: dir.appendingPathComponent("profile.md"),
            imagesDirURL: dir.appendingPathComponent("images"),
            promptOverrideURL: dir.appendingPathComponent("prompt.md"),
            llmFactory: { _ in llm }
        )

        let hosting = NSHostingView(rootView: ContentView(store: store, coordinator: coord, defaults: defaults))
        let win = NSWindow(
            contentRect: NSRect(x: -20000, y: -20000, width: 340, height: 650),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.isReleasedWhenClosed = false
        win.contentView = hosting
        win.setContentSize(NSSize(width: 340, height: 650))
        defer { win.close() }

        func pump(_ seconds: TimeInterval) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            }
            hosting.layoutSubtreeIfNeeded()
        }
        func innerChatSV() -> NSScrollView {
            var list: [NSScrollView] = []
            func collect(_ v: NSView) {
                if let sv = v as? NSScrollView { list.append(sv) }
                for sub in v.subviews { collect(sub) }
            }
            collect(hosting)
            return list.max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) })!
        }

        pump(0.8) // 过初始吸底窗口
        let inner = innerChatSV()
        // 用户手动上翻到顶部附近
        inner.contentView.scroll(to: NSPoint(x: 0, y: 100))
        inner.reflectScrolledClipView(inner.contentView)
        hosting.layoutSubtreeIfNeeded()
        pump(0.1)
        #expect(inner.contentView.bounds.minY < 150, "吸底窗口结束后用户上翻不应被拉回底部")

        // 发新消息并收到回复 → 自动滚回底部
        await coord.sendAssistantMessage("再来一条")
        pump(0.4)
        let v = inner.contentView.bounds
        let d = try #require(inner.documentView?.bounds)
        #expect(abs(v.maxY - d.maxY) < 3, "新消息到达后应自动滚到底部")
    }
}
