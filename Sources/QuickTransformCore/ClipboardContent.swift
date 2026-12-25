import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A result in the formats it has on the clipboard, as one item (design §10).
public struct ClipboardContent: Sendable, Equatable {
    public struct Item: Sendable, Equatable {
        public var type: UTType
        public var data: Data
    }

    /// The best format first. No type is there twice.
    public private(set) var items: [Item] = []

    /// Throws when image data can't be read, so it is never copied.
    public init(_ formats: [ResultFormat]) throws(ScriptError) {
        for format in formats {
            guard let type = format.contentType else { throw .unknownType(format.type) }
            if Self.isBitmap(type) {
                guard let png = try Self.png(format.data) else {
                    throw ScriptError("The \(format.type) data isn't an image that can be read.", forLog: "The data isn't an image that can be read.")
                }
                // Two bitmaps are the same picture. One that already was a PNG has lost nothing.
                if type == .png { items.removeAll { $0.type == .png } }
                add(.png, png)
            } else if type == .html {
                add(type, Self.markedUTF8(format.data))
            } else {
                add(type == .plainText ? .utf8PlainText : type, format.data)
            }
        }
        // For the apps that only take text. RTF is left out: its source means nothing to a person.
        if let text = formats.first(where: { $0.contentType.map { $0.conforms(to: .text) && !$0.conforms(to: .rtf) } ?? false }) {
            add(.utf8PlainText, text.data)
        }
    }

    /// Notes and other AppKit apps read HTML that doesn't name its encoding as
    /// Latin-1, which breaks every accent.
    private static func markedUTF8(_ html: Data) -> Data {
        guard let text = String(data: html, encoding: .utf8), !text.isEmpty, !namesCharset(text) else { return html }
        return Data("<meta charset=\"utf-8\">".utf8) + html
    }

    /// Looks for the tag where browsers do, in the first 1024 characters.
    private static func namesCharset(_ html: String) -> Bool {
        let start = String(html.prefix(1024)).replacing(/<!--(?s:.*?)(-->|$)/, with: "")
        return start.matches(of: /(?i)<meta\s(?:"[^"]*"|'[^']*'|[^>"'])*>/).contains { match in
            // Another attribute can hold the word, except where it names the content type.
            let names = match.output.replacing(/"[^"]*"|'[^']*'/, with: "\"\"")
            return names.contains(/(?i)\scharset\s*=/) || match.output.contains(/(?i)http-equiv\s*=\s*["']?content-type/) && match.output.contains(/(?i)charset\s*=/)
        }
    }

    private mutating func add(_ type: UTType, _ data: Data) {
        if !items.contains(where: { $0.type == type }) { items.append(Item(type: type, data: data)) }
    }

    /// The format to show or save as a picture.
    public var picture: Item? {
        items.first { $0.type == .png } ?? items.first { $0.type.conforms(to: .image) || $0.type == .pdf }
    }

    private static func isBitmap(_ type: UTType) -> Bool { type.conforms(to: .image) && !type.conforms(to: .svg) }

    /// More than any camera takes. A small file can claim to be a huge picture, which
    /// would take all the memory here or in the app that pastes it.
    static let maxPixels = 250_000_000

    /// The image as a PNG, turned the right way up. Nil if it can't be read.
    private static func png(_ data: Data) throws(ScriptError) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        guard width <= maxPixels / height else { throw ScriptError("The image has more than \(maxPixels / 1_000_000) million pixels.") }
        let type = CGImageSourceGetType(source) as String?
        if type == UTType.png.identifier { return isWholePNG(data) ? data : nil }
        if type == UTType.jpeg.identifier, !isWholeJPEG(data) { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, // cameras store photos sideways
            kCGImageSourceThumbnailMaxPixelSize: max(width, height),
        ]
        let output = NSMutableData()
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    // ImageIO reads files that were cut off, and says they are complete. What is
    // missing is then blank. Anything after the end is fine.

    /// Follows the chunks to the last one.
    private static func isWholePNG(_ data: Data) -> Bool {
        data.withUnsafeBytes { bytes in
            var i = 8
            while i + 12 <= bytes.count { // length, type, content, checksum
                if bytes[i + 4..<i + 8].elementsEqual("IEND".utf8) { return true }
                i += 12 + Int(UInt32(bigEndian: bytes.loadUnaligned(fromByteOffset: i, as: UInt32.self)))
            }
            return false
        }
    }

    /// Follows the segments to the end marker. A thumbnail inside one has its own.
    private static func isWholeJPEG(_ data: Data) -> Bool {
        data.withUnsafeBytes { bytes in
            var i = 2
            while i < bytes.count, let mark = memchr(bytes.baseAddress! + i, 0xFF, bytes.count - i) {
                i = bytes.baseAddress!.distance(to: UnsafeRawPointer(mark)) + 1
                guard i < bytes.count else { return false }
                switch bytes[i] {
                case 0xD9: return true
                case 0xFF: break // padding: this one can start the marker
                case 0x00, 0x01, 0xD0...0xD8: i += 1 // part of the picture
                default:
                    guard i + 2 < bytes.count else { return false }
                    i += 1 + Int(bytes[i + 1]) << 8 + Int(bytes[i + 2])
                }
            }
            return false
        }
    }
}
