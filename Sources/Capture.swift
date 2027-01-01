import AppKit
import ImageIO
import QuartzCore
import ScreenCaptureKit
import UniformTypeIdentifiers

/// Runs one capture: freezes every display, lets the user drag a rectangle on one of them,
/// then hands the cropped pixels to `Saver`. Esc or right-click cancels.
@MainActor
final class Capturer {
    static let shared = Capturer()

    private var overlays: [OverlayWindow] = []
    private var keyMonitor: Any?
    private var busy = false
    /// Counts capture attempts, so one that timed out is ignored if it finishes after all.
    private var attempt = 0
    private static let timeout: TimeInterval = 8
    /// Displays and this app's SCRunningApplication, fetched ahead of time so a capture doesn't wait for it.
    private var content: SCShareableContent?

    var isActive: Bool { busy || !overlays.isEmpty }

    private init() {
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                Capturer.shared.content = nil
                Capturer.shared.prewarm()
            }
        }
    }

    /// Fetches the shareable content in the background. Only with permission: without it,
    /// ScreenCaptureKit would show the system pop-up.
    func prewarm() {
        guard content == nil, Permission.hasScreenAccess else { return }
        Task { @MainActor in
            if let c = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) {
                content = c
            }
        }
    }

    func start() {
        guard !isActive else { return }
        // Never touch ScreenCaptureKit without permission: each call would show the system pop-up again.
        guard Permission.hasScreenAccess else { askForPermission(); return }
        busy = true
        attempt += 1
        let current = attempt
        // macOS sometimes never answers a capture; without this the shortcut would stay dead.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.timeout) { [weak self] in
            guard let self, self.busy, self.attempt == current else { return }
            self.attempt += 1
            self.busy = false
            self.content = nil
            self.alert("Snipt couldn't capture the screen", "macOS didn't respond in time. Try again.")
        }
        Task { @MainActor in
            var shots = await captureScreens(fresh: false)
            if shots.isEmpty, attempt == current { shots = await captureScreens(fresh: true) }   // cached displays may be stale
            guard attempt == current else { return }   // timed out meanwhile
            busy = false
            guard !shots.isEmpty else {
                alert("Snipt couldn't capture the screen",
                      "Check that Snipt is switched on in System Settings → Privacy & Security → Screen Recording.")
                return
            }
            show(shots)
        }
    }

    // MARK: capture every display (frozen, full resolution, all at once)

    private struct Job: @unchecked Sendable {
        let index: Int
        let filter: SCContentFilter
        let config: SCStreamConfiguration
    }

    private func captureScreens(fresh: Bool) async -> [(NSScreen, CGImage)] {
        if fresh || content == nil {
            content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        }
        guard let content else { return [] }
        let mine = content.applications.filter { $0.processID == getpid() }
        let screens = NSScreen.screens
        var jobs: [Job] = []
        for (i, screen) in screens.enumerated() {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                  let display = content.displays.first(where: { $0.displayID == number.uint32Value }) else { continue }
            let cfg = SCStreamConfiguration()
            let scale = screen.backingScaleFactor
            cfg.width = Int((screen.frame.width * scale).rounded())
            cfg.height = Int((screen.frame.height * scale).rounded())
            cfg.captureResolution = .best
            cfg.showsCursor = false
            jobs.append(Job(index: i,
                            filter: SCContentFilter(display: display, excludingApplications: mine, exceptingWindows: []),
                            config: cfg))
        }
        let images = await Self.capture(jobs)
        return jobs.compactMap { job in images[job.index].map { (screens[job.index], $0) } }
    }

    /// Captures every display in parallel, off the main actor.
    nonisolated private static func capture(_ jobs: [Job]) async -> [Int: CGImage] {
        await withTaskGroup(of: (Int, CGImage?).self) { group in
            for job in jobs {
                group.addTask {
                    (job.index, try? await SCScreenshotManager.captureImage(contentFilter: job.filter,
                                                                            configuration: job.config))
                }
            }
            var out: [Int: CGImage] = [:]
            for await (i, img) in group { if let img { out[i] = img } }
            return out
        }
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

    private func finish(_ crop: CGImage, scale: CGFloat, screen: NSScreen) {
        close()
        let pointSize = NSSize(width: CGFloat(crop.width) / scale, height: CGFloat(crop.height) / scale)
        Task { @MainActor in
            // Encoding and the thumbnail run off the main thread, so the fade-out never stalls.
            let encoded = await Task.detached(priority: .userInitiated) {
                (Saver.encodePNG(crop, scale: scale), Saver.thumbnail(crop, maxPixel: 440))
            }.value
            guard let png = encoded.0 else {
                alert("Couldn't save the screenshot", "The image couldn't be converted to PNG.")
                return
            }
            let shot = Saver.Shot(png: png, thumbnail: encoded.1, pointSize: pointSize)
            // Clipboard first: if writing the file fails, the screenshot isn't lost.
            if Settings.copyToClipboard { shot.copyToClipboard() }
            await save(shot, screen: screen)
        }
    }

    /// Writes the file; on failure keeps the screenshot on the clipboard and offers another folder.
    private func save(_ shot: Saver.Shot, screen: NSScreen) async {
        do {
            let url = try await Task.detached(priority: .userInitiated) { try shot.write() }.value
            if Settings.showToast, let thumb = shot.thumbnail {
                Toast.shared.show(thumbnail: thumb, pointSize: shot.pointSize, url: url, on: screen)
            }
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
            await save(shot, screen: screen)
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
        selectionView = SelectionView(image: image, scale: screen.backingScaleFactor)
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

/// Shows the frozen screen dimmed, a crosshair, the selection in full brightness and its size.
/// Everything is Core Animation layers: the frozen picture is set once as layer contents, and a
/// mouse move only changes a few shape paths, so nothing full-screen is redrawn on the CPU.
final class SelectionView: NSView {
    let image: CGImage
    var onSelect: ((CGImage, CGFloat) -> Void)?
    var onCancel: (() -> Void)?

    private var anchor: NSPoint?
    private var current: NSPoint?
    private var pointer: NSPoint?

    private let dimLayer = CAShapeLayer()
    private let borderLayer = CAShapeLayer()
    private let outerLayer = CAShapeLayer()
    private let guidesLayer = CAShapeLayer()
    private let labelLayer = CALayer()
    private let labelText = CATextLayer()
    private let labelFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)

    init(image: CGImage, scale: CGFloat) {
        self.image = image
        super.init(frame: .zero)
        // Layer-hosting: AppKit never draws this view; the root layer shows the frozen picture.
        let root = CALayer()
        root.contents = image
        root.contentsGravity = .resize
        root.magnificationFilter = .nearest
        root.contentsScale = scale
        root.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer = root
        wantsLayer = true

        dimLayer.fillRule = .evenOdd
        dimLayer.fillColor = NSColor.black.withAlphaComponent(0.45).cgColor
        borderLayer.fillColor = nil
        borderLayer.strokeColor = NSColor.white.cgColor
        borderLayer.lineWidth = 1
        outerLayer.fillColor = nil
        outerLayer.strokeColor = NSColor.black.withAlphaComponent(0.6).cgColor
        outerLayer.lineWidth = 1
        outerLayer.lineDashPattern = [4, 4]
        guidesLayer.fillColor = nil
        guidesLayer.strokeColor = NSColor.white.withAlphaComponent(0.55).cgColor
        guidesLayer.lineWidth = 1
        guidesLayer.lineDashPattern = [3, 3]
        labelLayer.backgroundColor = NSColor.black.withAlphaComponent(0.75).cgColor
        labelLayer.cornerRadius = 5
        labelText.font = labelFont
        labelText.fontSize = labelFont.pointSize
        labelText.foregroundColor = NSColor.white.cgColor
        labelText.contentsScale = scale
        labelLayer.addSublayer(labelText)
        for l in [dimLayer, borderLayer, outerLayer, guidesLayer, labelLayer] as [CALayer] {
            l.contentsScale = scale
            root.addSublayer(l)
        }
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
        updateLayers()
    }

    override func layout() {
        super.layout()
        updateLayers()
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
    override func mouseEntered(with event: NSEvent) {
        window?.makeKey()
        NSCursor.crosshair.set()
    }
    override func mouseExited(with event: NSEvent) { pointer = nil; updateLayers() }
    override func mouseMoved(with event: NSEvent) {
        pointer = convert(event.locationInWindow, from: nil)
        NSCursor.crosshair.set()
        updateLayers()
    }

    private func clamped(_ event: NSEvent) -> NSPoint {
        let p = convert(event.locationInWindow, from: nil)
        return NSPoint(x: min(max(p.x, 0), bounds.width), y: min(max(p.y, 0), bounds.height))
    }

    override func mouseDown(with event: NSEvent) {
        anchor = clamped(event)
        current = anchor
        updateLayers()
    }

    override func mouseDragged(with event: NSEvent) {
        current = clamped(event)
        pointer = current
        updateLayers()
    }

    override func mouseUp(with event: NSEvent) {
        current = clamped(event)
        guard let r = selection, r.width >= 3, r.height >= 3 else {
            // A click without a drag: keep waiting for a real selection.
            anchor = nil; current = nil; updateLayers()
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

    /// Moves the dim, border, guides and label to the current state, without implicit animations.
    private func updateLayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let b = bounds
        for l in [dimLayer, borderLayer, outerLayer, guidesLayer] { l.frame = b }

        let dim = CGMutablePath()
        dim.addRect(b)
        if let r = selection { dim.addRect(r) }
        dimLayer.path = dim

        let s = pixelScale
        if let r = selection {
            borderLayer.path = CGPath(rect: r.insetBy(dx: -0.5, dy: -0.5), transform: nil)
            outerLayer.path = CGPath(rect: r.insetBy(dx: -1.5, dy: -1.5), transform: nil)
            guidesLayer.path = nil
            placeLabel("\(Int((r.width * s).rounded())) × \(Int((r.height * s).rounded()))", near: r)
        } else if let p = pointer {
            borderLayer.path = nil
            outerLayer.path = nil
            let y = p.y.rounded() + 0.5, x = p.x.rounded() + 0.5
            let guides = CGMutablePath()
            guides.move(to: CGPoint(x: 0, y: y)); guides.addLine(to: CGPoint(x: b.width, y: y))
            guides.move(to: CGPoint(x: x, y: 0)); guides.addLine(to: CGPoint(x: x, y: b.height))
            guidesLayer.path = guides
            placeLabel("\(Int((p.x * s).rounded())), \(Int(((b.height - p.y) * s).rounded()))",
                       near: NSRect(origin: p, size: .zero))
        } else {
            borderLayer.path = nil
            outerLayer.path = nil
            guidesLayer.path = nil
            labelLayer.isHidden = true
        }
    }

    /// A small dark pill with `text`, placed under the bottom-right of `r` (or inside when there's no room).
    private func placeLabel(_ text: String, near r: NSRect) {
        let size = (text as NSString).size(withAttributes: [.font: labelFont])
        let pad = NSSize(width: 8, height: 4)
        var box = NSRect(x: r.maxX - size.width - pad.width * 2 + (r.width == 0 ? size.width + pad.width * 2 + 12 : 0),
                         y: r.minY - size.height - pad.height * 2 - 8,
                         width: ceil(size.width) + pad.width * 2, height: ceil(size.height) + pad.height * 2)
        if box.minY < 4 { box.origin.y = r.minY + 8 }
        if box.maxX > bounds.width - 4 { box.origin.x = bounds.width - box.width - 4 }
        if box.minX < 4 { box.origin.x = 4 }
        labelLayer.isHidden = false
        labelLayer.frame = box
        labelText.frame = NSRect(x: pad.width, y: pad.height, width: ceil(size.width), height: ceil(size.height))
        labelText.string = text
    }
}

/// Encodes a capture once, then writes it and/or copies it to the clipboard.
enum Saver {
    struct Shot: @unchecked Sendable {
        let png: Data
        /// A small copy for the confirmation, so the full-display buffer can be freed right away.
        let thumbnail: CGImage?
        let pointSize: NSSize

        /// PNG on the clipboard; TIFF only if an app asks for it.
        @MainActor func copyToClipboard() {
            let item = NSPasteboardItem()
            item.setData(png, forType: .png)
            let provider = TIFFProvider(png: png)
            item.setDataProvider(provider, forTypes: [.tiff])
            TIFFProvider.current = provider
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.writeObjects([item])
        }

        /// Writes a new PNG in the save folder and returns its location.
        func write() throws -> URL {
            let url = try Settings.nextFileURL()
            try png.write(to: url, options: .atomic)
            return url
        }
    }

    /// PNG through ImageIO, tagged 72 × scale dpi (144 dpi on Retina, like macOS's own screenshots).
    nonisolated static func encodePNG(_ image: CGImage, scale: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        let dpi = 72 * scale
        CGImageDestinationAddImage(dest, image, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    /// A downscaled copy whose longer side is at most `maxPixel`.
    nonisolated static func thumbnail(_ image: CGImage, maxPixel: Int) -> CGImage? {
        let f = min(1, CGFloat(maxPixel) / CGFloat(max(image.width, image.height, 1)))
        let w = max(1, Int((CGFloat(image.width) * f).rounded())), h = max(1, Int((CGFloat(image.height) * f).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                      | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }
}

/// Builds the clipboard's TIFF only when an app pastes asking for TIFF (it's ~30 MB for a full screen).
private final class TIFFProvider: NSObject, NSPasteboardItemDataProvider {
    /// The pasteboard doesn't keep its provider alive, so the latest one is held here.
    @MainActor static var current: TIFFProvider?
    let png: Data

    init(png: Data) { self.png = png }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard type == .tiff, let tiff = NSBitmapImageRep(data: png)?.tiffRepresentation else { return }
        item.setData(tiff, forType: .tiff)
    }

    func pasteboardFinishedWithDataProvider(_ pasteboard: NSPasteboard) {
        DispatchQueue.main.async { MainActor.assumeIsolated { if TIFFProvider.current === self { TIFFProvider.current = nil } } }
    }
}
