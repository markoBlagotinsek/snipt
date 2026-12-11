import AppKit
import ScreenCaptureKit

/// Runs one capture: freezes every display, lets the user drag a rectangle on one of them,
/// then hands the cropped pixels to `Saver`. Esc or right-click cancels.
@MainActor
final class Capturer {
    static let shared = Capturer()

    private var overlays: [OverlayWindow] = []
    private var keyMonitor: Any?
    private var busy = false

    var isActive: Bool { busy || !overlays.isEmpty }

    func start() {
        guard !isActive else { return }
        // Never touch ScreenCaptureKit without permission: each call would show the system pop-up again.
        guard Permission.hasScreenAccess else { askForPermission(); return }
        busy = true
        Task { @MainActor in
            let shots = await Self.captureScreens()
            busy = false
            guard !shots.isEmpty else {
                let a = NSAlert()
                a.messageText = "Snipt couldn't capture the screen"
                a.informativeText = "Check that Snipt is switched on in System Settings → Privacy & Security → Screen Recording."
                NSApp.activate()
                a.runModal()
                return
            }
            show(shots)
        }
    }

    // MARK: capture every display (frozen, full resolution)

    private static func captureScreens() async -> [(NSScreen, CGImage)] {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        else { return [] }
        let mine = content.applications.filter { $0.processID == getpid() }
        var shots: [(NSScreen, CGImage)] = []
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                  let display = content.displays.first(where: { $0.displayID == number.uint32Value }) else { continue }
            let filter = SCContentFilter(display: display, excludingApplications: mine, exceptingWindows: [])
            let cfg = SCStreamConfiguration()
            let scale = screen.backingScaleFactor
            cfg.width = Int((screen.frame.width * scale).rounded())
            cfg.height = Int((screen.frame.height * scale).rounded())
            cfg.captureResolution = .best
            cfg.showsCursor = false
            if let img = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg) {
                shots.append((screen, img))
            }
        }
        return shots
    }

    // MARK: overlays

    private func show(_ shots: [(NSScreen, CGImage)]) {
        for (screen, image) in shots {
            let w = OverlayWindow(screen: screen, image: image)
            w.selectionView.onSelect = { [weak self] crop, scale in self?.finish(crop, scale: scale, screen: screen) }
            w.selectionView.onCancel = { [weak self] in self?.cancel() }
            overlays.append(w)
        }
        // The overlays take the keyboard without making Snipt the active app, so the app you're in
        // keeps focus: no menu bar or title bar redraw when a capture starts or ends.
        for w in overlays {
            w.alphaValue = 0
            w.orderFrontRegardless()
        }
        // Fade the dimming in instead of switching it on in one frame.
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            for w in overlays { w.animator().alphaValue = 1 }
        }
        // Keyboard goes to the overlay under the pointer.
        let mouse = NSEvent.mouseLocation
        (overlays.first { $0.frame.contains(mouse) } ?? overlays.first)?.makeKey()
        NSCursor.crosshair.set()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.cancel(); return nil }   // Esc
            return event
        }
    }

    private func close() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        let closing = overlays
        overlays.removeAll()
        NSCursor.arrow.set()
        // Fade out quickly; the frozen picture matches the live screen, so only the dimming lifts.
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.08
            for w in closing { w.animator().alphaValue = 0 }
        }, completionHandler: {
            for w in closing { w.orderOut(nil) }
        })
    }

    func cancel() { close() }

    private func finish(_ image: CGImage, scale: CGFloat, screen: NSScreen) {
        close()
        guard let shot = Saver.encode(image, scale: scale) else {
            alert("Couldn't save the screenshot", "The image couldn't be converted to PNG.")
            return
        }
        // Clipboard first: if writing the file fails, the screenshot isn't lost.
        if Settings.copyToClipboard { shot.copyToClipboard() }
        save(shot, image: image, scale: scale, screen: screen)
    }

    /// Writes the file; on failure keeps the screenshot on the clipboard and offers another folder.
    private func save(_ shot: Saver.Shot, image: CGImage, scale: CGFloat, screen: NSScreen) {
        do {
            let url = try shot.write()
            if Settings.showToast { Toast.shared.show(image: image, scale: scale, url: url, on: screen) }
        } catch {
            if !Settings.copyToClipboard { shot.copyToClipboard() }
            let a = NSAlert()
            a.messageText = "Couldn't save to “\(Settings.saveFolder.lastPathComponent)”"
            a.informativeText = "\(error.localizedDescription)\n\nThe screenshot is on the clipboard, so it isn't lost. Choose another folder to save it there."
            a.addButton(withTitle: "Choose Folder…")
            let canUseDefault = !Settings.usesDefaultFolder
            if canUseDefault { a.addButton(withTitle: "Save to “\(Settings.defaultFolder.lastPathComponent)”") }
            a.addButton(withTitle: "Keep on Clipboard")
            NSApp.activate()
            switch a.runModal() {
            case .alertFirstButtonReturn:
                guard let folder = Settings.pickFolder() else { return }
                Settings.saveFolder = folder
            case .alertSecondButtonReturn where canUseDefault:
                UserDefaults.standard.removeObject(forKey: "saveFolder")
            default:
                return
            }
            save(shot, image: image, scale: scale, screen: screen)
        }
    }

    private func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate()
        a.runModal()
    }

    private func askForPermission() {
        let a = NSAlert()
        a.messageText = "Snipt needs Screen Recording permission"
        a.informativeText = "Open System Settings → Privacy & Security → Screen Recording and switch Snipt on. If it isn't listed, drag Snipt from the Finder window into the list. Then restart Snipt from its menu."
        a.addButton(withTitle: "Open Settings")
        a.addButton(withTitle: "Cancel")
        NSApp.activate()
        if a.runModal() == .alertFirstButtonReturn { Permission.openScreenRecordingSettings() }
    }
}

