import Foundation
import PDFKit

/// Reads a web page as plain paragraphs.
nonisolated enum WebPage {
    /// Nothing is kept between pages, and no cookies are sent.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        config.httpShouldSetCookies = false
        config.httpAdditionalHeaders = ["Accept-Language": "en,*;q=0.5"]
        return URLSession(configuration: config)
    }()

    @concurrent static func paragraphs(of url: URL) async throws -> [String] {
        guard url.scheme == "https" else { throw URLError(.unsupportedURL) }
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.scheme == "https" else { throw URLError(.badServerResponse) }
        guard data.count < 8_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
        if response.mimeType == "application/pdf" { return paragraphs(plain: PDFDocument(data: data)?.string ?? "") }
        guard response.mimeType?.hasPrefix("text/") == true || response.mimeType?.contains("xml") == true else { throw URLError(.cannotDecodeContentData) }
        return paragraphs(html: String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? "")
    }

    static func paragraphs(html: String) -> [String] {
        var text = html
        // Attributes can hold a ">", so quoted parts are skipped whole.
        let tag = #"(?:"[^"]*"|'[^']*'|[^"'>])*>"#
        for (pattern, replacement) in [
            (#"(?s)<!--.*?-->|<![^>]*>"#, " "),
            (#"(?is)<(script|style|svg|noscript|template|nav|footer|select)\b.*?</\1\s*>"#, " "),
            (#"(?is)<sup\b.*?</sup\s*>"#, ""),
            (#"(?i)</?(p|div|li|ul|ol|dl|dd|dt|tr|table|section|article|header|main|aside|h[1-6]|br|figcaption|blockquote)\b"# + tag, "\n"),
            (#"</?[a-zA-Z]"# + tag, " "),
        ] { text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression) }
        return paragraphs(plain: decodingEntities(text))
    }

    /// Short lines, such as a heading or a row of opening hours, are joined to what follows them.
    private static func paragraphs(plain: String) -> [String] {
        var result: [String] = [], current = "", seen = Set<String>()
        for raw in plain.split(whereSeparator: \.isNewline) {
            let line = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard line.count > 1, line.count < 60 || seen.insert(line).inserted else { continue }
            for piece in pieces(of: line) {
                if current.count + piece.count > 500, !current.isEmpty { result.append(current); current = "" }
                current += current.isEmpty ? piece : (current.last?.isPunctuation == true ? " " : "; ") + piece
                if piece.count > 200 { result.append(current); current = "" }
            }
        }
        return current.isEmpty ? result : result + [current]
    }

    /// Splits a long paragraph between sentences.
    private static func pieces(of line: String) -> [String] {
        guard line.count > 600 else { return [line] }
        var result = [""]
        line.enumerateSubstrings(in: line.startIndex..., options: .bySentences) { sentence, _, _, _ in
            guard let sentence else { return }
            if result[result.count - 1].count + sentence.count > 500, !result[result.count - 1].isEmpty { result.append("") }
            result[result.count - 1] += sentence
        }
        return result.map { String($0.prefix(900)) }
    }

    private static func decodingEntities(_ text: String) -> String {
        let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "ndash": "–", "mdash": "—", "rsquo": "’", "lsquo": "‘", "ldquo": "“", "rdquo": "”",
                     "hellip": "…", "euro": "€", "pound": "£", "aacute": "á", "eacute": "é", "iacute": "í", "oacute": "ó", "uacute": "ú", "ntilde": "ñ", "uuml": "ü"]
        return text.replacing(/&(#[xX]?[0-9a-fA-F]+|[a-zA-Z]+);/) { match in
            let name = match.output.1
            guard name.first == "#" else { return named[String(name)] ?? " " }
            let digits = name.dropFirst(), hex = digits.first == "x" || digits.first == "X"
            return UInt32(hex ? digits.dropFirst() : digits, radix: hex ? 16 : 10).flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? " "
        }
    }
}
