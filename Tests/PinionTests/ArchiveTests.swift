import Foundation
import Testing
@testable import PinionArchive

@Suite struct ArchiveTests {
    @Test func survivesBeingPackedAndUnpacked() throws {
        let source = try TemporaryFolder()
        try source.write("Payload/A.app/small.txt", Data("hello".utf8))
        try source.write("Payload/A.app/empty", Data())
        try source.write("Payload/A.app/b\u{e9}.bin", Data((0..<700_000).map { UInt8(truncatingIfNeeded: $0 &* 31) }))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: source.url.appendingPathComponent("Payload/A.app/small.txt").path)

        let package = try StoredPackage(folder: source.url)
        let output = try TemporaryFolder()
        let ipa = output.url.appendingPathComponent("a.ipa")
        try package.write(to: ipa)
        let unpacked = output.url.appendingPathComponent("out")
        let digests = try ZipReader(url: ipa).extract(to: unpacked)

        #expect(digests.count == 3)
        for path in digests.keys {
            #expect(try Data(contentsOf: unpacked.appendingPathComponent(path)) == Data(contentsOf: source.url.appendingPathComponent(path)))
            #expect(try digests[path] == FileDigest(contentsOf: unpacked.appendingPathComponent(path)))
        }
        let mode = try FileManager.default.attributesOfItem(atPath: unpacked.appendingPathComponent("Payload/A.app/small.txt").path)[.posixPermissions]
        #expect((mode as? NSNumber)?.intValue == 0o755)
    }

    @Test func readsTheSameBytesFromAnyOffset() throws {
        let source = try TemporaryFolder()
        try source.write("Payload/a", Data((0..<5000).map { UInt8(truncatingIfNeeded: $0) }))
        try source.write("Payload/b", Data("second".utf8))
        let package = try StoredPackage(folder: source.url)
        let whole = try package.read(at: 0, count: package.size)
        #expect(whole.count == package.size)
        for offset in stride(from: 0, to: package.size, by: 97) {
            #expect(try package.read(at: offset, count: 211) == whole.dropFirst(offset).prefix(211))
        }
        #expect(try package.read(at: package.size, count: 10).isEmpty)
    }

    /// An archive with one stored file under a name that's been swapped for another of the same length.
    private func archive(renaming name: String, to other: String) throws -> Data {
        let source = try TemporaryFolder()
        try source.write(name, Data("x".utf8))
        let package = try StoredPackage(folder: source.url)
        var data = try package.read(at: 0, count: package.size)
        while let range = data.range(of: Data(name.utf8)) { data.replaceSubrange(range, with: Data(other.utf8)) }
        return data
    }

    @Test(arguments: ["../abc", "/abcde", "a/../.."])
    func refusesToWriteOutsideItsFolder(name: String) throws {
        let data = try archive(renaming: String(repeating: "q", count: name.utf8.count), to: name)
        #expect(throws: ArchiveError.self) { try ZipReader(data: data) }
    }

    /// Packs a folder with these links in it, and unpacks that again.
    private func unpack(_ links: [String: String]) throws {
        let source = try TemporaryFolder(), output = try TemporaryFolder(), files = FileManager.default
        try source.write("Payload/a/b/file", Data("x".utf8))
        for (path, target) in links {
            let place = source.url.appendingPathComponent(path)
            try files.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.createSymbolicLink(atPath: place.path, withDestinationPath: target)
        }
        let file = output.url.appendingPathComponent("a.ipa")
        try StoredPackage(folder: source.url).write(to: file)
        try ZipReader(url: file).extract(to: output.url.appendingPathComponent("out"))
    }

    @Test func followsLinksThatStayInside() throws {
        try unpack(["Kit/Versions/Current": "A", "Kit/Kit": "Versions/Current/Kit", "Payload/up": "a/b/../../a/b/file"])
    }

    @Test func refusesLinksThatLeadOutTogether() throws {
        // Each of these looks fine by itself.
        #expect(throws: ArchiveError.self) { try unpack(["Payload/a/b/c": "../../..", "Payload/out": "a/b/c/../secret"]) }
        #expect(throws: ArchiveError.self) { try unpack(["Payload/out": "../../secret"]) }
        #expect(throws: ArchiveError.self) { try unpack(["Payload/out": "/etc"]) }
        #expect(throws: ArchiveError.self) { try unpack(["Payload/one": "two", "Payload/two": "one"]) }
    }

    @Test func noticesDamage() throws {
        let source = try TemporaryFolder()
        try source.write("file", Data("some contents".utf8))
        let package = try StoredPackage(folder: source.url)
        var data = try package.read(at: 0, count: package.size)
        data.replaceSubrange(data.range(of: Data("some".utf8))!, with: Data("same".utf8))
        let output = try TemporaryFolder()
        #expect(throws: ArchiveError.self) { try ZipReader(data: data).extract(to: output.url.appendingPathComponent("out")) }
        #expect(throws: ArchiveError.self) { try ZipReader(data: data.prefix(40)) }
        #expect(throws: ArchiveError.self) { try ZipReader(data: Data()) }
    }
}

final class TemporaryFolder {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("pinion-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    func write(_ path: String, _ data: Data) throws {
        let file = url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
    }
}