/// Borderless panel covering one display, showing its frozen picture. It is non-activating:
/// it receives keys (Esc) while the app you were using stays frontmost.
final class OverlayWindow: NSPanel {
    let selectionView: SelectionView

    init(screen: NSScreen, image: CGImage) {
        selectionView = SelectionView(image: image)
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .screenSaver
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = selectionView
    }

    override var canBecomeKey: Bool { true }
}

/// Draws the frozen screen dimmed, a crosshair, the selection in full brightness and its size.
final class SelectionView: NSView {
    let image: CGImage
    var onSelect: ((CGImage, CGFloat) -> Void)?
    var onCancel: (() -> Void)?

    private var anchor: NSPoint?
    private var current: NSPoint?
    private var pointer: NSPoint?

    init(image: CGImage) {
        self.image = image
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Pixels per point of this display's picture.
    private var pixelScale: CGFloat { bounds.width > 0 ? CGFloat(image.width) / bounds.width : 1 }

    private var selection: NSRect? {
        guard let a = anchor, let c = current else { return nil }
        return NSRect(x: min(a.x, c.x), y: min(a.y, c.y), width: abs(a.x - c.x), height: abs(a.y - c.y))
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate,
                                                               .activeAlways, .inVisibleRect], owner: self))
    }

    override func viewDidMoveToWindow() {
        if let w = window {
            let p = w.mouseLocationOutsideOfEventStream
            pointer = bounds.contains(p) ? p : nil
        }
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
    override func mouseEntered(with event: NSEvent) {
        window?.makeKey()
        NSCursor.crosshair.set()
    }
    override func mouseExited(with event: NSEvent) { pointer = nil; needsDisplay = true }
    override func mouseMoved(with event: NSEvent) {
        pointer = convert(event.locationInWindow, from: nil)
        NSCursor.crosshair.set()
        needsDisplay = true
    }

    private func clamped(_ event: NSEvent) -> NSPoint {
        let p = convert(event.locationInWindow, from: nil)
        return NSPoint(x: min(max(p.x, 0), bounds.width), y: min(max(p.y, 0), bounds.height))
    }

    override func mouseDown(with event: NSEvent) {
        anchor = clamped(event)
        current = anchor
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        current = clamped(event)
        pointer = current
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        current = clamped(event)
        guard let r = selection, r.width >= 3, r.height >= 3 else {
            // A click without a drag: keep waiting for a real selection.
            anchor = nil; current = nil; needsDisplay = true
            return
        }
        let s = pixelScale
        let px = CGRect(x: r.minX * s, y: (bounds.height - r.maxY) * s, width: r.width * s, height: r.height * s).integral
        guard let crop = image.cropping(to: px) else { onCancel?(); return }
        onSelect?(crop, s)
    }

    override func rightMouseDown(with event: NSEvent) { onCancel?() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onCancel?() } else { super.keyDown(with: event) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.interpolationQuality = .none
        ctx.draw(image, in: bounds)

        // Dim everything outside the selection.
        let dim = NSBezierPath(rect: bounds)
        if let r = selection { dim.append(NSBezierPath(rect: r)); dim.windingRule = .evenOdd }
        NSColor.black.withAlphaComponent(0.45).setFill()
        dim.fill()

        if let r = selection {
            NSColor.white.setStroke()
            let border = NSBezierPath(rect: r.insetBy(dx: -0.5, dy: -0.5))
            border.lineWidth = 1
            border.stroke()
            NSColor.black.withAlphaComponent(0.6).setStroke()
            let outer = NSBezierPath(rect: r.insetBy(dx: -1.5, dy: -1.5))
            outer.lineWidth = 1
            outer.setLineDash([4, 4], count: 2, phase: 0)
            outer.stroke()
            let s = pixelScale
            drawLabel("\(Int((r.width * s).rounded())) × \(Int((r.height * s).rounded()))", near: r)
        } else if let p = pointer {
            // Full-screen crosshair guides.
            NSColor.white.withAlphaComponent(0.55).setStroke()
            let guides = NSBezierPath()
            guides.move(to: NSPoint(x: 0, y: p.y.rounded() + 0.5)); guides.line(to: NSPoint(x: bounds.width, y: p.y.rounded() + 0.5))
            guides.move(to: NSPoint(x: p.x.rounded() + 0.5, y: 0)); guides.line(to: NSPoint(x: p.x.rounded() + 0.5, y: bounds.height))
            guides.lineWidth = 1
            guides.setLineDash([3, 3], count: 2, phase: 0)
            guides.stroke()
            let s = pixelScale
            drawLabel("\(Int((p.x * s).rounded())), \(Int(((bounds.height - p.y) * s).rounded()))",
                      near: NSRect(origin: p, size: .zero))
        }
    }

    /// A small dark pill with `text`, placed under the bottom-right of `r` (or inside when there's no room).
    private func drawLabel(_ text: String, near r: NSRect) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let str = NSAttributedString(string: text, attributes: attrs)
        let size = str.size()
        let pad = NSSize(width: 8, height: 4)
        var box = NSRect(x: r.maxX - size.width - pad.width * 2 + (r.width == 0 ? size.width + pad.width * 2 + 12 : 0),
                         y: r.minY - size.height - pad.height * 2 - 8,
                         width: size.width + pad.width * 2, height: size.height + pad.height * 2)
        if box.minY < 4 { box.origin.y = r.minY + 8 }
        if box.maxX > bounds.width - 4 { box.origin.x = bounds.width - box.width - 4 }
        if box.minX < 4 { box.origin.x = 4 }
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
        str.draw(at: NSPoint(x: box.minX + pad.width, y: box.minY + pad.height))
    }
}

/// Encodes a capture once, then writes it and/or copies it to the clipboard.
enum Saver {
    struct Shot {
        let png: Data
        let tiff: Data?

        func copyToClipboard() {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.declareTypes([.png, .tiff], owner: nil)
            pb.setData(png, forType: .png)
            if let tiff { pb.setData(tiff, forType: .tiff) }
        }

        /// Writes a new PNG in the save folder and returns its location.
        func write() throws -> URL {
            let url = try Settings.nextFileURL()
            try png.write(to: url, options: .atomic)
            return url
        }
    }

    static func encode(_ image: CGImage, scale: CGFloat) -> Shot? {
        let rep = NSBitmapImageRep(cgImage: image)
        // Point size = pixels / scale, so a Retina capture is stored at 144 dpi like macOS's own screenshots.
        rep.size = NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
        return Shot(png: png, tiff: rep.tiffRepresentation)
    }
}
