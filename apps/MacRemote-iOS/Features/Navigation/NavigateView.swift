import MacRemoteProtocol
import SwiftUI

struct NavigateView: View {
    @Environment(RemoteSession.self) private var session

    var body: some View {
        // Same structure as the Trackpad tab: main control fills the space,
        // the button row sits at the bottom with the same spacing and margins.
        VStack(spacing: Metrics.controlSpacing + 4) {
            DPad { action in
                session.perform(.navigation(action), feedback: action == .select ? .press : .tap)
            }
            .frame(maxWidth: 340)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            GlassEffectContainer(spacing: 4) {
                HStack(spacing: Metrics.controlSpacing) {
                    ControlButton(title: "Back", systemImage: "chevron.backward") {
                        session.perform(.navigation(.back))
                    }
                    ControlButton(title: "Home", systemImage: "house") {
                        session.perform(.navigation(.home))
                    }
                    ControlButton(title: "Esc", systemImage: "escape") {
                        session.perform(.navigation(.escape))
                    }
                }
            }
        }
        .padding(.horizontal, Metrics.margin)
        .padding(.top, 8)
        .padding(.bottom, Metrics.margin)
    }
}

/// Circular direction pad with a center Select button. Arrows repeat while held.
struct DPad: View {
    var onAction: (NavigationAction) -> Void

    private static let innerRatio: CGFloat = 0.44

    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height)
            let centerSize = size * 0.38

            ZStack {
                RemoteSurface(shape: Circle())

                ForEach(DPadDirection.allCases) { direction in
                    let shape = RingSegment(center: direction.angle, span: .degrees(88), innerRatio: Self.innerRatio)
                    let radius = size / 2 * (1 + Self.innerRatio) / 2

                    Button {
                        onAction(direction.action)
                    } label: {
                        Image(systemName: direction.systemImage)
                            .font(.system(size: size * 0.08, weight: .semibold))
                            .offset(
                                x: cos(direction.angle.radians) * radius,
                                y: sin(direction.angle.radians) * radius
                            )
                            .frame(width: size, height: size)
                    }
                    .buttonStyle(DPadSegmentStyle(shape: shape))
                    .buttonRepeatBehavior(.enabled)
                    .accessibilityLabel(direction.label)
                }

                Button {
                    onAction(.select)
                } label: {
                    Text("OK")
                        .font(.system(size: centerSize * 0.24, weight: .bold, design: .rounded))
                        .frame(width: centerSize, height: centerSize)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.circle)
                .accessibilityLabel("Select")
            }
            .frame(width: size, height: size)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

private enum DPadDirection: CaseIterable, Identifiable {
    case up, right, down, left

    var id: Self { self }

    var action: NavigationAction {
        switch self {
        case .up: .up
        case .right: .right
        case .down: .down
        case .left: .left
        }
    }

    /// Center angle in SwiftUI's coordinate space, where 0° points right and angles grow clockwise.
    var angle: Angle {
        switch self {
        case .up: .degrees(-90)
        case .right: .degrees(0)
        case .down: .degrees(90)
        case .left: .degrees(180)
        }
    }

    var systemImage: String {
        switch self {
        case .up: "chevron.up"
        case .right: "chevron.right"
        case .down: "chevron.down"
        case .left: "chevron.left"
        }
    }

    var label: String {
        switch self {
        case .up: "Up"
        case .right: "Right"
        case .down: "Down"
        case .left: "Left"
        }
    }
}

/// Highlights one ring segment while pressed and limits hits to that segment.
private struct DPadSegmentStyle: ButtonStyle {
    var shape: RingSegment

    func makeBody(configuration: Configuration) -> some View {
        DPadSegmentBody(configuration: configuration, shape: shape)
    }
}

private struct DPadSegmentBody: View {
    let configuration: ButtonStyleConfiguration
    let shape: RingSegment
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .foregroundStyle(isEnabled ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
            .background {
                shape.fill(.fill.secondary.opacity(configuration.isPressed ? 1 : 0))
            }
            .contentShape(shape)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A slice of a ring, used as the hit area for one D-pad direction.
nonisolated private struct RingSegment: Shape {
    var center: Angle
    var span: Angle
    var innerRatio: CGFloat

    func path(in rect: CGRect) -> Path {
        let mid = CGPoint(x: rect.midX, y: rect.midY)
        let outer = min(rect.width, rect.height) / 2
        let inner = outer * innerRatio
        let start = center - span / 2
        let end = center + span / 2

        var path = Path()
        path.addArc(center: mid, radius: outer, startAngle: start, endAngle: end, clockwise: false)
        path.addArc(center: mid, radius: inner, startAngle: end, endAngle: start, clockwise: true)
        path.closeSubpath()
        return path
    }
}
