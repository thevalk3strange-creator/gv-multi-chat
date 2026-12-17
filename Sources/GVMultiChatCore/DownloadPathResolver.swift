import Foundation

/// Resolves non-overwriting file destinations inside the downloads folder.
public enum DownloadPathResolver {
    public static func defaultDownloadsDirectory(fileManager: FileManager = .default) -> URL {
        fileManager.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
    }

    public static func uniqueDestinationURL(
        in directory: URL,
        suggestedFilename: String,
        reservedURLs: Set<URL> = [],
        fileManager: FileManager = .default
    ) -> URL {
        let sanitized = sanitizeFilename(suggestedFilename)
        let candidate = directory.appendingPathComponent(sanitized)
        if !reservedURLs.contains(candidate) && !fileManager.fileExists(atPath: candidate.path) {
            return candidate
        }

        let nsName = sanitized as NSString
        let ext = nsName.pathExtension
        let stem = nsName.deletingPathExtension

        var counter = 1
        while true {
            let numberedName = ext.isEmpty
                ? "\(stem) (\(counter))"
                : "\(stem) (\(counter)).\(ext)"
            let nextURL = directory.appendingPathComponent(numberedName)
            if !reservedURLs.contains(nextURL) && !fileManager.fileExists(atPath: nextURL.path) {
                return nextURL
            }
            counter += 1
        }
    }

    private static func sanitizeFilename(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let leaf = (trimmed as NSString).lastPathComponent
        let cleaned = leaf.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if cleaned.isEmpty || cleaned == "." || cleaned == ".." {
            return "download"
        }
        return cleaned
    }
}
