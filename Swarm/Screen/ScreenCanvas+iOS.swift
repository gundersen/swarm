import SwiftUI
import UIKit
import GameController
import Synchronization
import Metal
import QuartzCore
import os
import RoyalVNCKit

/// The remote screen on iPhone and iPad, scaled to fit and zoomable, pointed at like a
/// touchscreen or, in cursor mode, a trackpad; typing comes from either keyboard.
struct ScreenCanvas: UIViewRepresentable {
    let session: ScreenSession
    var cursorMode: Bool
    var showsKeyBar: Bool
    var secureKeys: Bool
    @Binding var keyboard: Bool

    func makeUIView(context: Context) -> ScreenCanvasView {
        let view = ScreenCanvasView(session: session)
        view.onKeyboardChange = { shown in
            if keyboard != shown { keyboard = shown }
        }
        return view
    }

    func updateUIView(_ view: ScreenCanvasView, context: Context) {
        view.cursorMode = cursorMode
        view.showsKeyBar = showsKeyBar
        view.secureKeys = secureKeys
        view.setFramebuffer(generation: session.generation)
        view.setKeyboard(keyboard)
    }

    static func dismantleUIView(_ view: ScreenCanvasView, coordinator: ()) {
        view.stop()
    }
}

final class ScreenCanvasView: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate, ScreenSink, UIKeyInput {
    private let session: ScreenSession
    private let scroll = UIScrollView()
    private let content = UIView()
    private let cursorLayer = CALayer()
    private var link: CADisplayLink?
    private let renderer = ScreenRenderer()
    private let dirty = Atomic<Bool>(false)
    private var generation = -1
    private var hotspot: CGPoint = .zero

    var cursorMode = false {
        didSet { if cursorMode != oldValue { showCursor() } }
    }
    var showsKeyBar = false {
        didSet { if showsKeyBar != oldValue, isFirstResponder { reloadInputViews() } }
    }
    /// A secure keyboard that shows no suggestions and learns nothing, since the remote password field can't be detected.
    var secureKeys = false {
        didSet { if secureKeys != oldValue, isFirstResponder { reloadInputViews() } }
    }
    var onKeyboardChange: ((Bool) -> Void)?
    /// Whether the on-screen keyboard was asked for.
    private var wantsKeyboard = false

    init(session: ScreenSession) {
        self.session = session
        super.init(frame: .zero)
        backgroundColor = .black

        scroll.delegate = self
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.bouncesZoom = true
        scroll.decelerationRate = .fast
        scroll.panGestureRecognizer.minimumNumberOfTouches = 2
        addSubview(scroll)

        content.layer.magnificationFilter = .linear
        content.layer.minificationFilter = .trilinear
        content.layer.contentsGravity = .resize
        content.layer.borderColor = UIColor(white: 1, alpha: 0.14).cgColor
        scroll.addSubview(content)

        cursorLayer.anchorPoint = .zero
        cursorLayer.magnificationFilter = .nearest
        cursorLayer.zPosition = 1
        content.layer.addSublayer(cursorLayer)

        addGestures()
        session.sink = self

        let link = CADisplayLink(target: WeakDisplayLinkTarget(self), selector: #selector(WeakDisplayLinkTarget.tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link

        NotificationCenter.default.addObserver(self, selector: #selector(keyboardConnected),
                                               name: .GCKeyboardDidConnect, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardShown),
                                               name: UIResponder.keyboardDidShowNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardHidden),
                                               name: UIResponder.keyboardDidHideNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func stop() {
        link?.invalidate()
        link = nil
        if session.sink === self { session.sink = nil }
    }

    // MARK: - Pixels

    nonisolated func screenChanged() {
        dirty.store(true, ordering: .relaxed)
    }

    nonisolated func cursorChanged(_ cursor: VNCCursor) {
        let visible = !cursor.isEmpty && Self.hasInk(cursor)
        let image = visible ? cursor.cgImage : nil
        let size = cursor.cgSize
        let hot = cursor.cgHotspot
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let image { remoteCursor = (image, size, hot) }
            remoteHidden = image == nil
            showCursor()
        }
    }

