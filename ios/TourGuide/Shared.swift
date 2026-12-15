import ImageIO
import SwiftUI

/// The numbered disc that stands for a stop everywhere: list, player and map.
struct StopBadge: View {
    let number: Int
    var size = 32.0
    var body: some View {
        Text("\(number)")
            .font(.system(size: size * 0.47, weight: .bold, design: .rounded))
            .foregroundStyle(Color(.systemBackground))
            .frame(width: size, height: size)
            .background(Color.accentColor, in: .circle)
            .accessibilityHidden(true)
    }
}

/// Shows an image from disk or the web, decoded no larger than it needs to be.
struct MediaImage: View {
    let url: URL?
    var maxPixels = 1400
    @State private var image: UIImage?

    var body: some View {
        // The clear base takes whatever size the layout gives; the image only fills it.
        Color(.secondarySystemFill)
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .clipped()
            .task(id: url) {
                image = nil
                guard let url else { return }
                image = await Self.load(url, maxPixels: maxPixels)
            }
    }

    private static let cache = NSCache<NSString, UIImage>()

    private static func load(_ url: URL, maxPixels: Int) async -> UIImage? {
        let key = "\(url.absoluteString)#\(maxPixels)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            let data = url.isFileURL ? try? Data(contentsOf: url) : try? await URLSession.shared.data(from: url).0
            guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                            kCGImageSourceThumbnailMaxPixelSize: maxPixels, kCGImageSourceShouldCacheImmediately: true]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
        }.value
        if let image { cache.setObject(image, forKey: key) }
        return image
    }
}

/// Paragraphs with inline Markdown.
struct Prose: View {
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(text.components(separatedBy: "\n\n").enumerated()), id: \.offset) { _, paragraph in
                Text((try? AttributedString(markdown: paragraph, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(paragraph))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .lineSpacing(4)
        .textSelection(.enabled)
    }
}

extension View {
    /// An alert for a failed action. Set the message to show it.
    func failureAlert(_ title: String, message: Binding<String?>) -> some View {
        alert(title, isPresented: Binding { message.wrappedValue != nil } set: { if !$0 { message.wrappedValue = nil } }) {
            Button("OK", role: .cancel) {}
        } message: { Text(message.wrappedValue ?? "") }
    }
}

func clock(_ seconds: Double) -> String {
    Duration.seconds(max(0, seconds.isFinite ? seconds : 0)).formatted(.time(pattern: .minuteSecond))
}
