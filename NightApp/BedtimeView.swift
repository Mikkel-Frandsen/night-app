import SwiftUI

struct BedtimeView: View {
    var body: some View {
        Label("Bedtime", systemImage: "moon.fill")
            .font(.largeTitle.bold())
            .preferredColorScheme(.dark)
    }
}

#Preview {
    BedtimeView()
}
