import SwiftUI

/// Neutral backdrop that gives Liquid Glass controls something to refract: near-black
/// with a faint lift in the middle in Dark Mode, so it stays calm in a dark room.
struct RemoteBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        MeshGradient(
            width: 3,
            height: 3,
            points: [
                [0, 0], [0.5, 0], [1, 0],
                [0, 0.5], [0.55, 0.45], [1, 0.5],
                [0, 1], [0.5, 1], [1, 1],
            ],
            colors: (colorScheme == .dark ? darkLevels : lightLevels).map { Color(white: $0) }
        )
        .ignoresSafeArea()
    }

    private var darkLevels: [Double] {
        [
            0.055, 0.065, 0.045,
            0.060, 0.095, 0.055,
            0.030, 0.040, 0.025,
        ]
    }

    private var lightLevels: [Double] {
        [
            0.965, 0.975, 0.960,
            0.970, 0.990, 0.965,
            0.950, 0.955, 0.945,
        ]
    }
}