    /// The Mac's last visible pointer.
    private var remoteCursor: (image: CGImage, size: CGSize, hotspot: CGPoint)?
    /// The Mac hid its pointer (it sends an empty or clear cursor, as while typing) or sent none yet.
    private var remoteHidden = true

    /// Shows the Mac's pointer, or in cursor mode an arrow while the Mac hides its own,
    /// so the aim never disappears.
    private func showCursor() {
        let shown: (image: CGImage, size: CGSize, hotspot: CGPoint)?
        if !remoteHidden {
            shown = remoteCursor
        } else if cursorMode {
            shown = Self.arrow
        } else {
            shown = nil
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cursorLayer.contents = shown?.image
        if let shown {
            cursorLayer.bounds = CGRect(origin: .zero, size: shown.size)
            hotspot = shown.hotspot
        }
        placeCursor()
        CATransaction.commit()
    }

    private nonisolated static func hasInk(_ cursor: VNCCursor) -> Bool {
        let step = max(cursor.bytesPerPixel, 1)
        guard step == 4 else { return true }
        return cursor.imageData.withUnsafeBytes { raw in
            stride(from: 3, to: raw.count, by: 4).contains { raw[$0] != 0 }
        }
    }

    /// The Mac's arrow at Retina size, until the Mac sends its own pointer.
    private static let arrow: (image: CGImage, size: CGSize, hotspot: CGPoint)? = {
        let points: [CGPoint] = [
            .init(x: 0, y: 0), .init(x: 0, y: 17), .init(x: 4, y: 13), .init(x: 7, y: 20),
            .init(x: 10, y: 19), .init(x: 7, y: 12), .init(x: 12, y: 12),
        ]
        let size = CGSize(width: 32, height: 46)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let path = UIBezierPath()
            path.move(to: CGPoint(x: points[0].x * 2 + 3, y: points[0].y * 2 + 3))
            for p in points.dropFirst() { path.addLine(to: CGPoint(x: p.x * 2 + 3, y: p.y * 2 + 3)) }
            path.close()
            path.lineJoinStyle = .round
            path.lineWidth = 3
            Theme.platformColor(Theme.palette.onBackdrop).setStroke()
            path.stroke()
            Theme.platformColor(Theme.palette.backdrop).setFill()
            path.fill()
        }
        guard let cg = image.cgImage else { return nil }
        return (cg, size, CGPoint(x: 3, y: 3))
    }()

    fileprivate func tick() {
        guard dirty.exchange(false, ordering: .relaxed), let fb = session.framebuffer else { return }
        switch renderer.draw(fb) {
        case .drawn: break
        case .skipped: dirty.store(true, ordering: .relaxed)
        case .noMetal: content.layer.contents = fb.cgImage
        }
    }

    func setFramebuffer(generation: Int) {
        guard generation != self.generation else { return }
        self.generation = generation
        let size = session.size
        guard size.width > 0 else { return }
        scroll.zoomScale = 1
        content.frame = CGRect(origin: .zero, size: size)
        scroll.contentSize = size
        renderer.attach(to: content.layer, below: cursorLayer, size: size)
        dirty.store(true, ordering: .relaxed)
        fit(reset: true)
        placeCursor()
        if GCKeyboard.coalesced != nil { _ = becomeFirstResponder() }
    }

    // MARK: - Fit and zoom

    override func layoutSubviews() {
        super.layoutSubviews()
        let changed = scroll.frame != bounds
        scroll.frame = bounds
        if changed { fit(reset: scroll.zoomScale <= scroll.minimumZoomScale + 0.0001) }
    }

    /// Fits the whole screen; zoom stops once a remote pixel is two of ours.
    private func fit(reset: Bool) {
        let size = session.size
        guard size.width > 0, bounds.width > 0 else { return }
        let fitScale = min(bounds.width / size.width, bounds.height / size.height)
        scroll.minimumZoomScale = fitScale
        scroll.maximumZoomScale = max(fitScale * 6, 2 / max(traitCollection.displayScale, 1))
        if reset || scroll.zoomScale < fitScale { scroll.zoomScale = fitScale }
        center()
        edge()
    }

