import AppKit
import WebKit

/// One phone in a window of its own, shaped like its screen.
///
/// Shows the page of `hub mirror` with `&phone=<id>`, which decodes the video and
/// sends clicks and keys back.
@MainActor
final class MirrorWindow: NSObject, NSWindowDelegate, WKScriptMessageHandler {
    /// Height of the Back, Home and Recents bar in the page.
    private static let barHeight: CGFloat = 44

    var onClose: (() -> Void)?

    private let window: NSWindow
    private let webView: WKWebView
    /// Width divided by height of the video.
    private var ratio: CGFloat = 9 / 20

    init(title: String, url: URL) {
        let size = NSSize(width: 340, height: 756 + Self.barHeight)
        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false)
        webView = PhoneWebView(frame: NSRect(origin: .zero, size: size), configuration: WKWebViewConfiguration())
        super.init()
        webView.configuration.userContentController.add(self, name: "hub")
        window.title = title
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.contentView = webView
        window.delegate = self
        fit(height: size.height)
        window.center()
        webView.load(URLRequest(url: url))
        show()
    }

    func show() {
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(webView)
    }

    func close() {
        window.close()
    }

    /// The page reports the video size at the start and after every rotation.
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let width = (body["width"] as? NSNumber)?.doubleValue,
              let height = (body["height"] as? NSNumber)?.doubleValue,
              width > 0, height > 0 else { return }
        let next = CGFloat(width / height)
        guard abs(next - ratio) > 0.001 else { return }
        // Keep the longer side, so turning the phone turns the window.
        let content = window.contentRect(forFrameRect: window.frame)
        let longest = max(content.width, content.height - Self.barHeight)
        ratio = next
        fit(height: (next < 1 ? longest : longest / next) + Self.barHeight)
    }

    /// Resizes the window for `height` points of content, within the screen.
    private func fit(height: CGFloat) {
        let old = window.frame
        let titleBar = old.height - window.contentRect(forFrameRect: old).height
        var video = height - Self.barHeight
        if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
            video = min(video, visible.height - titleBar - Self.barHeight, visible.width / ratio)
        }
        let size = NSSize(width: (video * ratio).rounded(), height: video + Self.barHeight + titleBar)
        // Keep the top left corner where it is.
        window.setFrame(NSRect(x: old.minX, y: old.maxY - size.height, width: size.width, height: size.height), display: true)
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        let old = sender.frame
        let extra = old.height - sender.contentRect(forFrameRect: old).height + Self.barHeight
        // Follow the edge that is being dragged.
        let width = abs(frameSize.width - old.width) >= abs(frameSize.height - old.height)
            ? frameSize.width
            : (frameSize.height - extra) * ratio
        let used = max(width, 200)
        return NSSize(width: used, height: used / ratio + extra)
    }

    func windowWillClose(_ notification: Notification) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "hub")
        // Leaving the page ends the video on the phone.
        webView.loadHTMLString("", baseURL: nil)
        onClose?()
    }
}

private final class PhoneWebView: WKWebView {
    /// The first click reaches the phone, even when another window was active.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
