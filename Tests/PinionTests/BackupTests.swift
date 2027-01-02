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

@Suite struct KeptListTests {
    private struct Old: Codable, Equatable { var name: String }
    private struct New: Codable { var name: String, extra: Int? }
    private struct Changed: Codable { var name: Int }

    private func save(_ value: some Encodable, _ name: String, in folder: TemporaryFolder) throws -> URL {
        try folder.write(name, JSONEncoder().encode(value))
        return folder.url.appendingPathComponent(name)
    }

    @Test func readsWhatANewerVersionAddedTo() throws {
        let folder = try TemporaryFolder()
        let file = try save([New(name: "a", extra: 1)], "list.json", in: folder)
        let (value, outcome) = KeptList.read([Old].self, from: file)
        #expect(value == [Old(name: "a")] && outcome == .fine)
        #expect(KeptList.read([Old].self, from: folder.url.appendingPathComponent("none.json")).outcome == .fine)
    }

    @Test func keepsWhatItCannotRead() throws {
        let folder = try TemporaryFolder()
        let file = try save([Changed(name: 1)], "list.json", in: folder), before = try Data(contentsOf: file)
        func kept(_ number: Int) -> Data? { try? Data(contentsOf: folder.url.appendingPathComponent("list-unreadable-\(number).json")) }
        for _ in 0..<2 {
            let (value, outcome) = KeptList.read([Old].self, from: file)
            #expect(value == nil && outcome == .broken(isRecovered: false))
        }
        // Once is enough for the same one, and another doesn't take its place.
        #expect(kept(1) == before && kept(2) == nil)
        _ = try save([Changed(name: 2)], "list.json", in: folder)
        _ = KeptList.read([Old].self, from: file)
        #expect(try kept(1) == before && kept(2) == Data(contentsOf: file))
    }

    @Test func goesBackToTheNewestCopyItCanRead() throws {
        let folder = try TemporaryFolder(), copies = ListCopies(folder: folder.url.appendingPathComponent("Copies"), kept: 2)
        var file = folder.url
        for (index, name) in ["first", "second", "third"].enumerated() {
            file = try save([Old(name: name)], "list.json", in: folder)
            #expect(copies.take([file, folder.url.appendingPathComponent("none.json")], for: "1.\(index) (1/2)", now: Date(timeIntervalSince1970: 1_800_000_000 + Double(index))))
        }
        #expect(copies.of(file).count == 2)
        _ = try save([Changed(name: 1)], "list.json", in: folder)
        #expect(KeptList.read([Old].self, from: file, copies: copies.of(file)).value == [Old(name: "third")])
        #expect(copies.take([file], for: "2.0", now: Date(timeIntervalSince1970: 1_800_000_009)))
        // The newest is as unreadable as what's there.
        let (value, outcome) = KeptList.read([Old].self, from: file, copies: copies.of(file))
        #expect(value == [Old(name: "third")] && outcome == .broken(isRecovered: true))
    }
}
