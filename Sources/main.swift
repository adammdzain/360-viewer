// 360 Viewer — opens 360° (equirectangular) photos in an interactive sphere viewer,
// and passes every other image straight on to the previous default app (Preview).
//
// Command line (for setup and testing):
//   Pano360 --check FILE...           say whether each file would open as 360°
//   Pano360 --view FILE...            open files in the 360 viewer no matter what (Quick Action)
//   Pano360 --make-default            become the default app for JPEG/TIFF/PNG/HEIC
//   Pano360 --restore-defaults        give those types back to the apps that had them before
//   Pano360 --status                  show current defaults and fallbacks
//   Pano360 --render FILE OUT.png [yaw pitch fov]   render one view (testing)

import AppKit
import ImageIO
import Metal
import SceneKit
import UniformTypeIdentifiers
import simd

let appBundleID = "local.pano360.viewer"
// Types --make-default takes over. DNG is deliberately absent (Info.plist lists it for Open With only), so the
// drone's original DNG frames don't route through the viewer.
let handledTypes: [UTType] = [.jpeg, .tiff, .png, .heic]

// MARK: - Detection

enum Detector {
    /// (is360, reason). A GPano ProjectionType tag decides when present; otherwise a 2:1 image is treated as 360°.
    static func check(_ url: URL) -> (Bool, String) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return (false, "not a readable image") }

        if let md = CGImageSourceCopyMetadataAtIndex(src, 0, nil) {
            var projection: String?
            CGImageMetadataEnumerateTagsUsingBlock(md, nil, [kCGImageMetadataEnumerateRecursively: true] as CFDictionary) { _, tag in
                if (CGImageMetadataTagCopyName(tag) as String?) == "ProjectionType",
                   let ns = CGImageMetadataTagCopyNamespace(tag) as String?, ns.contains("panorama"),
                   let value = CGImageMetadataTagCopyValue(tag) as? String {
                    projection = value
                    return false
                }
                return true
            }
            if let p = projection {
                return (p.lowercased() == "equirectangular", "360 tag: ProjectionType=\(p)")
            }
        }

        guard let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int, h > 0
        else { return (false, "unknown size") }
        let isWide = w >= 2000 && abs(Double(w) / Double(h) - 2.0) < 0.02
        return (isWide, "\(w)×\(h), no 360 tag, \(isWide ? "2:1 shape" : "not 2:1")")
    }

    static func pixelWidth(_ url: URL) -> Int {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        else { return 0 }
        return props[kCGImagePropertyPixelWidth] as? Int ?? 0
    }
}

// MARK: - Image loading

enum Loader {
    static let maxTexture: Int = {
        // Apple silicon and recent Intel GPUs support 16384-pixel textures.
        guard let dev = MTLCreateSystemDefaultDevice() else { return 8192 }
        return dev.supportsFamily(.apple3) || dev.supportsFamily(.mac2) ? 16384 : 8192
    }()

    /// Decodes the image at most `maxPixel` wide, as 8-bit sRGB (16-bit TIFFs are converted).
    static func load(_ url: URL, maxPixel: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        if img.bitsPerComponent == 8, img.colorSpace?.model == .rgb { return img }
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return img }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return ctx.makeImage() ?? img
    }
}

// MARK: - Routing non-360 images to the previous default app

enum Router {
    static func fallbackKey(_ t: UTType) -> String { "fallback.\(t.identifier)" }

    static func fallbackApp(for url: URL) -> URL? {
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
        let match = handledTypes.first { type?.conforms(to: $0) == true }
        let bid = match.flatMap { UserDefaults.standard.string(forKey: fallbackKey($0)) } ?? "com.apple.Preview"
        if bid != appBundleID, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) { return app }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Preview")
    }

    static func openElsewhere(_ urls: [URL]) {
        var groups: [URL: [URL]] = [:]
        for u in urls { if let app = fallbackApp(for: u) { groups[app, default: []].append(u) } }
        for (app, files) in groups {
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = true
            NSWorkspace.shared.open(files, withApplicationAt: app, configuration: cfg)
        }
    }
}

