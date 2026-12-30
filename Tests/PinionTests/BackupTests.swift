import Foundation
import Testing
@testable import PinionBackup

@Suite struct BackupTests {
    @Test(arguments: [0, 5, 1 << 20, 1 << 20 + 1, 2_500_000])
    func opensOnlyWithThePassword(size: Int) throws {
        let folder = try TemporaryFolder()
        let content = Data((0..<size).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 3) })
        try folder.write("in", content)
        func url(_ name: String) -> URL { folder.url.appendingPathComponent(name) }
        try SealedFile.seal(url("in"), to: url("sealed"), password: "caf\u{e9}")
        #expect(SealedFile.isSealed(url("sealed")) && !SealedFile.isSealed(url("in")))
        try SealedFile.open(url("sealed"), to: url("out"), password: "cafe\u{301}")
        #expect(try Data(contentsOf: url("out")) == content)
        #expect(throws: SealedFile.WrongPassword.self) { try SealedFile.open(url("sealed"), to: url("no"), password: "cafe") }
        #expect(!FileManager.default.fileExists(atPath: url("no").path))
    }

    @Test func noticesDamage() throws {
        let folder = try TemporaryFolder()
        try folder.write("in", Data(repeating: 7, count: 2 << 20))
        func url(_ name: String) -> URL { folder.url.appendingPathComponent(name) }
        try SealedFile.seal(url("in"), to: url("sealed"), password: "p")
        let good = try Data(contentsOf: url("sealed"))
        let step = 1 << 20 + 16
        var changed = good, swapped = good
        changed[100] ^= 1
        swapped.replaceSubrange(28..<(28 + step), with: good[(28 + step)..<(28 + 2 * step)])
        for (name, bad) in [("changed", changed), ("swapped", swapped), ("cut to a whole piece", good.prefix(28 + step)), ("cut", good.prefix(500)), ("short", good.prefix(10))] {
            try bad.write(to: url("bad"))
            #expect(throws: SealedFile.WrongPassword.self, "\(name)") { try SealedFile.open(url("bad"), to: url("out"), password: "p") }
        }
    }
}
