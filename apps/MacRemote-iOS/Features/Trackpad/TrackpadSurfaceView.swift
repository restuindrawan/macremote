import UIKit

enum TrackpadEvent {
    case move(dx: Double, dy: Double)
    case scroll(dx: Double, dy: Double)
    case click(count: Int)
    case rightClick
    case dragBegan
    case dragEnded
}

/// Multi-touch surface that turns touches into pointer events.
///
/// Touches are handled directly rather than with gesture recognizers, so the pointer
/// follows the finger from first contact instead of after a pan's start distance, and
/// a slow start can't be mistaken for touch and hold.
///
/// - One finger moves the pointer. A quick tap clicks; taps in quick succession
///   double- and triple-click.
/// - Two fingers scroll. A quick two-finger tap right-clicks.
/// - Holding one finger still starts a drag. Lifting the finger keeps the drag for a
///   moment, so touching again continues it, like drag lock on a Mac trackpad.
///   A tap drops it.
final class TrackpadSurfaceView: UIView {
    var onEvent: ((TrackpadEvent) -> Void)?
    var speed: Double = 1.4
    var naturalScrolling = true

    private enum Tuning {
        /// How long a finger stays still to start a drag.
        static let holdDuration: Duration = .milliseconds(450)
        /// Movement that still counts as holding still.
        static let holdSlop: CGFloat = 6
        /// The longest and farthest a touch can go and still be a tap.
        static let tapDuration: TimeInterval = 0.3
        static let tapSlop: CGFloat = 10
        static let multiClickInterval: TimeInterval = 0.35
        /// Movement ignored at the start of a touch, so taps don't nudge the pointer.
        static let moveThreshold: CGFloat = 3
        /// How long a drag waits for the finger to come back after it lifts.
        static let dragLockDuration: Duration = .milliseconds(800)
        /// Extra horizontal speed on a tall surface. The Mac's screen is wide and the
        /// trackpad in portrait is narrow, so equal gain makes crossing the screen slow.
        static let portraitHorizontalGain = 1.4
    }

    private var activeTouches: Set<UITouch> = []
    private var lastCentroid: CGPoint = .zero

    // The current gesture: from the first finger down to the last finger up.
    private var gestureStart: TimeInterval = 0
    private var travel: CGFloat = 0
    private var maxTouches = 0
    private var pendingMove: CGPoint = .zero
    private var isMoving = false

    private var isDragging = false
    private var movedWhileDragging = false
    /// The gesture started while a lifted drag was waiting, so a tap drops the drag.
    private var resumedDrag = false
    private var holdTask: Task<Void, Never>?
    private var releaseTask: Task<Void, Never>?

    private var lastTapTime: TimeInterval = 0
    private var tapCount = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            reset()
        }
    }

    // MARK: - Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if activeTouches.isEmpty {
            beginGesture()
        }
        activeTouches.formUnion(touches)
        maxTouches = max(maxTouches, activeTouches.count)
        lastCentroid = centroid()

        if activeTouches.count == 1, !isDragging {
            scheduleHold()
        } else {
            holdTask?.cancel()
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        let current = centroid()
        let delta = CGPoint(x: current.x - lastCentroid.x, y: current.y - lastCentroid.y)
        lastCentroid = current
        travel += hypot(delta.x, delta.y)
        if travel > Tuning.holdSlop {
            holdTask?.cancel()
        }

        switch activeTouches.count {
        case 1: move(by: delta)
        case 2: scroll(by: delta)
        default: break
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        endTouches(touches, cancelled: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        endTouches(touches, cancelled: true)
    }

    private func beginGesture() {
        gestureStart = ProcessInfo.processInfo.systemUptime
        travel = 0
        maxTouches = 0
        pendingMove = .zero
        isMoving = false
        resumedDrag = isDragging
        releaseTask?.cancel()
    }

    private func endTouches(_ touches: Set<UITouch>, cancelled: Bool) {
        activeTouches.subtract(touches)
        guard activeTouches.isEmpty else {
            // A finger lifted mid-gesture; continue from the remaining ones without a jump.
            lastCentroid = centroid()
            return
        }
        holdTask?.cancel()

        if cancelled {
            endDrag()
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        let isTap = now - gestureStart < Tuning.tapDuration && travel < Tuning.tapSlop

        if isDragging {
            if (resumedDrag && isTap) || !movedWhileDragging {
                // A tap drops a waiting drag; a hold released without moving is a long click.
                endDrag()
            } else {
                scheduleRelease()
            }
            return
        }

        guard isTap else { return }
        if maxTouches >= 2 {
            onEvent?(.rightClick)
        } else {
            tapCount = now - lastTapTime < Tuning.multiClickInterval ? min(tapCount + 1, 3) : 1
            lastTapTime = now
            onEvent?(.click(count: tapCount))
        }
    }

    // MARK: - Movement

    private func move(by delta: CGPoint) {
        var delta = delta
        if !isMoving {
            pendingMove.x += delta.x
            pendingMove.y += delta.y
            guard hypot(pendingMove.x, pendingMove.y) >= Tuning.moveThreshold else { return }
            isMoving = true
            delta = pendingMove
        }
        if isDragging {
            movedWhileDragging = true
        }
        let horizontalGain = bounds.height > bounds.width ? Tuning.portraitHorizontalGain : 1
        let dx = accelerated(delta.x) * horizontalGain
        let dy = accelerated(delta.y)
        guard dx != 0 || dy != 0 else { return }
        onEvent?(.move(dx: dx, dy: dy))
    }

    private func scroll(by delta: CGPoint) {
        let direction: Double = naturalScrolling ? 1 : -1
        onEvent?(.scroll(dx: delta.x * 1.6 * direction, dy: delta.y * 1.6 * direction))
    }

    /// Slow movements stay precise; fast swipes cover more distance.
    private func accelerated(_ value: CGFloat) -> Double {
        let magnitude = abs(Double(value))
        let gain = speed * (1 + min(magnitude, 40) * 0.06)
        return Double(value) * gain
    }

    private func centroid() -> CGPoint {
        guard !activeTouches.isEmpty else { return .zero }
        var sum = CGPoint.zero
        for touch in activeTouches {
            let point = touch.location(in: self)
            sum.x += point.x
            sum.y += point.y
        }
        let count = CGFloat(activeTouches.count)
        return CGPoint(x: sum.x / count, y: sum.y / count)
    }

    // MARK: - Dragging

    private func scheduleHold() {
        holdTask?.cancel()
        holdTask = Task { [weak self] in
            try? await Task.sleep(for: Tuning.holdDuration)
            guard !Task.isCancelled, let self else { return }
            guard self.activeTouches.count == 1, self.travel <= Tuning.holdSlop, !self.isDragging else { return }
            self.isDragging = true
            self.movedWhileDragging = false
            self.resumedDrag = false
            self.onEvent?(.dragBegan)
        }
    }

    private func scheduleRelease() {
        releaseTask?.cancel()
        releaseTask = Task { [weak self] in
            try? await Task.sleep(for: Tuning.dragLockDuration)
            guard !Task.isCancelled else { return }
            self?.endDrag()
        }
    }

    private func endDrag() {
        releaseTask?.cancel()
        guard isDragging else { return }
        isDragging = false
        movedWhileDragging = false
        onEvent?(.dragEnded)
    }

    private func reset() {
        holdTask?.cancel()
        activeTouches.removeAll()
        endDrag()
    }
}
