import SwiftUI
import ReadCore

/// Never contact the publisher while browsing. Use only Read's signed proxy.
struct StoryImage: View {
    enum Size { case small, large, cover }
    let article: Article
    let size: Size
    var preview = false
    @Environment(LibraryModel.self) private var model
    @State private var loaded: UIImage?
    @State private var forID: Int?

    private var sample: UIImage? {
        guard preview || model.demo, Examples.photos.indices.contains(article.id - 1) else { return nil }
        return UIImage(named: Examples.photos[article.id - 1])
    }

    var body: some View {
        Group {
            if let picture = sample ?? (forID == article.id ? loaded : nil) {
                switch size {
                case .small:
                    Image(uiImage: picture).resizable().scaledToFill().frame(width: 64, height: 59)
                        .clipShape(RoundedRectangle(cornerRadius: 10)).padding(.leading, 12)
                case .large:
                    Color.clear.aspectRatio(1.95, contentMode: .fit)
                        .overlay { Image(uiImage: picture).resizable().scaledToFill() }
                        .clipShape(RoundedRectangle(cornerRadius: 14)).padding(.bottom, 10)
                case .cover:
                    Color.clear.overlay { Image(uiImage: picture).resizable().scaledToFill() }.clipped()
                }
            } else { Color.clear.frame(width: 0, height: 0) }
        }
        .accessibilityHidden(true)
        .task(id: article.id) {
            guard !preview, let library = model.library, article.id > 0 else { return }
            do {
                guard let path = try await library.coverPath(id: article.id) else { return }
                try Task.checkCancellation()
                let bytes = try await library.image(path: path)
                guard let full = UIImage(data: bytes) else { return }
                let pixels: CGFloat = size == .small ? 220 : 1100
                let thumbnail = await full.byPreparingThumbnail(ofSize: CGSize(width: pixels, height: pixels))
                try Task.checkCancellation()
                loaded = thumbnail
                forID = article.id
            } catch { /* Missing previews collapse to text. */ }
        }
    }
}
