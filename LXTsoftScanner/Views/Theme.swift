import SwiftUI

extension Color {
    static let scanInk = Color(red: 0.06, green: 0.12, blue: 0.10)
    static let scanMuted = Color(red: 0.37, green: 0.43, blue: 0.40)
    static let scanAccent = Color(red: 0.08, green: 0.52, blue: 0.39)
    static let scanAccentDark = Color(red: 0.03, green: 0.31, blue: 0.23)
    static let scanPaper = Color(red: 1.00, green: 0.995, blue: 0.975)
    static let scanBackground = Color(red: 0.94, green: 0.96, blue: 0.93)
    static let scanLine = Color.black.opacity(0.08)
}

struct ScanBackground: View {
    var body: some View {
        LinearGradient(
            colors: [
                Color.white,
                Color.scanBackground,
                Color(red: 0.90, green: 0.95, blue: 0.91)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .ignoresSafeArea()
    }
}
