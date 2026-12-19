import UIKit

enum TrackpadEvent {
    case move(dx: Double, dy: Double)
    case scroll(dx: Double, dy: Double)
    case click(count: Int)
    case rightClick
    case dragBegan
    case dragEnded
}

/// Multi-touch surface that turns gestures into pointer events.
///
/// One finger moves, two fingers scroll, a tap clicks (taps in quick succession
/// double- and triple-click), a two-finger tap right-clicks, and touch-and-hold
/// starts a drag.
final class TrackpadSurfaceView: UIView, UIGestureRecognizerDelegate {
    var onEvent: ((TrackpadEvent) -> Void)?
    var speed: Double = 1.4
    var naturalScrolling = true

    private let movePan = UIPanGestureRecognizer()
    private let scrollPan = UIPanGestureRecognizer()
    private let tap = UITapGestureRecognizer()
    private let twoFingerTap = UITapGestureRecognizer()
    private let hold = UILongPressGestureRecognizer()

    private var lastTapTime: TimeInterval = 0
    private var tapCount = 0
    private var isDragging = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear

        movePan.minimumNumberOfTouches = 1
        movePan.maximumNumberOfTouches = 1
        movePan.addTarget(self, action: #selector(handleMove(_:)))
        movePan.delegate = self

        scrollPan.minimumNumberOfTouches = 2
        scrollPan.maximumNumberOfTouches = 2
        scrollPan.addTarget(self, action: #selector(handleScroll(_:)))

        tap.numberOfTouchesRequired = 1
        tap.addTarget(self, action: #selector(handleTap(_:)))

        twoFingerTap.numberOfTouchesRequired = 2
        twoFingerTap.addTarget(self, action: #selector(handleTwoFingerTap(_:)))

        hold.minimumPressDuration = 0.35
        hold.allowableMovement = 12
        hold.addTarget(self, action: #selector(handleHold(_:)))
        hold.delegate = self

        [movePan, scrollPan, tap, twoFingerTap, hold].forEach(addGestureRecognizer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        // Holding then moving drags, so the hold and the one-finger pan run together.
        (gestureRecognizer === hold && other === movePan) || (gestureRecognizer === movePan && other === hold)
    }

    @objc private func handleMove(_ recognizer: UIPanGestureRecognizer) {
        guard recognizer.state == .changed else { return }
        let translation = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        let dx = accelerated(translation.x)
        let dy = accelerated(translation.y)
        guard dx != 0 || dy != 0 else { return }
        onEvent?(.move(dx: dx, dy: dy))
    }

    @objc private func handleScroll(_ recognizer: UIPanGestureRecognizer) {
        guard recognizer.state == .changed else { return }
        let translation = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        let direction: Double = naturalScrolling ? 1 : -1
        onEvent?(.scroll(dx: translation.x * 1.6 * direction, dy: translation.y * 1.6 * direction))
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        let now = ProcessInfo.processInfo.systemUptime
        tapCount = now - lastTapTime < 0.35 ? min(tapCount + 1, 3) : 1
        lastTapTime = now
        onEvent?(.click(count: tapCount))
    }

    @objc private func handleTwoFingerTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        onEvent?(.rightClick)
    }

    @objc private func handleHold(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            isDragging = true
            onEvent?(.dragBegan)
        case .ended, .cancelled, .failed:
            if isDragging {
                isDragging = false
                onEvent?(.dragEnded)
            }
        default:
            break
        }
    }

    /// Slow movements stay precise; fast swipes cover more distance.
    private func accelerated(_ value: CGFloat) -> Double {
        let magnitude = abs(Double(value))
        let gain = speed * (1 + min(magnitude, 40) * 0.06)
        return Double(value) * gain
    }
}