    private func center() {
        let w = content.frame.width, h = content.frame.height
        scroll.contentInset = UIEdgeInsets(
            top: max(0, (bounds.height - h) / 2), left: max(0, (bounds.width - w) / 2),
            bottom: 0, right: 0)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }
    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        center()
        placeCursor()
        edge()
    }

    /// Keeps the hairline round the screen the same width at any zoom.
    private func edge() {
        content.layer.borderWidth = 1 / max(traitCollection.displayScale, 1) / scroll.zoomScale
    }

    private var zoomedIn: Bool { scroll.zoomScale > scroll.minimumZoomScale + 0.0001 }

    // MARK: - Pointing

    private func addGestures() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        let twoTap = UITapGestureRecognizer(target: self, action: #selector(twoTapped))
        twoTap.numberOfTouchesRequired = 2
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
        pan.maximumNumberOfTouches = 1
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held))
        hold.allowableMovement = 12
        hold.minimumPressDuration = 0.45
        let wheel = UIPanGestureRecognizer(target: self, action: #selector(wheeled))
        wheel.minimumNumberOfTouches = 2
        wheel.maximumNumberOfTouches = 2
        wheel.allowedScrollTypesMask = .continuous
        wheel.delegate = self
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(hovered))
        for g in [tap, twoTap, pan, hold, wheel, hover] as [UIGestureRecognizer] { addGestureRecognizer(g) }
    }

    @objc private func hovered(_ g: UIHoverGestureRecognizer) {
        guard g.state == .began || g.state == .changed else { return }
        session.move(to: point(g))
        placeCursor()
    }

    /// Two-finger scrolling runs beside the scroll view's pan and steps aside when zoomed in,
    /// but stays clear of pinch-to-zoom so zooming doesn't also send scroll wheel events.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        other !== scroll.pinchGestureRecognizer
    }

    private func point(_ g: UIGestureRecognizer) -> CGPoint { g.location(in: content) }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        let p = cursorMode ? session.pointer : point(g)
        session.click(at: p)
        placeCursor()
    }

    @objc private func twoTapped(_ g: UITapGestureRecognizer) {
        let p = cursorMode ? session.pointer : point(g)
        session.click(.right, at: p)
        placeCursor()
    }

    private var lastPan: CGPoint = .zero
    private var dragging = false

    @objc private func panned(_ g: UIPanGestureRecognizer) {
        let p = point(g)
        switch g.state {
        case .began:
            lastPan = p
            if !cursorMode {
                let start = CGPoint(x: p.x - g.translation(in: content).x, y: p.y - g.translation(in: content).y)
                session.move(to: start)
                session.press(.left, at: start)
                session.move(to: p)
                dragging = true
            }
        case .changed:
            if cursorMode {
                moveBy(p, from: lastPan)
            } else {
                session.move(to: p)
            }
            lastPan = p
        default:
            if dragging {
                session.release(.left, at: cursorMode ? session.pointer : p)
                dragging = false
            }
        }
        placeCursor()
    }

    /// Moves the pointer by the finger's movement, like a trackpad.
    private func moveBy(_ p: CGPoint, from last: CGPoint) {
        let pointer = session.pointer
        session.move(to: CGPoint(x: pointer.x + (p.x - last.x) * 1.4, y: pointer.y + (p.y - last.y) * 1.4))
        if zoomedIn { keepPointerVisible() }
    }

    @objc private func held(_ g: UILongPressGestureRecognizer) {
        let p = point(g)
        if !cursorMode {
            if g.state == .began {
                session.click(.right, at: p)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
            placeCursor()
            return
        }
        switch g.state {
        case .began:
            lastPan = p
            session.press(.left, at: session.pointer)
            dragging = true
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .changed:
            moveBy(p, from: lastPan)
            lastPan = p
        default:
            if dragging {
                session.release(.left, at: session.pointer)
                dragging = false
            }
        }
        placeCursor()
    }

    private var wheelLeft: CGPoint = .zero

    @objc private func wheeled(_ g: UIPanGestureRecognizer) {
        guard !zoomedIn else { wheelLeft = .zero; return }
        if g.state == .began {
            wheelLeft = .zero
            if !cursorMode { session.move(to: point(g)) }
        }
        let t = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        wheelLeft.x += t.x
        wheelLeft.y += t.y
        let step: CGFloat = 10
        let dy = Int(wheelLeft.y / step), dx = Int(wheelLeft.x / step)
        if dy != 0 {
            session.scroll(dy > 0 ? .up : .down, steps: UInt32(abs(dy)))
            wheelLeft.y -= CGFloat(dy) * step
        }
        if dx != 0 {
            session.scroll(dx > 0 ? .left : .right, steps: UInt32(abs(dx)))
            wheelLeft.x -= CGFloat(dx) * step
        }
    }

    /// Keeps the pointer at a constant on-screen size at any zoom, half its pixels as on a Retina Mac.
    private func placeCursor() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let p = session.pointer
        let s = 0.5 / max(scroll.zoomScale, 0.01)
        cursorLayer.setAffineTransform(CGAffineTransform(scaleX: s, y: s))
        cursorLayer.position = CGPoint(x: p.x - hotspot.x * s, y: p.y - hotspot.y * s)
        CATransaction.commit()
    }

    private func keepPointerVisible() {
        let p = session.pointer
        let margin: CGFloat = 40 / scroll.zoomScale
        scroll.scrollRectToVisible(CGRect(x: p.x - margin, y: p.y - margin, width: margin * 2, height: margin * 2)
            .applying(CGAffineTransform(scaleX: scroll.zoomScale, y: scroll.zoomScale)), animated: false)
    }

    // MARK: - Keyboard

    override var canBecomeFirstResponder: Bool { true }

    func setKeyboard(_ shown: Bool) {
        wantsKeyboard = shown
        if shown {
            reloadInputViews()
            if !isFirstResponder { _ = becomeFirstResponder() }
        } else if isFirstResponder {
            if GCKeyboard.coalesced != nil {
                reloadInputViews()
            } else {
                _ = resignFirstResponder()
            }
        }
    }

    /// Syncs the button and key bar when the on-screen keyboard appears on its own.
    @objc private func keyboardShown(_ note: Notification) {
        guard isFirstResponder,
              let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
              frame.height > 120 else { return }
        if !wantsKeyboard {
            wantsKeyboard = true
            reloadInputViews()
        }
        onKeyboardChange?(true)
    }

    @objc private func keyboardHidden() {
        guard wantsKeyboard else { return }
        wantsKeyboard = false
        onKeyboardChange?(false)
    }

    @objc private func keyboardConnected() {
        if window != nil { _ = becomeFirstResponder() }
    }

    override func resignFirstResponder() -> Bool {
        let done = super.resignFirstResponder()
        if done { onKeyboardChange?(false) }
        return done
    }

    private lazy var keyBar: ScreenKeyBar = ScreenKeyBar(session: session)
    override var inputAccessoryView: UIView? { wantsKeyboard && showsKeyBar ? keyBar : nil }

    var hasText: Bool { true }
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var keyboardType: UIKeyboardType = .asciiCapable
    var keyboardAppearance: UIKeyboardAppearance = .dark
    var isSecureTextEntry: Bool { secureKeys }
    var inlinePredictionType: UITextInlinePredictionType = .no

    func insertText(_ text: String) {
        session.type(text, holding: keyBar.takeModifiers())
    }

    func deleteBackward() {
        session.tap(.delete, holding: keyBar.takeModifiers())
    }

    /// Hardware keys currently down, so each comes back up with the codes it sent.
    private var down: [UIKeyboardHIDUsage: [VNCKeyCode]] = [:]

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var unhandled = Set<UIPress>()
        for press in presses {
            // ⌘V with a password manager's password on the clipboard types it: the shared
            // clipboard never carries passwords, so ⌘V sent as keys would paste something else.
            if let key = press.key, key.keyCode == .keyboardV,
               key.modifierFlags.intersection([.command, .shift, .alternate, .control]) == .command,
               let password = ClipboardSync.copiedPassword() {
                session.typePassword(password)
                continue
            }
            guard let key = press.key, let codes = Self.codes(for: key) else { unhandled.insert(press); continue }
            down[key.keyCode] = codes
            for c in codes { session.keyDown(c) }
        }
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        release(presses)
        super.pressesEnded(presses.filter { $0.key == nil }, with: event)
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        release(presses)
        super.pressesCancelled(presses.filter { $0.key == nil }, with: event)
    }

    private func release(_ presses: Set<UIPress>) {
        for press in presses {
            guard let key = press.key, let codes = down.removeValue(forKey: key.keyCode) else { continue }
            for c in codes.reversed() { session.keyUp(c) }
        }
    }

    private static let special: [UIKeyboardHIDUsage: VNCKeyCode] = [
        .keyboardReturnOrEnter: .return, .keypadEnter: .ansiKeypadEnter, .keyboardTab: .tab,
        .keyboardEscape: .escape, .keyboardDeleteOrBackspace: .delete, .keyboardDeleteForward: .forwardDelete,
        .keyboardLeftArrow: .leftArrow, .keyboardRightArrow: .rightArrow,
        .keyboardUpArrow: .upArrow, .keyboardDownArrow: .downArrow,
        .keyboardHome: .home, .keyboardEnd: .end, .keyboardPageUp: .pageUp, .keyboardPageDown: .pageDown,
        .keyboardLeftShift: .shift, .keyboardRightShift: .rightShift,
        .keyboardLeftControl: .control, .keyboardRightControl: .rightControl,
        .keyboardLeftAlt: .option, .keyboardRightAlt: .rightOption,
        .keyboardLeftGUI: .command, .keyboardRightGUI: .rightCommand,
        .keyboardSpacebar: .space,
        .keyboardF1: .f1, .keyboardF2: .f2, .keyboardF3: .f3, .keyboardF4: .f4, .keyboardF5: .f5,
        .keyboardF6: .f6, .keyboardF7: .f7, .keyboardF8: .f8, .keyboardF9: .f9, .keyboardF10: .f10,
        .keyboardF11: .f11, .keyboardF12: .f12,
    ]

    /// The typed character with only Shift held, otherwise the plain key a shortcut means.
    private static func codes(for key: UIKey) -> [VNCKeyCode]? {
        if let code = special[key.keyCode] { return [code] }
        let plain = key.modifierFlags.isDisjoint(with: [.command, .alternate, .control])
        let text = plain ? key.characters : key.charactersIgnoringModifiers
        guard !text.isEmpty else { return nil }
        let codes = VNCKeyCode.keyCodesFrom(characters: text)
        return codes.isEmpty ? nil : codes
    }
}

