import AVFoundation
import RemoteKit
import SwiftUI
import UIKit

struct RemoteScreen: UIViewRepresentable {
    let model: SessionModel
    let displaySize: CGSize
    let toolbarHeight: CGFloat
    /// Height covered by the keyboard and toolbar, or zero while the keyboard is hidden.
    let bottomInset: CGFloat

    func makeUIView(context: Context) -> RemoteScreenView {
        RemoteScreenView(model: model)
    }

    func updateUIView(_ view: RemoteScreenView, context: Context) {
        view.update(displaySize: displaySize, toolbarHeight: toolbarHeight, bottomInset: bottomInset)
    }
}

/// Shows the Mac screen and turns touches into pointer input.
///
/// As a trackpad, fingers move the pointer and the view follows it.
/// With direct touch, fingers act where they touch and the view moves only when the user moves it.
final class RemoteScreenView: UIView {
    private let model: SessionModel
    private let videoLayer = AVSampleBufferDisplayLayer()
    private var builder = VideoSampleBuilder()
    private var viewport = Viewport(contentSize: CGSize(width: 1920, height: 1080), fitArea: .zero, visibleArea: .zero)
    private var toolbarHeight: CGFloat = 0
    private var bottomInset: CGFloat = 0
    private var pointer = CGPoint(x: 0.5, y: 0.5)
    private var pinchStartZoom: CGFloat = 1
    private var dragLocation = CGPoint.zero
    private var lastTap: (date: Date, location: CGPoint)?
    private var glide: (velocity: CGPoint, link: CADisplayLink)?
    private let dragFeedback = UIImpactFeedbackGenerator(style: .medium)

    init(model: SessionModel) {
        self.model = model
        super.init(frame: .zero)
        backgroundColor = .black
        clipsToBounds = true
        isMultipleTouchEnabled = true
        isAccessibilityElement = true
        accessibilityLabel = "맥 화면"
        accessibilityTraits = .allowsDirectInteraction
        videoLayer.videoGravity = .resize
        layer.addSublayer(videoLayer)
        addGestures()
        model.onFrame = { [weak self] in self?.show($0) ?? false }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateAreas()
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        model.windowScene = newWindow?.windowScene
        if newWindow == nil { stopGlide() }
    }

    func update(displaySize: CGSize, toolbarHeight: CGFloat, bottomInset: CGFloat) {
        viewport.contentSize = displaySize
        self.toolbarHeight = toolbarHeight
        self.bottomInset = bottomInset
        updateAreas()
    }

    private func updateAreas() {
        let safe = bounds.inset(by: UIEdgeInsets(
            top: safeAreaInsets.top, left: safeAreaInsets.left, bottom: 0, right: safeAreaInsets.right
        ))
        let toolbarInset = toolbarHeight + safeAreaInsets.bottom
        let fitArea = safe.inset(by: UIEdgeInsets(top: 0, left: 0, bottom: toolbarInset, right: 0))
        let visibleArea = safe.inset(by: UIEdgeInsets(top: 0, left: 0, bottom: max(toolbarInset, bottomInset), right: 0))
        if fitArea != viewport.fitArea || visibleArea != viewport.visibleArea {
            let oldArea = viewport.visibleArea
            let center = viewport.contentPoint(at: CGPoint(x: oldArea.midX, y: oldArea.midY))
            viewport.fitArea = fitArea
            viewport.visibleArea = visibleArea
            if isDirect && viewport.zoom > 1 && bottomInset == 0 {
                // Preserve the part of the Mac the user panned to before rotating.
                let moved = viewport.position(of: center)
                viewport.pan(by: CGPoint(x: visibleArea.midX - moved.x, y: visibleArea.midY - moved.y))
            } else {
                // Keep the place where the user is about to type above the keyboard.
                viewport.follow(pointer: pointer)
            }
        }
        layoutVideo()
    }

