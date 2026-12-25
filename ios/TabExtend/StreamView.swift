import AVFoundation
import SwiftUI
import TabExtendKit
import UIKit

/// The full-screen picture of the computer, and everything done on it: touch,
/// pencil, trackpad, mouse and keyboard.
final class StreamUIView: UIView, UIGestureRecognizerDelegate, UIPencilInteractionDelegate,
    UIPointerInteractionDelegate
{
    override static var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    var renderer: AVSampleBufferVideoRenderer { (layer as! AVSampleBufferDisplayLayer).sampleBufferRenderer }

    /// Where input goes; nil while not streaming.
    var send: (([Message]) -> Void)?
    var sizeChanged: (() -> Void)?
    /// The stream's size, to map touches past the bars around the picture.
    var videoSize: CGSize = .zero

    private var translator = InputTranslator()
    private var laidOut = CGSize.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isMultipleTouchEnabled = true
        (layer as! AVSampleBufferDisplayLayer).videoGravity = .resizeAspect

        for (type, action) in [
            (UITouch.TouchType.pencil, #selector(pencilHover)), (.indirectPointer, #selector(pointerHover)),
        ] {
            let hover = UIHoverGestureRecognizer(target: self, action: action)
            hover.allowedTouchTypes = [NSNumber(value: type.rawValue)]
            addGestureRecognizer(hover)
        }
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(scrolled))
        scroll.allowedScrollTypesMask = .all
        scroll.allowedTouchTypes = []  // scroll wheels and trackpads, not fingers
        addGestureRecognizer(scroll)
        let pencil = UIPencilInteraction()
        pencil.delegate = self
        addInteraction(pencil)
        // The computer draws its own pointer.
        addInteraction(UIPointerInteraction(delegate: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != laidOut {
            laidOut = bounds.size
            sizeChanged?()
        }
    }

    private func forward(_ messages: [Message]) {
        if !messages.isEmpty { send?(messages) }
    }

    /// Lift everything, e.g. when the app leaves the foreground.
    func releaseInput() {
        forward(translator.releaseAll())
    }

    // MARK: Touch, pencil, mouse buttons

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { handle(touches, event, .down) }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { handle(touches, event, .move) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { handle(touches, event, .up) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { handle(touches, event, .cancel) }

    private func handle(_ touches: Set<UITouch>, _ event: UIEvent?, _ phase: PointerPhase) {
        guard send != nil else { return }
        // The pencil first, so that a palm landing with it is rejected.
        for touch in touches.sorted(by: { $0.type == .pencil && $1.type != .pencil }) {
            let kind: PointerKind =
                switch touch.type {
                case .pencil: .pen
                case .indirectPointer: .mouse
                default: .finger
                }
            var buttons: Set<MouseButton> = []
            if kind == .mouse, phase != .up, let mask = event?.buttonMask {
                if mask.contains(.primary) { buttons.insert(.left) }
                if mask.contains(.secondary) { buttons.insert(.right) }
                if mask.contains(.button(3)) { buttons.insert(.middle) }
                if mask.contains(.button(4)) { buttons.insert(.back) }
                if mask.contains(.button(5)) { buttons.insert(.forward) }
            }
            report(kind, phase, ObjectIdentifier(touch).hashValue, touch.location(in: self), buttons, touch.timestamp)
        }
    }

    private func report(
        _ kind: PointerKind, _ phase: PointerPhase, _ id: Int, _ point: CGPoint, _ buttons: Set<MouseButton> = [],
        _ time: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) {
        let picture = contentRect(video: videoSize, view: bounds.size)
        guard picture.width > 0, picture.height > 0 else { return }
        forward(
            translator.handle(
                PointerSample(
                    kind: kind, phase: phase, id: id, x: Float((point.x - picture.minX) / picture.width),
                    y: Float((point.y - picture.minY) / picture.height), buttons: buttons, time: time)))
    }

    // MARK: Hover, scroll, pencil gestures, pointer

    @objc private func pencilHover(_ hover: UIHoverGestureRecognizer) { hovered(hover, .pen) }
    @objc private func pointerHover(_ hover: UIHoverGestureRecognizer) { hovered(hover, .mouse) }

    private func hovered(_ hover: UIHoverGestureRecognizer, _ kind: PointerKind) {
        guard send != nil else { return }
        switch hover.state {
        case .began, .changed: report(kind, .hover, 0, hover.location(in: self))
        default: report(kind, .hoverExit, 0, hover.location(in: self))
        }
    }

    @objc private func scrolled(_ pan: UIPanGestureRecognizer) {
        guard send != nil, pan.state == .began || pan.state == .changed else { return }
        report(.mouse, .hover, 0, pan.location(in: self))
        let delta = pan.translation(in: self)
        pan.setTranslation(.zero, in: self)
        forward(translator.scroll(dx: delta.x, dy: delta.y))
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        secondaryClick()
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        if squeeze.phase == .ended { secondaryClick() }
    }

    private func secondaryClick() {
        if send != nil { forward(translator.penSecondaryClick(time: ProcessInfo.processInfo.systemUptime)) }
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        send != nil ? .hidden() : nil
    }

    // MARK: Hardware keyboard

    override var canBecomeFirstResponder: Bool { true }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = keys(presses, pressed: true)
        if !rest.isEmpty { super.pressesBegan(rest, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = keys(presses, pressed: false)
        if !rest.isEmpty { super.pressesEnded(rest, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = keys(presses, pressed: false)
        if !rest.isEmpty { super.pressesCancelled(rest, with: event) }
    }

    /// Send the keys the computer can have; returns the others.
    private func keys(_ presses: Set<UIPress>, pressed: Bool) -> Set<UIPress> {
        presses.filter { press in
            guard send != nil, let usage = press.key?.keyCode.rawValue, let code = KeyMap.evdev(fromHID: usage)
            else { return true }
            forward(translator.key(code: code, pressed: pressed))
            return false
        }
    }
}

struct StreamView: UIViewRepresentable {
    let view: StreamUIView

    func makeUIView(context: Context) -> StreamUIView { view }
    func updateUIView(_ view: StreamUIView, context: Context) {}
}
