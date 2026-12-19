import MacRemoteProtocol
import SwiftUI

struct TrackpadView: View {
    @Environment(RemoteSession.self) private var session
    @Environment(AppSettings.self) private var settings
    @State private var hasInteracted = false
    @State private var isDragging = false
    @State private var isTyping = false

    private let surfaceShape = RoundedRectangle(cornerRadius: Metrics.surfaceRadius, style: .continuous)

    var body: some View {
        VStack(spacing: Metrics.controlSpacing + 4) {
            ZStack {
                TrackpadSurface(speed: settings.pointerSpeed, naturalScrolling: settings.naturalScrolling) { event in
                    handle(event)
                }

                if !hasInteracted {
                    TrackpadHints()
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }

                if isDragging {
                    Label("Dragging", systemImage: "hand.draw")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassEffect(.regular, in: .capsule)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .padding(.top, 16)
                        .allowsHitTesting(false)
                        .transition(.blurReplace)
                }
            }
            .background { RemoteSurface(shape: surfaceShape) }
            .clipShape(surfaceShape)
            .accessibilityElement()
            .accessibilityLabel("Trackpad")
            .accessibilityHint("Move one finger to move the pointer. Tap to click.")

            GlassEffectContainer(spacing: 4) {
                HStack(spacing: Metrics.controlSpacing) {
                    ControlButton(title: "Click", systemImage: "cursorarrow.click") {
                        session.perform(.pointerClick(button: .left, count: 1))
                    }
                    ControlButton(
                        title: isTyping ? "Hide Keyboard" : "Type on Mac",
                        systemImage: isTyping ? "keyboard.chevron.compact.down" : "keyboard",
                        isProminent: isTyping
                    ) {
                        withAnimation(.smooth) { isTyping.toggle() }
                        Haptics.tap()
                    }
                    ControlButton(title: "Right Click", systemImage: "contextualmenu.and.cursorarrow") {
                        session.perform(.pointerClick(button: .right, count: 1))
                    }
                }
            }
        }
        .padding(.horizontal, Metrics.margin)
        .padding(.top, 8)
        .padding(.bottom, Metrics.margin)
        .animation(.smooth, value: hasInteracted)
        .animation(.smooth, value: isDragging)
        .liveTyping(isActive: $isTyping)
    }

    private func handle(_ event: TrackpadEvent) {
        if !hasInteracted { hasInteracted = true }
        switch event {
        case .move(let dx, let dy):
            session.send(.pointerMove(dx: dx, dy: dy))
        case .scroll(let dx, let dy):
            session.send(.scroll(dx: dx, dy: dy))
        case .click(let count):
            session.perform(.pointerClick(button: .left, count: count))
        case .rightClick:
            session.perform(.pointerClick(button: .right, count: 1), feedback: .press)
        case .dragBegan:
            isDragging = true
            session.perform(.pointerButton(button: .left, isPressed: true), feedback: .press)
        case .dragEnded:
            isDragging = false
            session.perform(.pointerButton(button: .left, isPressed: false), feedback: .tick)
        }
    }
}

private struct TrackpadHints: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            hint("hand.point.up.left", "Move one finger to move the pointer")
            hint("hand.tap", "Tap to click, tap with two fingers to right-click")
            hint("hand.draw", "Drag two fingers to scroll")
            hint("hand.point.up.braille", "Touch and hold, then move to drag")
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .padding(24)
    }

    private func hint(_ systemImage: String, _ text: String) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: systemImage)
                .frame(width: 24)
        }
    }
}

private struct TrackpadSurface: UIViewRepresentable {
    var speed: Double
    var naturalScrolling: Bool
    var onEvent: (TrackpadEvent) -> Void

    func makeUIView(context: Context) -> TrackpadSurfaceView {
        TrackpadSurfaceView()
    }

    func updateUIView(_ view: TrackpadSurfaceView, context: Context) {
        view.speed = speed
        view.naturalScrolling = naturalScrolling
        view.onEvent = onEvent
    }
}