    private func layoutVideo() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoLayer.frame = viewport.contentFrame
        CATransaction.commit()
    }

    /// Returns whether the frame could be shown.
    private func show(_ frame: VideoFrame) -> Bool {
        let renderer = videoLayer.sampleBufferRenderer
        // A new connection starts over. Until its first keyframe, the last picture stays behind the status message.
        if !model.hasPicture { builder = VideoSampleBuilder() }
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding {
            renderer.flush()
            if !frame.isKeyframe {
                model.send(.requestKeyframe)
                return false
            }
        }
        guard let sample = builder.sampleBuffer(for: frame) else { return false }
        renderer.enqueue(sample)

        if frame.pointer != pointer, frame.pointer.x.isFinite, frame.pointer.y.isFinite {
            pointer = frame.pointer
            if !isDirect {
                viewport.follow(pointer: pointer)
                layoutVideo()
            }
        }
        return true
    }

    // MARK: Gestures

    private var isDirect: Bool { model.pointerMode == .direct }

    private func addGestures() {
        let move = UIPanGestureRecognizer(target: self, action: #selector(movePointer))
        move.maximumNumberOfTouches = 1
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(scroll))
        scroll.minimumNumberOfTouches = 2
        scroll.maximumNumberOfTouches = 2
        let zoom = UIPinchGestureRecognizer(target: self, action: #selector(zoom))
        let click = UITapGestureRecognizer(target: self, action: #selector(click))
        let secondaryClick = UITapGestureRecognizer(target: self, action: #selector(secondaryClick))
        secondaryClick.numberOfTouchesRequired = 2
        let drag = UILongPressGestureRecognizer(target: self, action: #selector(drag))
        drag.minimumPressDuration = 0.35
        [move, scroll, zoom, click, secondaryClick, drag].forEach(addGestureRecognizer)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        stopGlide()
    }

    @objc private func click(_ gesture: UITapGestureRecognizer) { tap(.left, gesture) }

    @objc private func secondaryClick(_ gesture: UITapGestureRecognizer) { tap(.right, gesture) }

    private func tap(_ button: PointerButton, _ gesture: UITapGestureRecognizer) {
        if isDirect {
            var location = gesture.location(in: self)
            // Two quick taps never hit the same point. macOS needs that to see a double click.
            if let lastTap, Date().timeIntervalSince(lastTap.date) < 0.4,
               hypot(lastTap.location.x - location.x, lastTap.location.y - location.y) < 30 {
                location = lastTap.location
            }
            lastTap = (Date(), location)
            guard placePointer(at: location) else { return }
        }
        model.click(button)
    }

    /// Returns `false` for touches beside the Mac screen.
    @discardableResult
    private func placePointer(at location: CGPoint) -> Bool {
        guard viewport.contentFrame.insetBy(dx: -12, dy: -12).contains(location) else { return false }
        let point = viewport.contentPoint(at: location)
        model.send(.placePointer(x: min(max(point.x, 0), 1), y: min(max(point.y, 0), 1)))
        return true
    }

    @objc private func movePointer(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: self)
        if isDirect {
            if gesture.state == .began {
                let location = gesture.location(in: self)
                placePointer(at: CGPoint(x: location.x - translation.x, y: location.y - translation.y))
            }
            return scrollContent(gesture)
        }
        gesture.setTranslation(.zero, in: self)
        let velocity = gesture.velocity(in: self)
        sendMove(translation, speed: hypot(velocity.x, velocity.y))
    }

    /// The pointer follows the finger one to one on the iPhone screen. Fast swipes go up to twice as far.
    private func sendMove(_ translation: CGPoint, speed: CGFloat) {
        guard translation != .zero else { return }
        let gain = (1 + min(speed / 1500, 1)) / viewport.scale
        model.send(.movePointer(dx: translation.x * gain, dy: translation.y * gain))
    }

    @objc private func drag(_ gesture: UILongPressGestureRecognizer) {
        let location = gesture.location(in: self)
        switch gesture.state {
        case .began:
            dragFeedback.impactOccurred()
            dragLocation = location
            if isDirect { placePointer(at: location) }
            model.setButton(.left, isDown: true)
        case .changed:
            if isDirect {
                placePointer(at: location)
            } else {
                sendMove(CGPoint(x: location.x - dragLocation.x, y: location.y - dragLocation.y), speed: 0)
            }
            dragLocation = location
        case .ended, .cancelled, .failed:
            model.setButton(.left, isDown: false)
        default:
            break
        }
    }

    @objc private func zoom(_ gesture: UIPinchGestureRecognizer) {
        if gesture.state == .began { pinchStartZoom = viewport.zoom }
        let zoom = pinchStartZoom * gesture.scale
        if isDirect {
            // Lifting one finger first moves the center of the gesture.
            guard gesture.numberOfTouches >= 2 else { return }
            viewport.setZoom(zoom, anchor: gesture.location(in: self))
        } else {
            viewport.setZoom(zoom, pointer: pointer)
        }
        layoutVideo()
    }

    @objc private func scroll(_ gesture: UIPanGestureRecognizer) {
        guard isDirect else { return scrollContent(gesture) }
        viewport.pan(by: gesture.translation(in: self))
        gesture.setTranslation(.zero, in: self)
        layoutVideo()
    }

    private func scrollContent(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: self)
        gesture.setTranslation(.zero, in: self)
        sendScroll(translation)
        if gesture.state == .ended { startGlide(gesture.velocity(in: self)) }
    }

    private func sendScroll(_ distance: CGPoint) {
        guard distance != .zero else { return }
        model.send(.scroll(dx: distance.x / viewport.scale, dy: distance.y / viewport.scale))
    }

    // MARK: Scroll momentum

    private func startGlide(_ velocity: CGPoint) {
        guard hypot(velocity.x, velocity.y) > 200 else { return }
        stopGlide()
        let link = CADisplayLink(target: self, selector: #selector(glideStep))
        link.add(to: .main, forMode: .common)
        glide = (velocity, link)
    }

    @objc private func glideStep(_ link: CADisplayLink) {
        guard let velocity = glide?.velocity else { return }
        let duration = link.targetTimestamp - link.timestamp
        sendScroll(CGPoint(x: velocity.x * duration, y: velocity.y * duration))
        let decay = pow(0.998, duration * 1000)
        let next = CGPoint(x: velocity.x * decay, y: velocity.y * decay)
        glide?.velocity = next
        if hypot(next.x, next.y) < 20 { stopGlide() }
    }

    private func stopGlide() {
        glide?.link.invalidate()
        glide = nil
    }
}
