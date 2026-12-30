import ImageIO
import SwiftUI

extension Tour {
    /// The ticket's colour, adjusted to stay readable on a page in light and dark mode.
    var accent: UIColor {
        let rgb = ticket.accent
        let light = UIColor(rgb.readable(dark: false)), dark = UIColor(rgb.readable(dark: true))
        return UIColor { @Sendable in $0.userInterfaceStyle == .dark ? dark : light }
    }
}

nonisolated struct RGB: Equatable {
    var parts: [Double]

    init?(hex: String) {
        guard hex.count == 7, hex.first == "#", let value = Int(hex.dropFirst(), radix: 16) else { return nil }
        parts = [16, 8, 0].map { Double(value >> $0 & 0xFF) / 255 }
    }

    var hex: String { "#" + parts.map { String(format: "%02x", Int((min(max($0, 0), 1) * 255).rounded())) }.joined() }

    var luminance: Double {
        zip(parts, [0.2126, 0.7152, 0.0722]).reduce(0) { $0 + ($1.0 <= 0.04045 ? $1.0 / 12.92 : pow(($1.0 + 0.055) / 1.055, 2.4)) * $1.1 }
    }

    /// Mixes towards white on a dark page, or black on a light one, until it stands out. The web page does the same.
    func readable(dark: Bool) -> RGB {
        var result = self
        for mix in stride(from: 0.0, through: 1, by: 0.04) {
            result.parts = parts.map { $0 + ((dark ? 1 : 0) - $0) * mix }
            if dark ? (result.luminance + 0.05) / 0.05 >= 4.5 : 1.05 / (result.luminance + 0.05) >= 2.0 { break }
        }
        return result
    }
}

/// Headings are condensed capitals; body text is set in Newsreader, a variable serif bundled with the app.
extension Font {
    static func prose(_ style: Font.TextStyle = .body) -> Font { Font(UIFont.prose(style.uiStyle)) }
}

extension UIFont {
    /// The lettering of every heading: heavy, narrow capitals, a little larger than the size given because they're narrow.
    nonisolated static func heading(_ size: CGFloat, like style: UIFont.TextStyle = .title1) -> UIFont {
        UIFontMetrics(forTextStyle: style).scaledFont(for: .systemFont(ofSize: size * 1.12, weight: .heavy, width: .condensed))
    }

    static func prose(_ style: UIFont.TextStyle = .body) -> UIFont {
        let size = UIFontDescriptor.preferredFontDescriptor(withTextStyle: style).pointSize * 1.18
        // The font's weight is an axis that runs from 200 to 800.
        let axis = 0x7767_6874 // 'wght'
        let descriptor = UIFontDescriptor(fontAttributes: [.family: "Newsreader", kCTFontVariationAttribute as UIFontDescriptor.AttributeName: [axis: 400]])
        return UIFontMetrics(forTextStyle: style).scaledFont(for: UIFont(descriptor: descriptor, size: size))
    }
}

extension View {
    /// Sets a heading in condensed capitals. VoiceOver still reads the words as they were written.
    func heading(_ size: CGFloat, like style: UIFont.TextStyle = .title1) -> some View {
        // Capitals have nothing below the line, so lines sit closer together.
        font(Font(UIFont.heading(size, like: style))).lineSpacing(size * -0.18).textCase(.uppercase)
    }
}

private extension Font.TextStyle {
    var uiStyle: UIFont.TextStyle {
        switch self {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        default: .headline
        }
    }
}

extension UIColor {
    nonisolated convenience init(_ rgb: RGB) { self.init(red: rgb.parts[0], green: rgb.parts[1], blue: rgb.parts[2], alpha: 1) }
}

/// The numbered disc that stands for a stop everywhere: list, player and map.
struct StopBadge: View {
    let number: Int
    var size = 32.0
    var body: some View {
        Text("\(number)")
            .font(.system(size: size * 0.47, weight: .heavy))
            .foregroundStyle(Color(.systemBackground))
            .frame(width: size, height: size)
            .background(.tint, in: .circle)
            .accessibilityHidden(true)
    }
}

/// Shows an image from disk or the web, decoded no larger than it needs to be.
struct MediaImage: View {
    enum Shape {
        /// Fills whatever space the layout gives it.
        case fill
        case ratio(CGFloat)
        /// The photo's own shape, uncropped.
        case natural
    }

    let url: URL?
    var maxPixels = 1400
    var shape = Shape.fill
    var points: [Annotation] = []
    @State private var loaded: UIImage?

