import AppKit
import UniformTypeIdentifiers

public enum ClipboardImage {
    /// 从剪贴板读取一张图片：png → tiff 转换 → 复制的图片文件。
    public static func read(from pasteboard: NSPasteboard = .general) -> (data: Data, name: String, mime: String)? {
        if let png = pasteboard.data(forType: .png) {
            return (png, "剪贴板图片.png", "image/png")
        }
        if let tiff = pasteboard.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            return (png, "剪贴板图片.png", "image/png")
        }
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let url = urls.first,
           let type = UTType(filenameExtension: url.pathExtension),
           type.conforms(to: .image),
           let data = try? Data(contentsOf: url) {
            let mime: String
            switch url.pathExtension.lowercased() {
            case "jpg", "jpeg": mime = "image/jpeg"
            case "gif": mime = "image/gif"
            case "webp": mime = "image/webp"
            default: mime = "image/png"
            }
            return (data, url.lastPathComponent, mime)
        }
        return nil
    }

    /// 将真实可解码的图片解码、等比缩放到长边上限内并编码为 PNG（DeepSeek 视觉只支持 JPEG/PNG/GIF/WebP）。
    /// 返回 nil 表示字节不是可解码图片，调用方可回退原始数据。
    public static func normalizedPNG(from data: Data, maxDimension: CGFloat = 1568) -> Data? {
        guard let source = NSImage(data: data), source.size.width > 0, source.size.height > 0 else { return nil }
        let width = source.size.width
        let height = source.size.height
        let scale = min(1.0, maxDimension / max(width, height))
        let target = NSSize(width: max(1, (width * scale).rounded()), height: max(1, (height * scale).rounded()))

        let out = NSImage(size: target)
        out.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        source.draw(in: NSRect(origin: .zero, size: target), from: .zero, operation: .copy, fraction: 1.0)
        out.unlockFocus()

        guard let tiff = out.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    /// 安装 ⌘V 监听：仅在 key window 且 handler 消费时吞掉按键；忽略 Caps Lock 与 Shift/Option/Control 组合。
    public static func installPasteMonitor(_ handler: @escaping (NSEvent) -> Bool) -> Any? {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let isCommandV = flags.contains(.command)
                && flags.isDisjoint(with: [.shift, .option, .control])
                && event.charactersIgnoringModifiers?.lowercased() == "v"
            if isCommandV, handler(event) {
                return nil
            }
            return event
        }
    }

    public static func removeMonitor(_ token: Any?) {
        if let token {
            NSEvent.removeMonitor(token)
        }
    }
}
