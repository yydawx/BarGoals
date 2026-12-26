import AppKit
import SwiftUI

public enum FocusFloatPanelSetting {
    public static let key = "showFocusFloatPanel"
}

final class FocusFloatPanel: NSPanel {
    // 只有按钮没有文本输入：保持非激活且不接受 key，避免点击按钮抢走外部编辑器的键盘焦点
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
public final class FocusFloatPanelController {
    static let autosaveName = "BarGoals.FocusFloatPanel"
    static let panelSize = NSSize(width: 196, height: 46)

    private let store: Store
    private let defaults: UserDefaults
    private let autosaveName: String?
    private var defaultsObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    var panel: FocusFloatPanel?

    public init(
        store: Store,
        defaults: UserDefaults = .standard,
        autosaveName: String? = "BarGoals.FocusFloatPanel"
    ) {
        self.store = store
        self.defaults = defaults
        self.autosaveName = autosaveName
    }

    deinit {
        if let defaultsObserver {
            NotificationCenter.default.removeObserver(defaultsObserver)
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
    }

    public func start() {
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.syncVisibility()
            }
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.ensureOnScreen()
            }
        }
        Task { @MainActor in
            self.syncVisibility()
        }
    }

    public var isPanelVisible: Bool {
        panel?.isVisible ?? false
    }

    public func syncVisibility() {
        if defaults.bool(forKey: FocusFloatPanelSetting.key) {
            let target = panel ?? makePanel()
            ensureOnScreen()
            target.orderFrontRegardless()
        } else {
            panel?.orderOut(nil)
        }
    }

    private func ensureOnScreen() {
        guard let panel, !isOnAnyScreen(panel.frame) else { return }
        panel.setFrame(defaultFrame(size: Self.panelSize), display: false)
    }

    private func makePanel() -> FocusFloatPanel {
        let size = Self.panelSize
        let panel = FocusFloatPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .utilityWindow
        let hosting = NSHostingView(rootView: FloatingFocusCard(store: store))
        hosting.frame = NSRect(origin: .zero, size: size)
        panel.contentView = hosting
        if let autosaveName {
            if !panel.setFrameUsingName(autosaveName) || !isOnAnyScreen(panel.frame) {
                panel.setFrame(defaultFrame(size: size), display: false)
            }
            panel.setFrameAutosaveName(autosaveName)
        } else {
            panel.setFrame(defaultFrame(size: size), display: false)
        }
        self.panel = panel
        return panel
    }

    private func isOnAnyScreen(_ frame: NSRect) -> Bool {
        NSScreen.screens.contains { $0.visibleFrame.intersects(frame) }
    }

    private func defaultFrame(size: NSSize) -> NSRect {
        guard let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else {
            return NSRect(origin: .zero, size: size)
        }
        return NSRect(
            x: visible.maxX - size.width - 20,
            y: visible.maxY - size.height - 20,
            width: size.width,
            height: size.height
        )
    }
}

struct FloatingFocusCard: View {
    @ObservedObject var store: Store

    var body: some View {
        HStack(spacing: 6) {
            if store.isFocusRunning {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(FocusText.elapsed(store.focusElapsed(at: context.date)))
                        .font(.system(size: 18, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Color.primary)
                        .frame(minWidth: 66, alignment: .leading)
                }
            } else {
                Text(FocusText.elapsed(store.focusElapsed()))
                    .font(.system(size: 18, weight: .semibold).monospacedDigit())
                    .foregroundStyle(store.isFocusPaused ? Color.secondary : Color.primary)
                    .frame(minWidth: 66, alignment: .leading)
            }
            Spacer(minLength: 0)
            if store.isFocusRunning {
                cardButton("pause.fill", label: "暂停") { store.pauseFocus() }
                cardButton("stop.fill", label: "结束") { _ = store.stopFocus() }
            } else if store.isFocusPaused {
                cardButton("play.fill", label: "继续", prominent: true) { store.resumeFocus() }
                cardButton("stop.fill", label: "结束") { _ = store.stopFocus() }
            } else {
                cardButton("play.fill", label: "开始专注", prominent: true) { store.startFocus() }
            }
        }
        .padding(.horizontal, 12)
        .frame(width: FocusFloatPanelController.panelSize.width, height: FocusFloatPanelController.panelSize.height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12))
        )
    }

    private func cardButton(
        _ systemName: String,
        label: String,
        prominent: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(prominent ? Color.white : Color.primary.opacity(0.8))
                .frame(width: 24, height: 24)
                .background(
                    Circle().fill(prominent ? Color.accentColor : Color.primary.opacity(0.1))
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}