/// Draws the framebuffer with a GPU copy from the connection's IOSurface, with no CPU image per update.
/// Where that can't work, `draw` says so and the canvas falls back to an image.
private final class ScreenRenderer {
    private let device = MTLCreateSystemDefaultDevice()
    private lazy var queue = device?.makeCommandQueue()
    private let layer = CAMetalLayer()
    private var texture: MTLTexture?
    private weak var surface: IOSurface?
    private var size: CGSize = .zero
    /// One frame in flight; a busy GPU skips a frame rather than queue them.
    private let inFlight = DispatchSemaphore(value: 1)
    private var logged = false

    init() {
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = false
        layer.isOpaque = true
        layer.contentsGravity = .resize
        layer.magnificationFilter = .linear
        layer.minificationFilter = .linear
        layer.presentsWithTransaction = false
        layer.anchorPoint = .zero
    }

    /// Fills `host`, sized to the remote screen in its pixels.
    func attach(to host: CALayer, below: CALayer, size: CGSize) {
        if layer.superlayer !== host { host.insertSublayer(layer, below: below) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.frame = CGRect(origin: .zero, size: size)
        layer.contentsScale = 1
        layer.drawableSize = size
        CATransaction.commit()
        self.size = size
        texture = nil
    }

    enum DrawResult { case drawn, skipped, noMetal }

    /// Copies the framebuffer to the screen; `noMetal` when it can't at all,
    /// `skipped` when the last frame is in flight or there's no drawable.
    func draw(_ framebuffer: VNCFramebuffer) -> DrawResult {
        guard let device, let queue, size.width > 0,
              let surface = framebuffer.ioSurface, surface.bytesPerRow % 16 == 0 else {
            if !layer.isHidden { Logger.screen.info("drawing without Metal") }
            layer.isHidden = true
            return .noMetal
        }
        layer.isHidden = false
        if texture == nil || self.surface !== surface {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(size.width),
                                                             height: Int(size.height), mipmapped: false)
            d.usage = [.shaderRead]
            d.storageMode = .shared
            texture = device.makeTexture(descriptor: d, iosurface: surface as IOSurfaceRef, plane: 0)
            self.surface = surface
        }
        guard let texture else {
            layer.isHidden = true
            return .noMetal
        }
        guard inFlight.wait(timeout: .now()) == .success else { return .skipped }
        guard let drawable = layer.nextDrawable(),
              let commands = queue.makeCommandBuffer(),
              let blit = commands.makeBlitCommandEncoder() else {
            inFlight.signal()
            return .skipped
        }
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: Int(size.width), height: Int(size.height), depth: 1),
                  to: drawable.texture, destinationSlice: 0, destinationLevel: 0,
                  destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        blit.endEncoding()
        let done = inFlight
        commands.addCompletedHandler { _ in done.signal() }
        commands.present(drawable)
        commands.commit()
        if !logged {
            logged = true
            Logger.screen.info("drawing with Metal")
        }
        return .drawn
    }
}

