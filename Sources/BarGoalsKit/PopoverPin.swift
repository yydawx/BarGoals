import AppKit
import SwiftUI

/// 弹窗打开时锚定一次屏幕左上角，之后任何外部移动/尺寸变化都拉回这个位置：
/// - 切 tab 改变高度时只向下伸缩，不移动位置
/// - 顶部菜单栏自动隐藏或第三方工具（Ice 等）移动状态栏图标时，弹窗不跟着跳
/// 在窗口通知派发内同步恢复原点，避免先按错误位置画一帧再异步拉回造成跳闪。
@MainActor
public final class PopoverPinController {
    private weak var window: NSWindow?
    private var topLeft: NSPoint?
    private var observers: [NSObjectProtocol] = []
    private var isApplying = false
    private var settleScheduled = false
    private var generation = 0
    private var captureRetries = 0

    var hasCapturedAnchorForTesting: Bool { topLeft != nil }

    public init() {}

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    static func origin(forTopLeft topLeft: NSPoint, height: CGFloat) -> NSPoint {
        NSPoint(x: topLeft.x, y: topLeft.y - height)
    }

    static func clampedTopLeft(_ topLeft: NSPoint, windowSize: NSSize, visibleFrame: NSRect) -> NSPoint {
        let minX = visibleFrame.minX
        let maxX = max(visibleFrame.minX, visibleFrame.maxX - windowSize.width)
        let x = min(max(topLeft.x, minX), maxX)
        let minY = visibleFrame.minY + min(windowSize.height, 80)
        let maxY = max(minY, visibleFrame.maxY)
        let y = min(max(topLeft.y, minY), maxY)
        return NSPoint(x: x, y: y)
    }

    public func attach(to newWindow: NSWindow?) {
        guard let newWindow else {
            reset()
            return
        }
        if window !== newWindow {
            generation += 1
            removeObservers()
            window = newWindow
            topLeft = nil
            settleScheduled = false
            captureRetries = 0
            let center = NotificationCenter.default
            for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
                // queue 传 nil：在主线程内同步回调，本帧提交显示前就完成原点修正
                let observer = center.addObserver(
                    forName: name,
                    object: newWindow,
                    queue: nil
                ) { [weak self] _ in
                    guard let self else { return }
                    if Thread.isMainThread {
                        MainActor.assumeIsolated {
                            self.handleExternalFrameChange()
                        }
                    } else {
                        Task { @MainActor in
                            self.handleExternalFrameChange()
                        }
                    }
                }
                observers.append(observer)
            }
        }
        if topLeft == nil {
            scheduleInitialCapture()
        }
    }

    public func reset() {
        generation += 1
        removeObservers()
        window = nil
        topLeft = nil
        settleScheduled = false
        isApplying = false
        captureRetries = 0
    }

    private func removeObservers() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers = []
    }

    private func scheduleInitialCapture() {
        let gen = generation
        DispatchQueue.main.async { [weak self] in
            guard let self, gen == self.generation else { return }
            self.captureIfNeeded()
        }
    }

    private func captureIfNeeded() {
        guard topLeft == nil, let window else { return }
        let frame = window.frame
        guard frame.width > 0, frame.height > 0 else {
            guard captureRetries < 20 else { return }
            captureRetries += 1
            let gen = generation
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self, gen == self.generation else { return }
                self.captureIfNeeded()
            }
            return
        }
        let visibleFrame = (window.screen ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: frame.maxX, height: frame.maxY)
        topLeft = Self.clampedTopLeft(
            NSPoint(x: frame.minX, y: frame.maxY),
            windowSize: frame.size,
            visibleFrame: visibleFrame
        )
        applyPinnedSynchronously()
    }

    private func handleExternalFrameChange() {
        guard !isApplying else { return }
        if topLeft == nil {
            captureIfNeeded()
            return
        }
        applyPinnedSynchronously()
        scheduleSettle()
    }

    /// 同一 runloop 回合末尾再收敛一次（合并多次通知为一个），兜底 AppKit 延后做的重新锚定
    private func scheduleSettle() {
        guard !settleScheduled else { return }
        settleScheduled = true
        let gen = generation
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.settleScheduled = false
            guard gen == self.generation else { return }
            self.applyPinnedSynchronously()
        }
    }

    private func applyPinnedSynchronously() {
        guard let window, let topLeft, !isApplying else { return }
        let size = window.frame.size
        var target = Self.origin(forTopLeft: topLeft, height: size.height)
        // 屏幕拔除或变矮导致锚点落到屏幕外时拉回可视区；正常切 tab 时保持原 topLeft 不动
        if let visible = window.screen?.visibleFrame {
            let minX = visible.minX
            let maxX = max(minX, visible.maxX - size.width)
            let minY = visible.minY - max(0, size.height - 80)
            let maxY = visible.maxY - size.height
            target.x = min(max(target.x, minX), maxX)
            if target.y < minY || target.y > maxY {
                target.y = min(max(target.y, minY), max(minY, maxY))
            }
        }
        guard abs(window.frame.origin.x - target.x) > 0.5 || abs(window.frame.origin.y - target.y) > 0.5 else { return }

        isApplying = true
        defer { isApplying = false }
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        NSAnimationContext.current.allowsImplicitAnimation = false
        window.setFrameOrigin(target)
        NSAnimationContext.endGrouping()
    }
}

final class WeakWindowBox {
    weak var window: NSWindow?
}

struct PopoverWindowProbe: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: ProbeView, context: Context) {
        nsView.onWindow = onWindow
        if let window = nsView.window, nsView.lastReportedWindow !== window {
            nsView.lastReportedWindow = window
            onWindow(window)
        }
    }

    final class ProbeView: NSView {
        var onWindow: ((NSWindow?) -> Void)?
        weak var lastReportedWindow: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            lastReportedWindow = window
            onWindow?(window)
        }
    }
}
