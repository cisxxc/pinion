import Foundation
import PinionArchive
import Testing
@testable import PinionSigner

@Suite struct ModTests {
    private static func plist(_ values: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
    }

    private static func zip(_ files: [String: Data]) throws -> (folder: TemporaryFolder, url: URL) {
        let folder = try TemporaryFolder()
        for (path, data) in files { try folder.write("in/\(path)", data) }
        let url = folder.url.appendingPathComponent("Mod.zip")
        try StoredPackage(folder: folder.url.appendingPathComponent("in")).write(to: url)
        return (folder, url)
    }

    @Test func changesWhatABinaryLoads() throws {
        let folder = try TemporaryFolder()
        try folder.write("a", Fixture.binary(libraries: ["/usr/lib/one.dylib", "@rpath/two.dylib"]))
        let url = folder.url.appendingPathComponent("a")
        let before = try Data(contentsOf: url)
        try MachO.changeLibraries(of: url)
        #expect(try Data(contentsOf: url) == before)

        let long = "@loader_path/" + String(repeating: "x", count: 200)
        try MachO.changeLibraries(of: url, adding: ["@executable_path/new.dylib", "@executable_path/new.dylib"], rename: { $0.hasSuffix("one.dylib") ? long : nil })
        #expect(try MachO.libraries(of: url).map(\.path) == [long, "@rpath/two.dylib", "@executable_path/new.dylib"])
        #expect(try MachO.libraries(of: url).map(\.isOptional) == [false, false, true])
        try MachO.changeLibraries(of: url, rename: { $0 == long ? "/s" : nil })
        #expect(try MachO.libraries(of: url).map(\.path) == ["/s", "@rpath/two.dylib", "@executable_path/new.dylib"])
        #expect(try Data(contentsOf: url).count == before.count)
        #expect(try !MachO(url: url).isEncrypted)
    }

