import AppKit
import Foundation

/// Validated payload relayed from a channel WebView's clipboard bridge (e.g. Zalo "Sao chép"
/// button, custom right-click "Copy" menu, `navigator.clipboard.writeText`/`write`, or
/// `document.execCommand('copy')`) to macOS `NSPasteboard`.
public struct ClipboardWritePayload: Equatable, Sendable {
    public static let maxTextBytes = 2_000_000
    public static let maxHTMLBytes = 4_000_000
    public static let maxImageBytes = 15_000_000

    public let text: String?
    public let html: String?
    public let imageData: Data?
    public let imageMime: String?
    public let source: String

    public init?(
        text: String? = nil,
        html: String? = nil,
        imageData: Data? = nil,
        imageMime: String? = nil,
        source: String = "unknown"
    ) {
        let validText: String?
        if let text, !text.isEmpty, text.utf8.count <= Self.maxTextBytes {
            validText = text
        } else {
            validText = nil
        }

        let validHTML: String?
        if let html, !html.isEmpty, html.utf8.count <= Self.maxHTMLBytes {
            validHTML = html
        } else {
            validHTML = nil
        }

        let validImage: Data?
        if let imageData, !imageData.isEmpty, imageData.count <= Self.maxImageBytes {
            validImage = imageData
        } else {
            validImage = nil
        }

        guard validText != nil || validHTML != nil || validImage != nil else {
            return nil
        }

        self.text = validText
        self.html = validHTML
        self.imageData = validImage
        self.imageMime = validImage != nil ? imageMime?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() : nil
        self.source = source.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public init?(bridgeDictionary dict: [String: Any]) {
        let text = dict["text"] as? String
        let html = dict["html"] as? String
        let source = (dict["source"] as? String) ?? "bridge"
        let rawMime = dict["imageMime"] as? String

        var decodedImage: Data?
        if let rawBase64 = dict["imageBase64"] as? String, !rawBase64.isEmpty {
            let stripped: String
            if rawBase64.prefix(5).lowercased() == "data:",
               let comma = rawBase64.prefix(128).firstIndex(of: ",") {
                stripped = String(rawBase64[rawBase64.index(after: comma)...])
            } else {
                stripped = rawBase64
            }
            // Reject oversized base64 strings before decoding (~4/3 expansion).
            if stripped.utf8.count <= (Self.maxImageBytes * 4 / 3) + 64,
               let data = Data(base64Encoded: stripped, options: [.ignoreUnknownCharacters]),
               data.count <= Self.maxImageBytes {
                decodedImage = data
            }
        }

        self.init(
            text: text,
            html: html,
            imageData: decodedImage,
            imageMime: rawMime,
            source: source
        )
    }
}

/// Writes validated text, HTML, and image payloads to macOS `NSPasteboard` so copied Zalo/chat
/// messages paste reliably into any other macOS application or window.
public enum ClipboardBridgeWriter {
    @discardableResult
    public static func write(
        _ payload: ClipboardWritePayload,
        to pasteboard: NSPasteboard = .general
    ) -> Bool {
        let item = NSPasteboardItem()
        var wroteAny = false

        if let text = payload.text {
            if item.setString(text, forType: .string) {
                wroteAny = true
            }
        }

        if let html = payload.html {
            if item.setString(html, forType: .html) {
                wroteAny = true
            }
            if payload.text == nil {
                // Provide a plain-text fallback when only HTML was supplied.
                let stripped = stripBasicHTMLTags(html)
                if !stripped.isEmpty {
                    _ = item.setString(stripped, forType: .string)
                }
            }
        }

        if let imageData = payload.imageData,
           let image = NSImage(data: imageData) {
            let tiffData = image.tiffRepresentation
            if let pngData = pngData(from: tiffData, originalData: imageData, mime: payload.imageMime) {
                if item.setData(pngData, forType: .png) {
                    wroteAny = true
                }
            }
            if let tiffData {
                if item.setData(tiffData, forType: .tiff) {
                    wroteAny = true
                }
            }
        }

        guard wroteAny else {
            return false
        }

        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
    }

    private static func pngData(from tiffData: Data?, originalData: Data, mime: String?) -> Data? {
        if mime == "image/png" || isPNGHeader(originalData) {
            return originalData
        }
        guard let tiffData,
              let bitmap = NSBitmapImageRep(data: tiffData) else {
            return nil
        }
        return bitmap.representation(using: .png, properties: [:])
    }

    private static func isPNGHeader(_ data: Data) -> Bool {
        guard data.count >= 8 else { return false }
        return data[0] == 0x89 && data[1] == 0x50 && data[2] == 0x4E && data[3] == 0x47
    }

    private static func stripBasicHTMLTags(_ html: String) -> String {
        html
            .replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"</(p|div|li)>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
