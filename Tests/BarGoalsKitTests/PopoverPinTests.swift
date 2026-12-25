import AppKit
import Foundation
import Testing
@testable import BarGoalsKit

@MainActor
struct PopoverPinTests {
    @Test func clampsOffscreenTopLeftIntoVisibleFrame() {
        let visible = NSRect(x: 0, y: 0, width: 1920, height: 1049)
        let clamped = PopoverPinController.clampedTopLeft(
            NSPoint(x: 1505, y: 1110),
            windowSize: NSSize(width: 340, height: 595),
            visibleFrame: visible
        )
        #expect(clamped.x == 1505)
        #expect(clamped.y == visible.maxY)

        let rightOverflow = PopoverPinController.clampedTopLeft(
            NSPoint(x: 1900, y: 1049),
            windowSize: NSSize(width: 340, height: 595),
            visibleFrame: visible
        )
        #expect(rightOverflow.x == visible.maxX - 340)
    }

    @Test func originKeepsTopLeftFixedWhenHeightChanges() {
        let topLeft = NSPoint(x: 1505, y: 1049)
        let tall = PopoverPinController.origin(forTopLeft: topLeft, height: 595)
        let short = PopoverPinController.origin(forTopLeft: topLeft, height: 320)
        #expect(tall.x == topLeft.x && short.x == topLeft.x)
        #expect(tall.y + 595 == topLeft.y)
        #expect(short.y + 320 == topLeft.y)
    }

    @Test func pinHoldsTopLeftAcrossMovesAndResize() async throws {
        let win = NSWindow(
            contentRect: NSRect(x: 600, y: 300, width: 340, height: 595),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.isReleasedWhenClosed = false
        defer { win.close() }

        let pin = PopoverPinController()
        pin.attach(to: win)
        try await Task.sleep(for: .milliseconds(80))
        let topLeft = NSPoint(x: win.frame.minX, y: win.frame.maxY)
        #expect(topLeft.y > win.frame.height)

        // 切 tab：窗口高度变化，左上角不动
        win.setContentSize(NSSize(width: 340, height: 320))
        win.setFrameOrigin(PopoverPinController.origin(forTopLeft: NSPoint(x: 1200, y: 980), height: win.frame.height))
        try await Task.sleep(for: .milliseconds(80))
        #expect(abs(win.frame.minX - topLeft.x) < 1)
        #expect(abs(win.frame.maxY - topLeft.y) < 1)
        #expect(abs(win.frame.height - 320) < 1)

        // 外部（菜单栏收起等）把窗口整体移走，拉回固定位置
        win.setFrameOrigin(NSPoint(x: 300, y: 120))
        try await Task.sleep(for: .milliseconds(80))
        #expect(abs(win.frame.minX - topLeft.x) < 1)
        #expect(abs(win.frame.maxY - topLeft.y) < 1)

        // reset 后不再干预
        pin.reset()
        win.setFrameOrigin(NSPoint(x: 300, y: 120))
        try await Task.sleep(for: .milliseconds(60))
        #expect(win.frame.minX == 300)
    }
}