    @Test func addsModsToAnApp() throws {
        let hooks = try Self.zip([
            "CydiaSubstrate.framework/CydiaSubstrate": Fixture.binary(type: 6),
            "CydiaSubstrate.framework/Info.plist": Self.plist(["CFBundleExecutable": "CydiaSubstrate", "CFBundleIdentifier": "ek"]),
        ])
        let source = try Self.zip([
            "__MACOSX/._Tweak.dylib": Data("junk".utf8),
            "Stuff/Tweak.dylib": Fixture.binary(type: 6, libraries: [
                "/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate", "/usr/lib/libhelp.dylib", "/usr/lib/libSystem.B.dylib",
                "@rpath/Extra.framework/Extra", "/Library/Frameworks/Missing.framework/Missing",
            ]),
            "Stuff/Extra.framework/Extra": Fixture.binary(type: 6, libraries: ["@rpath/libsubstrate.dylib", "/var/jb/Library/MobileSubstrate/DynamicLibraries/Tweak.dylib"]),
            "Stuff/Extra.framework/Info.plist": Self.plist(["CFBundleExecutable": "Extra", "CFBundleIdentifier": "extra"]),
            "Stuff/Tweak.bundle/en.lproj/a.strings": Data("a".utf8),
        ])
        let mod = try Mod(importing: source.url, into: source.folder.url.appendingPathComponent("out"), isSystem: { $0 == "/usr/lib/libSystem.B.dylib" })
        #expect(mod.contents.name == "Mod" && mod.contents.usesHooks)
        #expect(Set(mod.contents.items) == [.init(name: "Tweak.dylib", kind: .library), .init(name: "Extra.framework", kind: .framework), .init(name: "Tweak.bundle", kind: .bundle)])
        #expect(mod.contents.needs == ["Missing.framework", "libhelp.dylib"])

        let folder = try TemporaryFolder()
        let identity = try FakeIdentity()
        let signer = try AppSigner(identity: identity, profile: Fixture.profile(for: identity))
        let ipa = try Fixture.app(in: folder)
        func sign(_ name: String, hooks: URL?) throws -> SignedApp {
            try signer.sign(ipa: ipa, in: folder.url.appendingPathComponent(name), mods: [mod], hooks: hooks)
        }
        #expect(throws: SigningError.self) { _ = try sign("none", hooks: nil) }
        let signed = try sign("out", hooks: hooks.url)
        let app = signed.app, frameworks = app.appendingPathComponent("Frameworks")
        #expect(try MachO.libraries(of: app.appendingPathComponent("Demo")).map(\.path).sorted() == ["@executable_path/Frameworks/Extra.framework/Extra", "@executable_path/Frameworks/Tweak.dylib"])
        #expect(try MachO.libraries(of: frameworks.appendingPathComponent("Tweak.dylib")).map(\.path) == [
            "@loader_path/CydiaSubstrate.framework/CydiaSubstrate", "/usr/lib/libhelp.dylib", "/usr/lib/libSystem.B.dylib",
            "@loader_path/Extra.framework/Extra", "/Library/Frameworks/Missing.framework/Missing",
        ])
        #expect(try MachO.libraries(of: frameworks.appendingPathComponent("Extra.framework/Extra")).map(\.path) == [
            "@loader_path/../CydiaSubstrate.framework/CydiaSubstrate", "@loader_path/../Tweak.dylib",
        ])
        #expect(FileManager.default.fileExists(atPath: app.appendingPathComponent("Tweak.bundle/en.lproj/a.strings").path))
        for path in ["Demo", "Frameworks/Tweak.dylib", "Frameworks/Extra.framework/Extra", "Frameworks/CydiaSubstrate.framework/CydiaSubstrate"] {
            try ReadSignature(app.appendingPathComponent(path)).checkPages()
        }
        // The files are remembered by what they hold, so none of that may be out of date.
        let packed = folder.url.appendingPathComponent("again.ipa")
        try StoredPackage(folder: signed.folder, digests: signed.digests).write(to: packed)
        #expect(try ZipReader(url: packed).extract(to: folder.url.appendingPathComponent("again")).count > 10)
    }

    @Test func replacesAnOlderCopyInAnAppThatHasOne() throws {
        let folder = try TemporaryFolder()
        let app = try Fixture.app(in: folder)
        let unpacked = folder.url.appendingPathComponent("old")
        _ = try ZipReader(url: app).extract(to: unpacked)
        try Fixture.binary(libraries: ["@executable_path/Tweak.dylib", "/usr/lib/Tweak.dylib"]).write(to: unpacked.appendingPathComponent("Payload/Demo.app/Demo"))
        let modded = folder.url.appendingPathComponent("old.ipa")
        try StoredPackage(folder: unpacked).write(to: modded)
        try folder.write("Tweak.dylib", Fixture.binary(type: 6))
        let mod = try Mod(importing: folder.url.appendingPathComponent("Tweak.dylib"), into: folder.url.appendingPathComponent("mod"))
        let identity = try FakeIdentity()
        let signed = try AppSigner(identity: identity, profile: Fixture.profile(for: identity)).sign(ipa: modded, in: folder.url.appendingPathComponent("out"), mods: [mod])
        #expect(try MachO.libraries(of: signed.app.appendingPathComponent("Demo")).map(\.path) == ["@executable_path/Frameworks/Tweak.dylib", "/usr/lib/Tweak.dylib"])
    }

    @Test(arguments: ["../../kept", "..", ".", "", "a/b"])
    func refusesNamesThatLeadElsewhere(name: String) throws {
        let folder = try TemporaryFolder(), identity = try FakeIdentity()
        try folder.write("kept", Data("x".utf8))
        try folder.write("mod/a/b", Data("x".utf8))
        let mod = Mod(files: folder.url.appendingPathComponent("mod"), contents: .init(name: "Mod", items: [.init(name: name, kind: .support)]))
        #expect(throws: SigningError.self) {
            try AppSigner(identity: identity, profile: Fixture.profile(for: identity)).sign(ipa: Fixture.app(in: folder), in: folder.url.appendingPathComponent("out"), mods: [mod])
        }
        #expect(FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("kept").path))
    }

    @Test func refusesLinksOutOfAMod() throws {
        let folder = try TemporaryFolder(), files = FileManager.default
        try folder.write("Kit.framework/Versions/A/Kit", Data("x".utf8))
        let kit = folder.url.appendingPathComponent("Kit.framework"), item = Mod.Item(name: "Kit.framework", kind: .framework)
        // The way that frameworks for a Mac are.
        try files.createSymbolicLink(atPath: kit.appendingPathComponent("Versions/Current").path, withDestinationPath: "A")
        try files.createSymbolicLink(atPath: kit.appendingPathComponent("Kit").path, withDestinationPath: "Versions/Current/Kit")
        try item.check(in: folder.url)
        try files.createSymbolicLink(atPath: kit.appendingPathComponent("out").path, withDestinationPath: "../other")
        #expect(throws: SigningError.self) { try item.check(in: folder.url) }
    }

    @Test func refusesWhatIsNotAMod() throws {
        let folder = try TemporaryFolder()
        func add(_ name: String, _ data: Data) throws {
            try folder.write(name, data)
            let out = folder.url.appendingPathComponent("out")
            defer { #expect(!FileManager.default.fileExists(atPath: out.path)) }
            _ = try Mod(importing: folder.url.appendingPathComponent(name), into: out)
        }
        #expect(throws: (any Error).self) { try add("a.dylib", Data("hello, this is text".utf8)) }
        #expect(throws: (any Error).self) { try add("a.txt", Data()) }
        #expect(throws: (any Error).self) { try add("a.deb", Data("!<arch>\n".utf8)) }
        var apple = Fixture.binary(type: 6)
        apple[8] = 2
        #expect(throws: SigningError.self) { try add("e.dylib", apple) }
        let empty = try Self.zip(["readme.txt": Data("a".utf8)])
        #expect(throws: SigningError.self) { try Mod(importing: empty.url, into: folder.url.appendingPathComponent("x")) }
    }

    @Test func findsProblemsBetweenMods() {
        func mod(_ name: String, _ items: [String], needs: [String] = [], apps: [String] = []) -> Mod.Contents {
            .init(name: name, items: items.map { .init(name: $0, kind: .library) }, apps: apps, needs: needs, usesHooks: false)
        }
        #expect(Mod.problems(with: [mod("A", ["a.dylib"], needs: ["b.dylib"], apps: ["app"]), mod("B", ["b.dylib"], apps: ["com.apple.UIKit"])], bundleID: "app").isEmpty)
        #expect(Mod.problems(with: [mod("A", ["a.dylib"], needs: ["b.dylib"], apps: ["other"]), mod("B", ["a.dylib"])], bundleID: "app").count == 3)
    }
}
