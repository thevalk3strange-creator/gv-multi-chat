import Testing
import Foundation
@testable import GVMultiChatCore

@Suite("DownloadPathResolver")
struct DownloadPathResolverTests {
    @Test("Generates non-overwriting filenames when collisions exist")
    func resolvesCollisions() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("GVDownloads-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let first = DownloadPathResolver.uniqueDestinationURL(in: dir, suggestedFilename: "invoice.pdf")
        #expect(first.lastPathComponent == "invoice.pdf")

        try Data("a".utf8).write(to: first)
        let second = DownloadPathResolver.uniqueDestinationURL(in: dir, suggestedFilename: "invoice.pdf")
        #expect(second.lastPathComponent == "invoice (1).pdf")

        try Data("b".utf8).write(to: second)
        let third = DownloadPathResolver.uniqueDestinationURL(in: dir, suggestedFilename: "invoice.pdf")
        #expect(third.lastPathComponent == "invoice (2).pdf")
    }

    @Test("Handles filenames without extensions and sanitizes traversal")
    func handlesEdgeFilenames() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("GVDownloads-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let noExt1 = DownloadPathResolver.uniqueDestinationURL(in: dir, suggestedFilename: "README")
        #expect(noExt1.lastPathComponent == "README")
        try Data("x".utf8).write(to: noExt1)

        let noExt2 = DownloadPathResolver.uniqueDestinationURL(in: dir, suggestedFilename: "README")
        #expect(noExt2.lastPathComponent == "README (1)")

        let sanitized = DownloadPathResolver.uniqueDestinationURL(in: dir, suggestedFilename: "../../etc/passwd")
        #expect(sanitized.deletingLastPathComponent().standardizedFileURL == dir.standardizedFileURL)
        #expect(sanitized.lastPathComponent == "passwd")

        let fallback = DownloadPathResolver.uniqueDestinationURL(in: dir, suggestedFilename: "   ")
        #expect(fallback.lastPathComponent == "download")
    }
}