    /// Another size of the same photo will do at first, so one that moves between screens never blinks.
    private var image: UIImage? { loaded ?? url.flatMap(Self.ready) }

    var body: some View {
        Group {
            switch shape {
            case .fill: picture
            case .ratio(let ratio): picture.aspectRatio(ratio, contentMode: .fit)
            case .natural: picture.aspectRatio(image.map { $0.size.width / $0.size.height } ?? 4 / 3, contentMode: .fit)
            }
        }
        .task(id: url) {
            loaded = nil
            guard let url else { return }
            loaded = await Self.load(url, maxPixels: maxPixels)
        }
    }

    private var picture: some View {
        // The clear base takes whatever size the layout gives; the image only fills it.
        Color(.secondarySystemFill)
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .overlay { if let image, !points.isEmpty { PointOverlay(points: points, imageSize: image.size) } }
            .clipped()
    }

    private static let cache = NSCache<NSString, UIImage>()
    /// The largest copy of each photo loaded so far.
    private static let largest = NSCache<NSString, UIImage>()

    /// Files are named after their media id, so a photo is the same one before and after it's downloaded.
    private static func name(_ url: URL) -> String { url.deletingPathExtension().lastPathComponent }

    /// Any copy of a photo that's already in memory.
    static func ready(_ url: URL) -> UIImage? { largest.object(forKey: name(url) as NSString) }

    static func load(_ url: URL, maxPixels: Int) async -> UIImage? {
        let key = "\(name(url))#\(maxPixels)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            let data = url.isFileURL ? try? Data(contentsOf: url) : try? await URLSession.shared.data(from: url).0
            guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                            kCGImageSourceThumbnailMaxPixelSize: maxPixels, kCGImageSourceShouldCacheImmediately: true]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
        }.value
        if let image {
            cache.setObject(image, forKey: key)
            if image.size.width > ready(url)?.size.width ?? 0 { largest.setObject(image, forKey: name(url) as NSString) }
        }
        return image
    }
}

/// Paragraphs with inline Markdown.
struct Prose: View {
    /// Counted as SpokenText counts them, so a photo after a paragraph lands in the same place either way.
    private var paragraphs: [String] { text.components(separatedBy: "\n\n").filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
    let text: String
    /// Sets the first paragraph larger.
    var leads = false
    /// What to show after each paragraph, counting from 1.
    var after: (Int) -> AnyView = { _ in AnyView(EmptyView()) }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(paragraphs.enumerated()), id: \.offset) { i, paragraph in
                Text((try? AttributedString(markdown: paragraph, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(paragraph))
                    .font(leads && i == 0 ? .prose(.title3) : .prose())
                    .frame(maxWidth: .infinity, alignment: .leading)
                after(i + 1).textSelection(.disabled)
            }
        }
        .lineSpacing(6)
        .textSelection(.enabled)
    }
}

/// Darkens the bottom of a photo so white text reads over it.
struct PhotoScrim: View {
    var body: some View {
        LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: .black.opacity(0.8), location: 1)], startPoint: .top, endPoint: .bottom)
    }
}

extension View {
    /// Marks the picture that grows into the next screen, and that the screen shrinks back into.
    func opens(_ id: some Hashable, in space: Namespace.ID, corner: CGFloat) -> some View {
        matchedTransitionSource(id: id, in: space) { $0.clipShape(.rect(cornerRadius: corner)) }
    }

    /// An alert for a failed action. Set the message to show it.
    func failureAlert(_ title: LocalizedStringKey, message: Binding<String?>) -> some View {
        alert(title, isPresented: Binding { message.wrappedValue != nil } set: { if !$0 { message.wrappedValue = nil } }) {
            Button("OK", role: .cancel) {}
        } message: { Text(message.wrappedValue ?? "") }
    }
}

func clock(_ seconds: Double) -> String {
    Duration.seconds(max(0, seconds.isFinite ? seconds : 0)).formatted(.time(pattern: .minuteSecond))
}

/// "1.25×", or "1×" for a whole number.
func speed(_ rate: Float) -> String { "\(rate.formatted(.number.precision(.fractionLength(0...2))))×" }

extension Locale {
    /// The app's own translation nearest a language, or nil if it has none in that language.
    static func app(for code: String) -> Locale? {
        let base = { (code: String) in Locale(identifier: code).language.languageCode?.identifier }
        let own = Bundle.main.localizations.filter { $0 != "Base" }
        guard let match = Bundle.preferredLocalizations(from: own, forPreferences: [code]).first, base(match) == base(code) else { return nil }
        return Locale(identifier: match)
    }
}
