import AppKit

/// A small confirmation in the bottom-right corner: thumbnail + file name. Click to show the file in Finder.
@MainActor
final class Toast {
    static let shared = Toast()
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?

    /// `thumbnail` is a small copy of the capture; `pointSize` is the capture's size in points.
    func show(thumbnail: CGImage, pointSize pts: NSSize, url: URL, on screen: NSScreen) {
        panel?.orderOut(nil)
        hideWork?.cancel()

        let thumbMax = NSSize(width: 220, height: 130)
        let f = min(1, thumbMax.width / max(pts.width, 1), thumbMax.height / max(pts.height, 1))
        let thumb = NSSize(width: max(24, (pts.width * f).rounded()), height: max(24, (pts.height * f).rounded()))
        let pad: CGFloat = 10
        let width = max(thumb.width, 220) + pad * 2
        let height = thumb.height + pad * 2 + 34

        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        // Always the dark HUD look, so the text contrasts the same in light and dark mode.
        p.appearance = NSAppearance(named: .darkAqua)

        let view = ToastView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        view.onClick = { [weak self] in
            NSWorkspace.shared.activateFileViewerSelecting([url])
            self?.hide()
        }
        // Stay while the pointer is on it; leave a moment after it moves away.
        view.onHover = { [weak self] inside in
            if inside { self?.hideWork?.cancel() } else { self?.scheduleHide(after: 1.5) }
        }
        view.setAccessibilityLabel("Screenshot saved as \(url.deletingPathExtension().lastPathComponent). Show in Finder")
        let iv = NSImageView(frame: NSRect(x: (width - thumb.width) / 2, y: height - pad - thumb.height,
                                           width: thumb.width, height: thumb.height))
        iv.image = NSImage(cgImage: thumbnail, size: thumb)
        iv.imageScaling = .scaleProportionallyUpOrDown
        iv.wantsLayer = true
        iv.layer?.cornerRadius = 4
        iv.layer?.masksToBounds = true
        view.addSubview(iv)

        let title = NSTextField(labelWithString: url.lastPathComponent)
        title.font = .systemFont(ofSize: 11, weight: .semibold)
        title.textColor = .labelColor
        title.lineBreakMode = .byTruncatingMiddle
        title.frame = NSRect(x: pad, y: 20, width: width - pad * 2, height: 15)
        view.addSubview(title)

        let hint = NSTextField(labelWithString: Settings.copyToClipboard ? "Saved and copied · click to show in Finder"
                                                                          : "Saved · click to show in Finder")
        hint.font = .systemFont(ofSize: 10)
        hint.textColor = .secondaryLabelColor
        hint.frame = NSRect(x: pad, y: 6, width: width - pad * 2, height: 14)
        view.addSubview(hint)

        p.contentView = view
        let vf = screen.visibleFrame
        p.setFrameOrigin(NSPoint(x: vf.maxX - width - 16, y: vf.minY + 16))
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; p.animator().alphaValue = 1 }
        panel = p

        NSAccessibility.post(element: view, notification: .announcementRequested,
                             userInfo: [.announcement: Settings.copyToClipboard ? "Screenshot saved and copied" : "Screenshot saved",
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
        scheduleHide(after: 4)
    }

    private func scheduleHide(after seconds: TimeInterval) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.hide() } }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func hide() {
        guard let p = panel else { return }
        panel = nil
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; p.animator().alphaValue = 0 },
                                             completionHandler: { p.orderOut(nil) })
    }
}

private final class ToastView: NSVisualEffectView {
    var onClick: (() -> Void)?
    var onHover: ((Bool) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func mouseUp(with event: NSEvent) { onClick?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}
