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

    /// 安装 ⌘V 监听：剪贴板有图片且 handler 消费时吞掉按键，不影响普通文本粘贴。
    public static func installPasteMonitor(_ handler: @escaping () -> Bool) -> Any? {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "v" {
                if handler() { return nil }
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
