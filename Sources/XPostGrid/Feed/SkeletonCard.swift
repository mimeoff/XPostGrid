import SwiftUI

/// A card-shaped placeholder shown while the first posts load, with a soft pulse.
struct SkeletonCard: View {
    let seed: Int
    @State private var dim = false

    var body: some View {
        let lines = [3, 2, 4, 2, 3, 1][seed % 6]
        let media = seed % 3 != 1
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(.quaternary).frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 4).fill(.quaternary).frame(width: 140, height: 12)
                ForEach(0..<lines, id: \.self) { line in
                    RoundedRectangle(cornerRadius: 4).fill(.quaternary)
                        .frame(height: 12)
                        .frame(maxWidth: line == lines - 1 ? 180 : .infinity, alignment: .leading)
                }
                if media {
                    RoundedRectangle(cornerRadius: 10).fill(.quaternary)
                        .aspectRatio(seed % 2 == 0 ? 1.6 : 1.2, contentMode: .fit)
                        .padding(.top, 4)
                }
                RoundedRectangle(cornerRadius: 4).fill(.quaternary).frame(height: 10).padding(.top, 4)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .opacity(dim ? 0.55 : 1)
        .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true).delay(Double(seed % 3) * 0.15),
                   value: dim)
        .onAppear { dim = true }
        .accessibilityLabel(L("正在加载", "Loading"))
    }
}
