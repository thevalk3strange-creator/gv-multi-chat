import AppKit
import Foundation
import GVMultiChatCore
import SwiftUI

@MainActor
private enum ChannelImageCache {
    private static var bundledImages: [ChannelTemplate: NSImage] = [:]
    private static var customFavicons: [String: NSImage] = [:]
    private static var failedOrigins: Set<String> = []
    private static var inFlightFetches: [String: Task<Void, Never>] = [:]

    static func bundledImage(for template: ChannelTemplate) -> NSImage? {
        if let cached = bundledImages[template] {
            return cached
        }
        guard let url = ChannelIconCatalog.iconURL(for: template),
              let image = NSImage(contentsOf: url) else {
            return nil
        }
        bundledImages[template] = image
        return image
    }

    static func originKey(for url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return nil
        }
        let port = url.port ?? (scheme == "https" ? 443 : 80)
        return "\(scheme)://\(host):\(port)"
    }

    static func cachedFavicon(for url: URL) -> NSImage? {
        guard let key = originKey(for: url) else { return nil }
        return customFavicons[key]
    }

    static func fetchFaviconIfNeeded(for url: URL) async -> NSImage? {
        guard let key = originKey(for: url),
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased() else {
            return nil
        }
        if let cached = customFavicons[key] {
            return cached
        }
        if failedOrigins.contains(key) {
            return nil
        }
        if let existingTask = inFlightFetches[key] {
            await existingTask.value
            return customFavicons[key]
        }

        let portSuffix = url.port.map { ":\($0)" } ?? ""
        let candidates: [URL] = [
            URL(string: "\(scheme)://\(host)\(portSuffix)/apple-touch-icon.png"),
            URL(string: "\(scheme)://\(host)\(portSuffix)/favicon.ico")
        ].compactMap { $0 }

        let task = Task<Void, Never> {
            var hadNonCancelledFailure = false
            for candidate in candidates {
                if Task.isCancelled { return }
                var request = URLRequest(url: candidate, timeoutInterval: 5)
                request.setValue(DesktopUserAgent.safariMacOS, forHTTPHeaderField: "User-Agent")
                do {
                    let (data, response) = try await URLSession.shared.data(for: request)
                    if let http = response as? HTTPURLResponse,
                       (200..<300).contains(http.statusCode),
                       !data.isEmpty,
                       data.count <= 512_000,
                       let image = NSImage(data: data),
                       image.isValid {
                        customFavicons[key] = image
                        return
                    }
                    hadNonCancelledFailure = true
                } catch is CancellationError {
                    return
                } catch let urlError as URLError where urlError.code == .cancelled {
                    return
                } catch {
                    hadNonCancelledFailure = true
                }
            }

            if hadNonCancelledFailure && !Task.isCancelled {
                failedOrigins.insert(key)
            }
        }

        inFlightFetches[key] = task
        await task.value
        inFlightFetches.removeValue(forKey: key)
        return customFavicons[key]
    }
}

/// Renders the bundled real brand logo for built-in channels, or a fetched favicon / colored monogram for custom websites.
struct ChannelLogoView: View {
    let template: ChannelTemplate
    let url: URL?
    let colorHex: String
    let size: CGFloat
    var debounceFaviconFetch: Bool = false

    @State private var customFavicon: NSImage?

    private var cornerRadius: CGFloat {
        max(5, size * 0.22)
    }

    var body: some View {
        Group {
            if let bundled = ChannelImageCache.bundledImage(for: template) {
                Image(nsImage: bundled)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
                    }
            } else if let customFavicon {
                Image(nsImage: customFavicon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color(hex: colorHex).gradient)
                        .frame(width: size, height: size)

                    Text(monogramText)
                        .font(.system(size: max(9, size * 0.39), weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }
            }
        }
        .task(id: faviconTaskKey) {
            guard template == .custom, let url else {
                customFavicon = nil
                return
            }
            if let cached = ChannelImageCache.cachedFavicon(for: url) {
                customFavicon = cached
                return
            }
            customFavicon = nil
            if debounceFaviconFetch {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
            }
            let fetched = await ChannelImageCache.fetchFaviconIfNeeded(for: url)
            guard !Task.isCancelled else { return }
            customFavicon = fetched
        }
    }

    private var faviconTaskKey: String {
        let origin = url.flatMap { ChannelImageCache.originKey(for: $0) } ?? ""
        return "\(template.rawValue)-\(origin)"
    }

    private var monogramText: String {
        if template == .custom, var host = url?.host?.lowercased() {
            if host.hasPrefix("www.") {
                host = String(host.dropFirst(4))
            }
            if let first = host.first {
                return String(first).uppercased()
            }
        }
        return template.shortBadgeText
    }
}