// MARK: - Default-app setup

enum Defaults {
    static func wait(_ work: (@escaping () -> Void) -> Void) {
        var done = false
        work { done = true }
        while !done { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
    }

    static func makeDefault() {
        let me = Bundle.main.bundleURL
        for t in handledTypes {
            if let cur = NSWorkspace.shared.urlForApplication(toOpen: t),
               let bid = Bundle(url: cur)?.bundleIdentifier, bid != appBundleID {
                UserDefaults.standard.set(bid, forKey: Router.fallbackKey(t))
            }
            wait { finish in
                NSWorkspace.shared.setDefaultApplication(at: me, toOpen: t) { err in
                    print("\(t.identifier): \(err.map { "FAILED – \($0.localizedDescription)" } ?? "now opens with 360 Viewer")")
                    finish()
                }
            }
        }
    }

    static func restore() {
        for t in handledTypes {
            let bid = UserDefaults.standard.string(forKey: Router.fallbackKey(t)) ?? "com.apple.Preview"
            guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) else { continue }
            wait { finish in
                NSWorkspace.shared.setDefaultApplication(at: app, toOpen: t) { err in
                    print("\(t.identifier): \(err.map { "FAILED – \($0.localizedDescription)" } ?? "back to \(bid)")")
                    finish()
                }
            }
        }
    }

    static func status() {
        for t in handledTypes {
            let cur = NSWorkspace.shared.urlForApplication(toOpen: t).flatMap { Bundle(url: $0)?.bundleIdentifier } ?? "?"
            let fb = UserDefaults.standard.string(forKey: Router.fallbackKey(t)) ?? "com.apple.Preview"
            print("\(t.identifier): default=\(cur)  non-360 files go to=\(fb)")
        }
    }
}

// MARK: - The sphere view

final class PanoView: SCNView {
    let camNode = SCNNode()
    var yaw: Float = 0
    var pitch: Float = 0
    var fov: CGFloat = 80
    var velocity = CGPoint.zero
    var autoRotate = false
    private var timer: Timer?
    private var lastDrag: TimeInterval = 0
    private let hint = NSTextField(labelWithString:
        "Drag to look around  ·  Scroll or pinch to zoom  ·  F full screen  ·  Space auto-rotate  ·  R reset  ·  P open in Preview")
    let spinner = NSProgressIndicator()
    var fileURL: URL?

    init(panoFrame frame: NSRect) {
        super.init(frame: frame, options: nil)
        let scene = SCNScene()
        let cam = SCNCamera()
        cam.projectionDirection = .vertical
        cam.zNear = 0.01
        cam.zFar = 10
        camNode.camera = cam
        scene.rootNode.addChildNode(camNode)
        scene.background.contents = NSColor.black
        self.scene = scene
        pointOfView = camNode
        backgroundColor = .black
        apply()

        hint.font = .systemFont(ofSize: 12, weight: .medium)
        hint.textColor = .white
        hint.alignment = .center
        hint.wantsLayer = true
        hint.drawsBackground = true
        hint.backgroundColor = NSColor.black.withAlphaComponent(0.55)
        hint.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hint)

