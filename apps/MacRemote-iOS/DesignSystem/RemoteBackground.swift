import SwiftUI

/// Deep, softly lit backdrop that gives Liquid Glass controls something to refract.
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
            colors: colorScheme == .dark ? darkColors : lightColors
        )
        .ignoresSafeArea()
    }

    private var darkColors: [Color] {
        [
            Color(red: 0.05, green: 0.06, blue: 0.12), Color(red: 0.08, green: 0.07, blue: 0.20), Color(red: 0.04, green: 0.05, blue: 0.10),
            Color(red: 0.06, green: 0.10, blue: 0.22), Color(red: 0.16, green: 0.12, blue: 0.38), Color(red: 0.05, green: 0.08, blue: 0.18),
            Color(red: 0.03, green: 0.03, blue: 0.06), Color(red: 0.06, green: 0.05, blue: 0.12), Color(red: 0.02, green: 0.03, blue: 0.06),
        ]
    }

    private var lightColors: [Color] {
        [
            Color(red: 0.93, green: 0.94, blue: 0.99), Color(red: 0.88, green: 0.88, blue: 0.99), Color(red: 0.95, green: 0.95, blue: 0.98),
            Color(red: 0.86, green: 0.91, blue: 1.00), Color(red: 0.80, green: 0.78, blue: 0.98), Color(red: 0.90, green: 0.93, blue: 0.99),
            Color(red: 0.96, green: 0.96, blue: 0.98), Color(red: 0.92, green: 0.91, blue: 0.98), Color(red: 0.97, green: 0.97, blue: 0.99),
        ]
    }
}
