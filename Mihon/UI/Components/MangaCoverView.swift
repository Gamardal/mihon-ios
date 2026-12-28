import SwiftUI

struct MangaCoverView: View {
    let urlString: String?
    var unreadCount: Int = 0
    var showUnreadBadge: Bool = false

    @State private var uiImage: UIImage?
    @State private var didFail = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            GeometryReader { geo in
                coverContent
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
            }
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .background(Color(.secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
            )

            if showUnreadBadge && unreadCount > 0 {
                Text("\(unreadCount)")
                    .font(.caption2.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.accentColor, in: Capsule())
                    .padding(6)
            }
        }
        .onAppear {
            if uiImage == nil, let urlString, !urlString.isEmpty {
                uiImage = ImageCache.shared.cachedImageSync(for: urlString)
            }
        }
        .task(id: urlString) {
            await loadCover()
        }
    }

    @ViewBuilder
    private var coverContent: some View {
        if let uiImage {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFill()
        } else if didFail || (urlString?.isEmpty ?? true) {
            placeholder
        } else {
            Color(.tertiarySystemFill)
        }
    }

    private var placeholder: some View {
        ZStack {
            Color(.tertiarySystemFill)
            Image(systemName: "book.closed")
                .font(.title2)
                .foregroundStyle(.secondary)
        }
    }

    private func loadCover() async {
        guard let urlString, !urlString.isEmpty else {
            uiImage = nil
            didFail = false
            return
        }
        didFail = false
        if let cached = ImageCache.shared.cachedImageSync(for: urlString) {
            uiImage = cached
            return
        }
        uiImage = nil
        if let loaded = await ImageCache.shared.loadImage(urlString: urlString, persistOnDisk: true) {
            withAnimation(.easeIn(duration: 0.15)) {
                uiImage = loaded
            }
        } else {
            didFail = true
        }
    }
}