        spinner.style = .spinning
        spinner.controlSize = .large
        spinner.appearance = NSAppearance(named: .darkAqua)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(spinner)
        NSLayoutConstraint.activate([
            hint.centerXAnchor.constraint(equalTo: centerXAnchor),
            hint.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
            spinner.centerXAnchor.constraint(equalTo: centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        spinner.startAnimation(nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func setImage(_ img: CGImage) {
        guard let bg = scene?.background else { return }
        bg.contents = img
        bg.minificationFilter = .linear
        bg.magnificationFilter = .linear
        bg.mipFilter = .linear
        spinner.stopAnimation(nil)
        spinner.isHidden = true
    }

    func fadeHint(after seconds: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.8
                self?.hint.animator().alphaValue = 0
            }
        }
    }

    func apply() {
        pitch = max(-.pi / 2 + 0.001, min(.pi / 2 - 0.001, pitch))
        fov = max(15, min(115, fov))
        // yaw 0 faces the centre of the image
        camNode.simdOrientation = simd_quatf(angle: yaw + .pi / 2, axis: [0, 1, 0]) * simd_quatf(angle: pitch, axis: [1, 0, 0])
        camNode.camera?.fieldOfView = fov
    }

    private var radiansPerPoint: Float { Float(fov * .pi / 180) / Float(max(bounds.height, 1)) }

    func pan(_ dx: CGFloat, _ dy: CGFloat) {
        yaw += Float(dx) * radiansPerPoint
        pitch += Float(dy) * radiansPerPoint
        apply()
    }

    func zoom(_ factor: CGFloat) { fov *= factor; apply() }

    // Mouse / trackpad
    override var acceptsFirstResponder: Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    private var lastPoint = NSPoint.zero

    override func mouseDown(with e: NSEvent) {
        velocity = .zero
        lastPoint = e.locationInWindow
        if e.clickCount == 2 { window?.toggleFullScreen(nil) }
        NSCursor.closedHand.set()
    }

    override func mouseDragged(with e: NSEvent) {
        // Track the pointer position rather than event deltas (works for every input source).
        let p = e.locationInWindow
        let dx = p.x - lastPoint.x, dy = lastPoint.y - p.y
        lastPoint = p
        pan(dx, dy)
        velocity = CGPoint(x: dx, y: dy)
        lastDrag = e.timestamp
    }

    override func mouseUp(with e: NSEvent) {
        NSCursor.openHand.set()
        if e.timestamp - lastDrag < 0.06, hypot(velocity.x, velocity.y) > 1.5 { startTimer() } else { velocity = .zero }
    }

    override func scrollWheel(with e: NSEvent) {
        if e.hasPreciseScrollingDeltas && !e.modifierFlags.contains(.command) {
            pan(e.scrollingDeltaX, e.scrollingDeltaY)   // two-finger swipe looks around
        } else {
            let d = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY : e.scrollingDeltaY * 10
            zoom(exp(-d * 0.01))                          // mouse wheel (or ⌘-swipe) zooms
        }
    }

    override func magnify(with e: NSEvent) { zoom(1 / (1 + e.magnification)) }

    override func keyDown(with e: NSEvent) {
        switch e.keyCode {
        case 123: pan(30, 0)     // ←
        case 124: pan(-30, 0)    // →
        case 126: pan(0, 30)     // ↑
        case 125: pan(0, -30)    // ↓
        default:
            switch e.charactersIgnoringModifiers?.lowercased() {
            case "+", "=": zoom(0.85)
            case "-", "_": zoom(1 / 0.85)
            case "r", "0": resetView(nil)
            case " ": toggleAutoRotate(nil)
            case "f": window?.toggleFullScreen(nil)
            case "p": openInDefaultApp(nil)
            default: super.keyDown(with: e)
            }
        }
    }

    @objc func resetView(_ sender: Any?) {
        yaw = 0; pitch = 0; fov = 80; velocity = .zero
        apply()
    }

    @objc func toggleAutoRotate(_ sender: Any?) {
        autoRotate.toggle()
        if autoRotate { startTimer() }
    }

    @objc func openInDefaultApp(_ sender: Any?) {
        guard let url = fileURL else { return }
        Router.openElsewhere([url])
    }

    private func startTimer() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func tick() {
        if autoRotate { yaw -= 0.0025 }
        if hypot(velocity.x, velocity.y) > 0.05 {
            pan(velocity.x, velocity.y)
            velocity = CGPoint(x: velocity.x * 0.93, y: velocity.y * 0.93)
        } else {
            velocity = .zero
        }
        apply()
        if !autoRotate && velocity == .zero { timer?.invalidate(); timer = nil }
    }
}

// MARK: - Viewer window

final class ViewerWindow: NSWindowController, NSWindowDelegate {
    let pano: PanoView
    var onClose: ((ViewerWindow) -> Void)?

    init(url: URL) {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(width: min(1400, screen.width * 0.85), height: min(860, screen.height * 0.85))
        pano = PanoView(panoFrame: NSRect(origin: .zero, size: size))
        pano.fileURL = url
        let win = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable],
                           backing: .buffered, defer: false)
        win.title = url.lastPathComponent
        win.representedURL = url
        win.contentView = pano
        win.collectionBehavior = [.fullScreenPrimary]
        win.tabbingMode = .disallowed
        win.isReleasedWhenClosed = false
        win.minSize = NSSize(width: 480, height: 320)
        win.center()
        super.init(window: win)
        win.delegate = self
        win.makeFirstResponder(pano)
        load(url)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func load(_ url: URL) {
        let fullWidth = Detector.pixelWidth(url)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // Quick low-res pass so something appears at once, then the sharp version.
            let quick = Loader.load(url, maxPixel: 2048)
            DispatchQueue.main.async {
                guard let self else { return }
                if let quick { self.pano.setImage(quick); self.pano.fadeHint(after: 4) } else { self.failed(url) }
            }
            guard quick != nil, fullWidth > 2048 else { return }
            let sharp = Loader.load(url, maxPixel: min(fullWidth, Loader.maxTexture))
            DispatchQueue.main.async { if let sharp { self?.pano.setImage(sharp) } }
        }
    }

