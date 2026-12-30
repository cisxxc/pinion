import Foundation
import Testing
@testable import PinionArchive

/// These make packages with the usual tools, so they only run where those are.
@Suite struct DebTests {
    private static func run(_ command: String, in folder: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-ec", command]
        process.currentDirectoryURL = folder
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw ArchiveError("\(command) failed") }
    }

    private static func has(_ tool: String) -> Bool {
        ["/usr/bin", "/bin", "/opt/homebrew/bin", "/usr/local/bin"].contains { FileManager.default.isExecutableFile(atPath: "\($0)/\(tool)") }
    }

    @Test(arguments: [("tar", "cat"), ("gz", "gzip -c"), ("bz2", "bzip2 -c"), ("xz", "xz -c"), ("xz", "xz -c --block-size=100000 -9e"), ("xz", "xz -c --lzma2=lc=2,lp=2,pb=1"), ("lzma", "xz -c --format=lzma"), ("zst", "zstd -c -q")])
    func readsEveryKindOfCompression(kind: String, command: String) throws {
        guard Self.has(String(command.split(separator: " ")[0])) else { return }
        let folder = try TemporaryFolder()
        // Something of everything: text that packs well, noise that doesn't, and a long name.
        let words = Data((0..<60_000).map { UInt8(truncatingIfNeeded: "the wing and the gear ".utf8.map { $0 }[$0 * 7 % 22]) } + Data((0..<30_000).flatMap { "\($0 / 3)," .utf8 }))
        var seed: UInt64 = 9
        let noise = Data((0..<150_000).map { _ in seed = seed &* 6364136223846793005 &+ 1442695040888963407; return UInt8(truncatingIfNeeded: seed >> 40) })
        let long = "Library/Application Support/" + String(repeating: "long name ", count: 12) + "/a.txt"
        try folder.write("files/var/jb/\(long)", words)
        try folder.write("files/var/jb/Library/noise", noise)
        try folder.write("files/usr/empty", Data())
        try folder.write("control/control", Data("Package: com.example.mod\nName: A Mod\nVersion: 1.2\nDescription: Does things\n and more\n".utf8))
        try folder.write("debian-binary", Data("2.0\n".utf8))
        let name = kind == "tar" ? "data.tar" : "data.tar.\(kind)"
        try Self.run("""
            ln -s /elsewhere files/link
            (cd files && tar cf - .) | \(command) > \(name)
            (cd control && tar cf - ./control) | gzip -c > control.tar.gz
            """, in: folder.url)
        // Not with `ar`, as Apple's leaves out anything that isn't code.
        var package = Data("!<arch>\n".utf8)
        for file in ["debian-binary", "control.tar.gz", name] {
            let data = try Data(contentsOf: folder.url.appendingPathComponent(file))
            func field(_ text: String, _ width: Int) -> String { text.padding(toLength: width, withPad: " ", startingAt: 0) }
            package += Data((field(file, 16) + field("0", 12) + field("0", 6) + field("0", 6) + field("100644", 8) + field("\(data.count)", 10) + "`\n").utf8)
            package += data + (data.count % 2 == 1 ? Data("\n".utf8) : Data())
        }
        try folder.write("a.deb", package)

        let deb = try DebReader(url: folder.url.appendingPathComponent("a.deb"))
        #expect(deb.fields["Name"] == "A Mod" && deb.fields["Version"] == "1.2" && deb.fields["Description"] == "Does things\nand more")
        let out = folder.url.appendingPathComponent("out")
        try deb.extract(to: out)
        #expect(try Data(contentsOf: out.appendingPathComponent(long)) == words)
        #expect(try Data(contentsOf: out.appendingPathComponent("Library/noise")) == noise)
        #expect(try Data(contentsOf: out.appendingPathComponent("usr/empty")).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: out.appendingPathComponent("link").path))

        // The other way of writing names
        let bsd = "!<arch>\n" + "#1/16           0           0     0     100644  20        `\ncontrol.tar\0\0\0\0\0text"
        #expect(throws: ArchiveError("This .deb file is incomplete.")) { try DebReader(Data(bsd.utf8)) }

        // Damage is noticed or harmless, but never a crash.
        var broken = try Data(contentsOf: folder.url.appendingPathComponent("a.deb"))
        for place in stride(from: 200, to: broken.count, by: broken.count / 23) {
            let old = broken[place]
            broken[place] ^= 0x5A
            _ = try? DebReader(broken)
            broken[place] = old
        }
        for length in stride(from: 0, to: broken.count, by: broken.count / 17) { _ = try? DebReader(broken.prefix(length)) }
    }
}