/// A weak target, since CADisplayLink retains its target and would keep the view alive.
/// The link runs on the main run loop, so its ticks arrive on the main actor.
@MainActor
private final class WeakDisplayLinkTarget: NSObject {
    weak var view: ScreenCanvasView?
    init(_ view: ScreenCanvasView) { self.view = view }
    @objc func tick() { view?.tick() }
}

/// Keys the on-screen keyboard lacks; modifiers stay down for the next key, then release.
final class ScreenKeyBar: UIInputView {
    private let session: ScreenSession
    private var held: [VNCKeyCode] = []
    private var modifierButtons: [UInt32: (VNCKeyCode, UIButton)] = [:]

    init(session: ScreenSession) {
        self.session = session
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: 48), inputViewStyle: .keyboard)
        allowsSelfSizing = true
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 6
        stack.distribution = .fillEqually
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            heightAnchor.constraint(equalToConstant: 48),
        ])
        let keys: [(String, VNCKeyCode, Bool)] = [
            ("esc", .escape, false), ("tab", .tab, false),
            ("⌃", .control, true), ("⌥", .option, true), ("⌘", .command, true),
            ("←", .leftArrow, false), ("↑", .upArrow, false), ("↓", .downArrow, false), ("→", .rightArrow, false),
        ]
        for (title, code, modifier) in keys {
            var config = UIButton.Configuration.gray()
            config.title = title
            config.cornerStyle = .medium
            config.contentInsets = .zero
            let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
                self?.pressed(code, modifier: modifier)
            })
            button.accessibilityLabel = Self.label(title)
            if modifier { modifierButtons[code.rawValue] = (code, button) }
            stack.addArrangedSubview(button)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func pressed(_ code: VNCKeyCode, modifier: Bool) {
        UIDevice.current.playInputClick()
        if modifier {
            if let i = held.firstIndex(of: code) { held.remove(at: i) } else { held.append(code) }
            refresh()
        } else {
            session.tap(code, holding: takeModifiers())
        }
    }

    /// Returns the held modifiers and releases them.
    func takeModifiers() -> [VNCKeyCode] {
        defer { held = []; refresh() }
        return held
    }

    private func refresh() {
        for (code, button) in modifierButtons.values {
            var config = held.contains(code) ? UIButton.Configuration.filled() : UIButton.Configuration.gray()
            config.title = button.configuration?.title
            config.cornerStyle = .medium
            config.contentInsets = .zero
            button.configuration = config
        }
    }

    private static func label(_ title: String) -> String {
        switch title {
        case "⌃": "Control"
        case "⌥": "Option"
        case "⌘": "Command"
        case "←": "Left Arrow"
        case "↑": "Up Arrow"
        case "↓": "Down Arrow"
        case "→": "Right Arrow"
        case "esc": "Escape"
        default: title.capitalized
        }
    }
}

extension ScreenKeyBar: UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }
}