    private func failed(_ url: URL) {
        let a = NSAlert()
        a.messageText = "Couldn't read \(url.lastPathComponent)"
        a.informativeText = "Open it in Preview instead?"
        a.addButton(withTitle: "Open in Preview")
        a.addButton(withTitle: "Close")
        if a.runModal() == .alertFirstButtonReturn { Router.openElsewhere([url]) }
        window?.close()
    }

    func windowWillClose(_ notification: Notification) { onClose?(self) }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    var viewers: [ViewerWindow] = []
    var receivedOpen = false

    func applicationWillFinishLaunching(_ n: Notification) { buildMenu() }

    func applicationDidFinishLaunching(_ n: Notification) {
        // Launched by double-clicking the app itself (no file): offer an Open panel.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            if !self.receivedOpen && self.viewers.isEmpty { self.openDocument(nil) }
        }
    }

    func application(_ app: NSApplication, open urls: [URL]) {
        receivedOpen = true
        var flat: [URL] = []
        for u in urls {
            if u.scheme == "pano360" {   // from the "View in 360" Quick Action: always open here
                let items = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems ?? []
                for item in items where item.name == "path" { if let p = item.value { show(URL(fileURLWithPath: p)) } }
            } else if u.isFileURL {
                if Detector.check(u).0 { show(u) } else { flat.append(u) }
            }
        }
        if !flat.isEmpty { Router.openElsewhere(flat) }
        quitIfIdle(after: 1.5)
    }

    func show(_ url: URL) {
        NSApp.setActivationPolicy(.regular)
        let v = ViewerWindow(url: url)
        v.onClose = { [weak self] closed in
            self?.viewers.removeAll { $0 === closed }
            self?.quitIfIdle(after: 0.3)
        }
        if let last = viewers.last?.window { v.window?.setFrameTopLeftPoint(last.cascadeTopLeft(from: .zero)) }
        viewers.append(v)
        v.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func quitIfIdle(after seconds: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            if self.viewers.isEmpty && NSApp.modalWindow == nil { NSApp.terminate(nil) }
        }
    }

    @objc func openDocument(_ sender: Any?) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.message = "Choose 360° photos to view"
        if panel.runModal() == .OK { panel.urls.forEach(show) }
        quitIfIdle(after: 0.3)
    }

    @objc func makeDefault(_ sender: Any?) {
        Defaults.makeDefault()
        let a = NSAlert()
        a.messageText = "360 Viewer now opens JPEG, TIFF, PNG and HEIC files"
        a.informativeText = "360° photos open in the sphere viewer; everything else goes straight to the app that opened it before."
        a.runModal()
    }

    @objc func restoreDefaults(_ sender: Any?) {
        Defaults.restore()
        let a = NSAlert()
        a.messageText = "Previous default apps restored"
        a.runModal()
    }

    private func buildMenu() {
        let main = NSMenu()
        func sub(_ title: String, _ items: [NSMenuItem]) {
            let host = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let m = NSMenu(title: title)
            items.forEach(m.addItem)
            host.submenu = m
            main.addItem(host)
        }
        func item(_ t: String, _ a: Selector?, _ k: String = "", _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k)
            i.keyEquivalentModifierMask = mods
            return i
        }
        let makeDef = item("Use for All Images (360° Auto-Detect)", #selector(makeDefault(_:)))
        makeDef.target = self
        let restore = item("Restore Previous Default Apps", #selector(restoreDefaults(_:)))
        restore.target = self
        sub("360 Viewer", [
            item("About 360 Viewer", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(), makeDef, restore, .separator(),
            item("Hide 360 Viewer", #selector(NSApplication.hide(_:)), "h"),
            item("Quit 360 Viewer", #selector(NSApplication.terminate(_:)), "q"),
        ])
        let open = item("Open…", #selector(openDocument(_:)), "o")
        open.target = self
        sub("File", [
            open,
            item("Open in Preview", #selector(PanoView.openInDefaultApp(_:)), "p", [.command, .shift]),
            .separator(),
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
        ])
        sub("View", [
            item("Reset View", #selector(PanoView.resetView(_:)), "0"),
            item("Auto-Rotate", #selector(PanoView.toggleAutoRotate(_:)), "r"),
            .separator(),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])
        sub("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
        ])
        NSApp.mainMenu = main
    }
}

// MARK: - Offscreen render (testing)

func renderToFile(_ input: URL, _ output: URL, yaw: Float, pitch: Float, fov: CGFloat) -> Bool {
    guard let img = Loader.load(input, maxPixel: Loader.maxTexture) else { return false }
    let view = PanoView(panoFrame: NSRect(x: 0, y: 0, width: 1200, height: 700))
    view.setImage(img)
    view.yaw = yaw; view.pitch = pitch; view.fov = fov
    view.apply()
    let r = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
    r.scene = view.scene
    r.pointOfView = view.camNode
    let snap = r.snapshot(atTime: 0, with: CGSize(width: 1200, height: 700), antialiasingMode: .none)
    guard let tiff = snap.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else { return false }
    return (try? png.write(to: output)) != nil
}

// MARK: - Entry point

let args = Array(CommandLine.arguments.dropFirst())
let cmd = args.first ?? ""
let files = args.dropFirst().map { URL(fileURLWithPath: $0) }

switch cmd {
case "--check":
    for f in files { let (ok, why) = Detector.check(f); print("\(ok ? "360 " : "flat") \(f.lastPathComponent)  (\(why))") }
case "--view":
    var c = URLComponents()
    c.scheme = "pano360"; c.host = "view"
    c.queryItems = files.map { URLQueryItem(name: "path", value: $0.standardizedFileURL.path) }
    if let u = c.url {
        let cfg = NSWorkspace.OpenConfiguration()
        Defaults.wait { finish in
            NSWorkspace.shared.open([u], withApplicationAt: Bundle.main.bundleURL, configuration: cfg) { _, err in
                if let err { print("open failed: \(err.localizedDescription)") }
                finish()
            }
        }
    }
case "--make-default": Defaults.makeDefault()
case "--restore-defaults": Defaults.restore()
case "--status": Defaults.status()
case "--render":
    guard args.count >= 3 else { print("usage: --render IN OUT.png [yaw pitch fov]"); exit(2) }
    let n = args.dropFirst(3).compactMap { Double($0) }
    let deg = { (i: Int, d: Double) -> Double in n.count > i ? n[i] : d }
    let ok = renderToFile(URL(fileURLWithPath: args[1]), URL(fileURLWithPath: args[2]),
                          yaw: Float(deg(0, 0) * .pi / 180), pitch: Float(deg(1, 0) * .pi / 180), fov: deg(2, 80))
    print(ok ? "rendered \(args[2])" : "render failed")
default:
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
