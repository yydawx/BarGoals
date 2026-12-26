import AppKit
import SwiftUI

/// 弹窗打开时锚定一次屏幕左上角，之后任何外部移动/尺寸变化都拉回这个位置：
/// - 切 tab 改变高度时只向下伸缩，不移动位置
/// - 顶部菜单栏自动隐藏或第三方工具（Ice 等）移动状态栏图标时，弹窗不跟着跳
@MainActor
public final class PopoverPinController {
    private weak var window: NSWindow?
    private var topLeft: NSPoint?
    private var observers: [NSObjectProtocol] = []
    private var applyScheduled = false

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
        guard let newWindow else { return }
        if window !== newWindow {
            removeObservers()
            window = newWindow
            topLeft = nil
            let center = NotificationCenter.default
            for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
                let observer = center.addObserver(
                    forName: name,
                    object: newWindow,
                    queue: .main
                ) { [weak self] _ in
                    Task { @MainActor in
                        self?.handleExternalChange()
                    }
                }
                observers.append(observer)
            }
        }
        if topLeft == nil {
            // 等 MenuBarExtra 自己完成初次定位后再固定
            DispatchQueue.main.async { [weak self] in
                self?.captureIfNeeded()
            }
        }
    }

    public func reset() {
        removeObservers()
        window = nil
        topLeft = nil
    }

    private func removeObservers() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers = []
    }

    private func captureIfNeeded() {
        guard topLeft == nil, let window else { return }
        let frame = window.frame
        guard frame.width > 0, frame.height > 0 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.captureIfNeeded()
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
        applyPinned()
    }

    private func handleExternalChange() {
        if topLeft == nil {
            captureIfNeeded()
            return
        }
        scheduleApply()
    }

    private func scheduleApply() {
        guard !applyScheduled else { return }
        applyScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.applyScheduled = false
            self?.applyPinned()
        }
    }

    private func applyPinned() {
        guard let window, let topLeft else { return }
        let target = Self.origin(forTopLeft: topLeft, height: window.frame.height)
        if abs(window.frame.origin.x - target.x) > 0.5 || abs(window.frame.origin.y - target.y) > 0.5 {
            window.setFrameOrigin(target)
        }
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
        if let window = nsView.window {
            DispatchQueue.main.async { onWindow(window) }
        }
    }

    final class ProbeView: NSView {
        var onWindow: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindow?(window)
        }
    }
}
