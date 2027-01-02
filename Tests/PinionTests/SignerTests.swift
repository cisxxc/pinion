import Foundation
import Testing
@testable import PinionArchive
@testable import PinionInstall
@testable import PinionSigner

/// Signs with nothing, for checking everything around the signature. Real ones are checked by scripts/check-signature.sh.
struct FakeIdentity: SigningIdentity {
    let certificate: Certificate
    let chain: [Certificate]

    init() throws {
        let authority = try LocalAuthority()
        certificate = try Certificate(der: authority.issueServerCertificate().certificate)
        chain = [try Certificate(der: authority.certificate)]
    }

    func signature(for message: Data) throws -> Data { Data(repeating: 7, count: 256) }
}

enum Fixture {
    /// The least that counts as an iPhone binary: a header, a page of code, and room for a signature.
    static func binary(type: UInt32 = 2, codeSize: Int = 0x4000, extra: Int = 100, encrypted: Bool = false, libraries: [String] = [], sdk: UInt32? = nil) -> Data {
        func segment(_ name: String, at offset: Int, size: Int) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: 72)
            bytes.set(UInt32(0x19), at: 0)
            bytes.set(UInt32(72), at: 4)
            bytes.replaceSubrange(8..<(8 + name.utf8.count), with: name.utf8)
            bytes.set(UInt64(offset), at: 40)
            bytes.set(UInt64(size), at: 48)
            return bytes
        }
        var commands = segment("__TEXT", at: 0, size: codeSize) + segment("__LINKEDIT", at: codeSize, size: extra)
        var info = [UInt8](repeating: 0, count: 24)
        info.set(UInt32(0x2C), at: 0)
        info.set(UInt32(24), at: 4)
        info.set(UInt32(encrypted ? 1 : 0), at: 16)
        commands += info
        if let sdk {
            var command = [UInt8](repeating: 0, count: 24)
            for (index, value) in [0x32, 24, 2, 15 << 16, sdk, 0].enumerated() { command.set(UInt32(value), at: index * 4) }
            commands += command
        }
        for library in libraries {
            var command = [UInt8](repeating: 0, count: 24) + Array(library.utf8) + [0]
            command += [UInt8](repeating: 0, count: command.count.rounded(upTo: 8) - command.count)
            for (index, value) in [0x0C, UInt32(command.count), 24, 2].enumerated() { command.set(value, at: index * 4) }
            commands += command
        }
        var header = [UInt8](repeating: 0, count: 32)
        for (index, value) in [0xFEED_FACF, MachO.arm64, 0, type, UInt32(3 + libraries.count + (sdk == nil ? 0 : 1)), UInt32(commands.count)].enumerated() {
            header.set(value, at: index * 4)
        }
        var file = header + commands
        file += (file.count..<(codeSize + extra)).map { UInt8(truncatingIfNeeded: $0 &* 7) }
        // Linkers leave empty space after the commands.
        file.replaceSubrange((32 + commands.count)..<(32 + commands.count + 64), with: [UInt8](repeating: 0, count: 64))
        return Data(file)
    }

    static func profile(for identity: any SigningIdentity, name: String = "Test", entitlements: [String: Any] = [:], expires: Date = .distantFuture) throws -> ProvisioningProfile {
        var allowed: [String: Any] = ["application-identifier": "TEAM.*", "get-task-allow": true, "keychain-access-groups": ["TEAM.*"]]
        allowed.merge(entitlements) { $1 }
        let plist = try PropertyListSerialization.data(fromPropertyList: [
            "Name": name, "TeamIdentifier": ["TEAM"], "ExpirationDate": expires, "ProvisionedDevices": ["1"],
            "DeveloperCertificates": [identity.certificate.der], "Entitlements": allowed,
        ] as [String: Any], format: .xml, options: 0)
        return try ProvisioningProfile(data: Data([0x30, 0x80]) + plist + Data([0, 0]))
    }

    static func app(in folder: TemporaryFolder, change: (TemporaryFolder) throws -> Void = { _ in }) throws -> URL {
        func info(_ values: [String: Any]) throws -> Data { try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0) }
        try folder.write("Payload/Demo.app/Info.plist", info(["CFBundleIdentifier": "com.demo", "CFBundleExecutable": "Demo", "CFBundleName": "Demo", "UISupportedDevices": ["x"], "CFBundleIcons": ["CFBundlePrimaryIcon": ["CFBundleIconFiles": ["Icon60x60"]]], "MinimumOSVersion": "15.0", "UIDeviceFamily": [1, 2]]))
        try folder.write("Payload/Demo.app/Icon60x60@2x.png", Data("small".utf8))
        try folder.write("Payload/Demo.app/Icon60x60@3x.png", Data("the big one".utf8))
        try folder.write("Payload/Demo.app/en.lproj/InfoPlist.strings", info(["CFBundleDisplayName": "Demo"]))
        try folder.write("Payload/Demo.app/Demo", binary())
        try folder.write("Payload/Demo.app/en.lproj/a.strings", Data("a".utf8))
        try folder.write("Payload/Demo.app/_CodeSignature/CodeResources", Data("old".utf8))
        try folder.write("Payload/Demo.app/Frameworks/Loose.dylib", binary(type: 6))
        try folder.write("Payload/Demo.app/Frameworks/Kit.framework/Info.plist", info(["CFBundleIdentifier": "com.kit", "CFBundleExecutable": "Kit"]))
        try folder.write("Payload/Demo.app/Frameworks/Kit.framework/Kit", binary(type: 6))
        try folder.write("Payload/Demo.app/PlugIns/W.appex/Info.plist", info(["CFBundleIdentifier": "com.demo.widget", "CFBundleExecutable": "W"]))
        try folder.write("Payload/Demo.app/PlugIns/W.appex/W", binary())
        try change(folder)
        let ipa = folder.url.appendingPathComponent("in.ipa")
        let holder = try TemporaryFolder()
        let root = holder.url.appendingPathComponent("root")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: folder.url.appendingPathComponent("Payload"), to: root.appendingPathComponent("Payload"))
        try StoredPackage(folder: root).write(to: ipa)
        return ipa
    }
}

/// Reads a signature back without using any of the code that wrote it.
struct ReadSignature {
    var blobs: [UInt32: [UInt8]] = [:]
    let file: [UInt8]
    let codeLimit: Int

    init(_ url: URL) throws {
        file = Array(try Data(contentsOf: url))
        var offset = 32
        var found: (Int, Int)?
        for _ in 0..<file.u32(16) {
            if file.u32(offset) == 0x1D { found = (Int(file.u32(offset + 8)), Int(file.u32(offset + 12))) }
            offset += Int(file.u32(offset + 4))
        }
        let (start, size) = try #require(found)
        #expect(start + size == file.count)
        codeLimit = start
        #expect(be(start) == 0xFADE_0CC0)
        for index in 0..<Int(be(start + 8)) {
            let position = start + Int(be(start + 16 + index * 8))
            blobs[be(start + 12 + index * 8)] = Array(file[position..<(position + Int(be(position + 4)))])
        }
    }

    func be(_ offset: Int) -> UInt32 { file.u32(offset).byteSwapped }

    var directory: [UInt8] { blobs[0]! }

    func special(_ slot: Int) -> [UInt8] {
        let base = Int(directory.u32(16).byteSwapped) - slot * 32
        return Array(directory[base..<(base + 32)])
    }

    func checkPages() {
        let base = Int(directory.u32(16).byteSwapped)
        let count = Int(directory.u32(28).byteSwapped)
        #expect(count == (codeLimit + 4095) / 4096)
        #expect(directory.count == base + count * 32)
        for page in 0..<count {
            let bytes = file[(page * 4096)..<min((page + 1) * 4096, codeLimit)]
            #expect(Array(directory[(base + page * 32)..<(base + page * 32 + 32)]) == CodeSignature.hash(Data(bytes)))
        }
    }
}

@Suite struct SignerTests {
    @Test func signsEverythingInAnApp() throws {
        let identity = try FakeIdentity()
        let folder = try TemporaryFolder()
        let ipa = try Fixture.app(in: folder)
        let output = try TemporaryFolder()
        let signed = try AppSigner(identity: identity, profile: Fixture.profile(for: identity)).sign(ipa: ipa, in: output.url.appendingPathComponent("o"))
        #expect(signed.bundleID == "com.demo")

        for (path, isApp) in [("", true), ("Frameworks/Kit.framework", false), ("PlugIns/W.appex", true)] {
            let bundle = path.isEmpty ? signed.app : signed.app.appendingPathComponent(path)
            let info = try Data(contentsOf: bundle.appendingPathComponent("Info.plist"))
            let name = try #require(PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any])["CFBundleExecutable"] as! String
            let signature = try ReadSignature(bundle.appendingPathComponent(name))
            signature.checkPages()
            #expect(signature.special(1) == CodeSignature.hash(info))
            #expect(try signature.special(3) == CodeSignature.hash(Data(contentsOf: bundle.appendingPathComponent("_CodeSignature/CodeResources"))))
            #expect((signature.blobs[5] != nil) == isApp)
            if isApp {
                #expect(signature.special(5) == CodeSignature.hash(signature.blobs[5]!))
                #expect(signature.special(7) == CodeSignature.hash(signature.blobs[7]!))
            }
        }
        try ReadSignature(signed.app.appendingPathComponent("Frameworks/Loose.dylib")).checkPages()

        // Every file is sealed, with the hash it has now.
        let seal = try #require(PropertyListSerialization.propertyList(
            from: Data(contentsOf: signed.app.appendingPathComponent("_CodeSignature/CodeResources")), format: nil) as? [String: Any])
        let entries = try #require(seal["files2"] as? [String: [String: Any]])
        #expect(Set(entries.keys) == [
            "embedded.mobileprovision", "en.lproj/a.strings", "en.lproj/InfoPlist.strings", "Icon60x60@2x.png", "Icon60x60@3x.png", "Frameworks/Loose.dylib",
            "Frameworks/Kit.framework/Info.plist", "Frameworks/Kit.framework/Kit", "Frameworks/Kit.framework/_CodeSignature/CodeResources",
            "PlugIns/W.appex/Info.plist", "PlugIns/W.appex/W", "PlugIns/W.appex/_CodeSignature/CodeResources",
        ])
        for (path, entry) in entries {
            #expect(try entry["hash2"] as? Data == Data(CodeSignature.hash(Data(contentsOf: signed.app.appendingPathComponent(path)))))
        }
        #expect(entries["en.lproj/a.strings"]?["optional"] as? Bool == true)

        // What's passed on for the installer has to be true as well.
        for (path, digest) in signed.digests {
            #expect(try digest == FileDigest(contentsOf: signed.folder.appendingPathComponent(path)))
        }
    }

    @Test func renamesExtensionsWithTheApp() throws {
        let identity = try FakeIdentity()
        let folder = try TemporaryFolder()
        let ipa = try Fixture.app(in: folder)
        let output = try TemporaryFolder()
        let signed = try AppSigner(identity: identity, profile: Fixture.profile(for: identity))
            .sign(ipa: ipa, in: output.url.appendingPathComponent("o"), options: .init(bundleID: "org.mine"))
        #expect(signed.bundleID == "org.mine")
        let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: signed.app.appendingPathComponent("PlugIns/W.appex/Info.plist")), format: nil) as? [String: Any]
        #expect(info?["CFBundleIdentifier"] as? String == "org.mine.widget")
        #expect(MachO.entitlements(of: signed.app.appendingPathComponent("PlugIns/W.appex/W"))["application-identifier"] as? String == "TEAM.org.mine.widget")
    }

    @Test func signingTwiceChangesNothingButTheTime() throws {
        let identity = try FakeIdentity()
        let folder = try TemporaryFolder()
        try folder.write("a.dylib", Fixture.binary(type: 6))
        let url = folder.url.appendingPathComponent("a.dylib")
        let signature = CodeSignature(identifier: "a", teamID: "TEAM", identity: identity, date: Date(timeIntervalSince1970: 1_800_000_000))
        try signature.sign(url)
        let first = try Data(contentsOf: url)
        try signature.sign(url)
        #expect(try Data(contentsOf: url) == first)
    }

    @Test func refusesEncryptedApps() throws {
        let identity = try FakeIdentity()
        let folder = try TemporaryFolder()
        try folder.write("a", Fixture.binary(encrypted: true))
        #expect(throws: SigningError.self) {
            try CodeSignature(identifier: "a", teamID: "T", identity: identity, date: Date()).sign(folder.url.appendingPathComponent("a"))
        }
    }

    @Test func keepsOnlyThePhonePartOfUniversalBinaries() throws {
        let phone = Fixture.binary()
        var header: [UInt8] = []
        for value in [0xCAFE_BABE, 2, 0x0100_0007, 3, 0x4000, 16, 14, MachO.arm64, 0, 0x8000, UInt32(phone.count), 14] as [UInt32] { header.appendBE(value) }
        var file = Data(header)
        file.append(Data(count: 0x8000 - file.count))
        file.append(phone)
        let folder = try TemporaryFolder()
        try folder.write("fat", file)
        let url = folder.url.appendingPathComponent("fat")
        #expect(try MachO.thin(url))
        #expect(try Data(contentsOf: url) == phone)
        #expect(try !MachO.thin(url))
    }

    @Test func damagedBinariesAreRefusedNotTrusted() throws {
        let good = Array(Fixture.binary())
        let folder = try TemporaryFolder()
        for offset in stride(from: 16, to: 200, by: 4) {
            var bytes = good
            bytes.set(UInt32.max, at: offset)
            try folder.write("\(offset)", Data(bytes))
            _ = try? MachO(url: folder.url.appendingPathComponent("\(offset)"))
        }
        for length in [0, 7, 31, 40, 100] {
            try folder.write("short", Data(good.prefix(length)))
            #expect(throws: (any Error).self) { try MachO(url: folder.url.appendingPathComponent("short")) }
        }
    }

    @Test func entitlementsAreWhatIsAskedForAndAllowed() throws {
        let identity = try FakeIdentity()
        let profile = try Fixture.profile(for: identity, entitlements: [
            "aps-environment": "development", "com.apple.developer.associated-domains": "*",
            "com.apple.developer.ubiquity-kvstore-identifier": "TEAM.*", "com.apple.security.application-groups": ["group.mine"],
        ])
        let result = profile.entitlements(for: "com.demo", requested: [
            "com.apple.developer.associated-domains": ["applinks:a.com"], "com.apple.developer.healthkit": true,
            "com.apple.developer.ubiquity-kvstore-identifier": "OTHER.com.demo", "com.apple.security.application-groups": ["group.theirs"],
        ])
        #expect(result["aps-environment"] == nil)
        #expect(result["com.apple.developer.healthkit"] == nil)
        #expect(result["com.apple.developer.associated-domains"] as? [String] == ["applinks:a.com"])
        #expect(result["com.apple.developer.ubiquity-kvstore-identifier"] as? String == "TEAM.com.demo")
        #expect(result["com.apple.security.application-groups"] as? [String] == ["group.mine"])
        #expect(result["application-identifier"] as? String == "TEAM.com.demo")
        #expect(result["get-task-allow"] as? Bool == true)
    }

    @Test func knowsWhichAppAProfileIsFor() throws {
        let identity = try FakeIdentity()
        #expect(try Fixture.profile(for: identity).onlyBundleID == nil)
        let single = try Fixture.profile(for: identity, entitlements: ["application-identifier": "TEAM.com.one.app"])
        #expect(single.onlyBundleID == "com.one.app")
        #expect(single.entitlements(for: "com.other", requested: [:])["application-identifier"] as? String == "TEAM.com.one.app")
    }

    @Test func expiredOrMismatchedProfilesAreRefused() throws {
        let identity = try FakeIdentity()
        #expect(throws: SigningError.self) { try AppSigner(identity: identity, profile: Fixture.profile(for: identity, expires: .distantPast)) }
        #expect(throws: SigningError.self) { try AppSigner(identity: identity, profile: Fixture.profile(for: FakeIdentity())) }
    }

    @Test func builtInCertificatesAreApples() throws {
        #expect(AppleCertificates.root.commonName == "Apple Root CA")
        #expect(CodeSignature.hash(AppleCertificates.root.der).prefix(4) == [0xB0, 0xB1, 0x73, 0x0E])
        #expect(AppleCertificates.authorities.allSatisfy { $0.issuer == AppleCertificates.root.subject })
    }

    @Test(arguments: [(0, [2, 1, 0]), (127, [2, 1, 127]), (128, [2, 2, 0, 128]), (-1, [2, 1, 255]), (65536, [2, 3, 1, 0, 0])] as [(Int, [UInt8])])
    func integersAreAsShortAsTheyCanBe(value: Int, expected: [UInt8]) {
        #expect(Der.integer(value) == expected)
    }
}

@Suite struct DetailsTests {
    @Test func readsAnAppWithoutUnpackingIt() throws {
        let folder = try TemporaryFolder()
        var (details, icon) = try AppDetails.read(from: Fixture.app(in: folder))
        #expect(details.traits?.hasGlass == nil)
        #expect(details.contents?.extensions.map(\.path) == ["PlugIns/W.appex"])
        #expect(details.contents?.libraries.map(\.path) == ["Frameworks/Kit.framework", "Frameworks/Loose.dylib"])
        #expect(details.unpackedSize ?? 0 > 0)
        (details.traits, details.contents, details.unpackedSize) = (nil, nil, nil)
        #expect(details == AppDetails(
            name: "Demo", bundleID: "com.demo", version: "1.0", minimumOS: "15.0", families: [1, 2],
            platforms: [], isEncrypted: false, extensionCount: 1, permissions: [], keychainGroups: []
        ))
        #expect(icon == Data("the big one".utf8))
    }

    @Test func readsPartsOfAFileOnAServer() async throws {
        let folder = try TemporaryFolder()
        let ipa = try Fixture.app(in: folder)
        let file = try Data(contentsOf: ipa)
        let remote = try await RemoteApp(size: file.count) { file.subdata(in: $0) }
        #expect(try await remote.icon() == Data("the big one".utf8))
        let details = try await remote.details(), whole = try AppDetails.read(from: ipa).details
        #expect(details.name == whole.name && details.version == whole.version && details.minimumOS == whole.minimumOS)
        #expect(details.contents?.extensions == whole.contents?.extensions)
        // Nothing new in it, though it can't tell everything.
        #expect(AppChanges(from: whole, to: details).isEmpty)
        await #expect(throws: (any Error).self) { try await RemoteApp(size: file.count) { _ in Data() } }
    }

    @Test func noticesTrackers() {
        func app(_ libraries: [String]) -> AppDetails {
            var details = AppDetails(name: "A", bundleID: "a", version: "1", families: [], platforms: [], isEncrypted: false, extensionCount: 0, permissions: [])
            details.contents = AppContents(libraries: libraries.map { .init(path: "Frameworks/\($0)", size: 1, isLoaded: true, looksAdded: false) })
            return details
        }
        let old = app(["AppsFlyerLib.framework"]), new = app(["AppsFlyerLib.framework", "FBSDKCoreKit.framework", "FacebookCore.framework", "Kit.framework"])
        let changes = AppChanges(from: old, to: new)
        #expect(new.contents?.trackers == ["AppsFlyer", "Facebook"] && changes.trackers == ["Facebook"] && changes.needsLook)
        #expect(!AppChanges(from: new, to: old).needsLook)
    }

    @Test func appliesANameAndLeavesOutExtensions() throws {
        let identity = try FakeIdentity()
        let folder = try TemporaryFolder()
        let output = try TemporaryFolder()
        let signed = try AppSigner(identity: identity, profile: Fixture.profile(for: identity)).sign(
            ipa: Fixture.app(in: folder), in: output.url.appendingPathComponent("o"), options: .init(name: "Mine", removesExtensions: true)
        )
        #expect(signed.name == "Mine")
        #expect(!FileManager.default.fileExists(atPath: signed.app.appendingPathComponent("PlugIns").path))
        let strings = try PropertyListSerialization.propertyList(from: Data(contentsOf: signed.app.appendingPathComponent("en.lproj/InfoPlist.strings")), format: nil) as? [String: String]
        #expect(strings == ["CFBundleDisplayName": "Mine"])
        for (path, digest) in signed.digests {
            #expect(try digest == FileDigest(contentsOf: signed.folder.appendingPathComponent(path)))
        }
    }

    private func checks(_ change: (inout AppDetails) -> Void = { _ in }, profile: ProvisioningProfile? = nil, options: SigningOptions = .init(), isPad: Bool = false) -> [SigningCheck.Kind] {
        var app = AppDetails(name: "A", bundleID: "com.a", version: "1", minimumOS: "27.0", families: [1], platforms: ["iPhoneOS"], isEncrypted: false, extensionCount: 0, permissions: [])
        change(&app)
        return SigningCheck.run(app, with: profile, options: options, osVersion: "27.1", isPad: isPad).map(\.kind)
    }

    @Test func findsWhatWouldGoWrong() throws {
        #expect(checks().isEmpty)
        #expect(checks { $0.isEncrypted = true } == [.encrypted])
        #expect(checks { $0.platforms = ["AppleTVOS"] } == [.wrongPlatform])
        #expect(checks { $0.minimumOS = "27.1.1" } == [.needsNewerOS])
        #expect(checks { $0.minimumOS = "27.1" }.isEmpty)
        #expect(checks { $0.minimumOS = "9.0" }.isEmpty)
        #expect(checks { $0.families = [2] } == [.iPadOnly])
        #expect(checks({ $0.families = [2] }, isPad: true).isEmpty)

        let identity = try FakeIdentity()
        #expect(try checks(profile: Fixture.profile(for: identity, expires: .distantPast)) == [.expired])
        #expect(try checks(profile: Fixture.profile(for: identity, expires: Date().addingTimeInterval(86400 * 3))) == [.expiresSoon])
        let single = try Fixture.profile(for: identity, entitlements: ["application-identifier": "TEAM.com.b"])
        #expect(checks(profile: single) == [.otherBundleID])
        #expect(checks(profile: single, options: .init(bundleID: "com.b")).isEmpty)
        #expect(try checks({ $0.permissions = ["aps-environment", "something-else"] }, profile: Fixture.profile(for: identity)) == [.lostPermissions])
        #expect(try checks({ $0.permissions = ["aps-environment"] }, profile: Fixture.profile(for: identity, entitlements: ["aps-environment": "production"])).isEmpty)
    }
}

@Suite struct ReminderTests {
    @Test func remindsBeforeACertificateEnds() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/London"))
        func date(_ month: Int, _ day: Int, _ hour: Int) throws -> Date {
            try #require(calendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour)))
        }
        // The clocks change in between, and it's still ten o'clock.
        let expiry = try date(4, 10, 6)
        #expect(try ExpiryReminder.all(before: expiry, now: date(1, 1, 0), calendar: calendar) == [
            .init(days: 30, date: date(3, 11, 10)), .init(days: 7, date: date(4, 3, 10)), .init(days: 1, date: date(4, 9, 10)),
        ])
        #expect(try ExpiryReminder.all(before: expiry, now: date(4, 3, 11), calendar: calendar).map(\.days) == [1])
        #expect(try ExpiryReminder.all(before: expiry, now: date(5, 1, 0), calendar: calendar).isEmpty)
    }
}

@Suite struct IconTests {
    @Test func givesAnAppAnotherIcon() throws {
        let folder = try TemporaryFolder()
        let identity = try FakeIdentity()
        let signer = try AppSigner(identity: identity, profile: Fixture.profile(for: identity))
        let icon = CustomIcon { Data("icon of \($0)".utf8) }
        let signed = try signer.sign(ipa: Fixture.app(in: folder), in: folder.url.appendingPathComponent("out"), icon: icon)
        let info = try #require(PropertyListSerialization.propertyList(from: Data(contentsOf: signed.app.appendingPathComponent("Info.plist")), format: nil) as? [String: Any])
        let primary = (info["CFBundleIcons"] as? [String: Any])?["CFBundlePrimaryIcon"] as? [String: Any]
        #expect(primary?["CFBundleIconFiles"] as? [String] == ["PinionIcon60x60"] && primary?["CFBundleIconName"] == nil)
        for (name, pixels) in CustomIcon.sizes {
            #expect(try Data(contentsOf: signed.app.appendingPathComponent(name)) == Data("icon of \(pixels)".utf8))
        }
        let seal = try String(contentsOf: signed.app.appendingPathComponent("_CodeSignature/CodeResources"), encoding: .utf8)
        #expect(seal.contains("PinionIcon60x60@3x.png"))
    }
}

@Suite struct ExtraOptionTests {
    private func details(sdk: UInt32?, _ info: [String: Any] = [:]) throws -> AppDetails {
        let folder = try TemporaryFolder()
        let file = folder.url.appendingPathComponent("a")
        try Fixture.binary(sdk: sdk).write(to: file)
        return AppDetails(
            name: "A", bundleID: "com.a", version: "1", minimumOS: "27.2", families: [2], platforms: [], isEncrypted: false, extensionCount: 0,
            permissions: [], traits: AppTraits(info, sdk: try MachO(url: file).sdk)
        )
    }

    @Test func onlyOffersWhatMakesADifference() throws {
        let identity = try FakeIdentity()
        let memory = "com.apple.developer.kernel.increased-memory-limit"
        func offered(_ app: AppDetails, _ entitlements: [String: Any] = [:], isPad: Bool = false) throws -> [ExtraOption] {
            ExtraOption.available(for: app, with: try Fixture.profile(for: identity, entitlements: entitlements), osVersion: "27.1", isPad: isPad, isSmoothScreen: true)
        }
        #expect(try details(sdk: 18 << 16).traits?.hasGlass == false)
        #expect(try details(sdk: 26 << 16 | 2 << 8).traits?.sdk == "26.2")
        #expect(try details(sdk: 26 << 16).traits?.hasGlass == true)
        #expect(try details(sdk: 26 << 16, ["UIDesignRequiresCompatibility": true]).traits?.hasGlass == false)
        let newest = try details(sdk: 27 << 16 | 2 << 8).traits
        #expect(newest?.hasGlass == true && newest?.insistsOnGlass == true)

        #expect(try offered(details(sdk: 26 << 16), [memory: true]) == [.glass, .appearance, .smooth, .game, .files, .memory, .everything, .anyDevice, .anyVersion, .duo, .profile])
        #expect(try offered(details(sdk: 27 << 16), isPad: true) == [.glass, .appearance, .game, .files, .anyVersion, .fullScreen, .profile])
        // Apps from before Pinion read this are read again first.
        var old = try details(sdk: 26 << 16)
        old.traits = nil
        #expect(try offered(old).isEmpty)
    }

    @Test func changesTheApp() throws {
        let folder = try TemporaryFolder()
        let identity = try FakeIdentity()
        let memory = "com.apple.developer.kernel.increased-memory-limit"
        let signer = try AppSigner(identity: identity, profile: Fixture.profile(for: identity, entitlements: [memory: true]))
        var options = SigningOptions()
        (options.usesGlass, options.appearance, options.sharesFiles, options.isSmooth) = (false, "Dark", true, true)
        (options.getsMoreMemory, options.runsOnAnyDevice, options.runsOnAnyVersion) = (true, true, true)
        let signed = try signer.sign(ipa: Fixture.app(in: folder), in: folder.url.appendingPathComponent("out"), options: options)
        func info(_ path: String) throws -> [String: Any] {
            try #require(PropertyListSerialization.propertyList(from: Data(contentsOf: signed.app.appendingPathComponent(path + "Info.plist")), format: nil) as? [String: Any])
        }
        let app = try info("")
        #expect(app["UIDesignRequiresCompatibility"] as? Bool == true && app["UIUserInterfaceStyle"] as? String == "Dark")
        #expect(app["UIFileSharingEnabled"] as? Bool == true && app["CADisableMinimumFrameDurationOnPhone"] as? Bool == true)
        #expect(app["UIDeviceFamily"] as? [Int] == [1, 2])
        #expect(try info("PlugIns/W.appex/")["MinimumOSVersion"] as? String == "15.0")
        #expect(MachO.entitlements(of: signed.app.appendingPathComponent("Demo"))[memory] as? Bool == true)
        #expect(MachO.entitlements(of: signed.app.appendingPathComponent("PlugIns/W.appex/W"))[memory] == nil)
    }

    @Test func changesTheSDK() throws {
        let folder = try TemporaryFolder()
        let file = folder.url.appendingPathComponent("a")
        try Fixture.binary(sdk: 18 << 16 | 1 << 8).write(to: file)
        try MachO.changeSDK(of: file, to: 26 << 16) { $0 >> 16 < 26 }
        #expect(try MachO(url: file).sdk == "26.0")
        try Fixture.binary(sdk: 26 << 16 | 4 << 8).write(to: file)
        try MachO.changeSDK(of: file, to: 26 << 16) { $0 >> 16 < 26 }
        #expect(try MachO(url: file).sdk == "26.4")
        try Fixture.binary(sdk: 27 << 16 | 2 << 8).write(to: file)
        try MachO.changeSDK(of: file, to: 26 << 16) { $0 >> 16 > 26 }
        #expect(try MachO(url: file).sdk == "26.0")
    }

    @Test func readsOptionsFromBefore() throws {
        let options = try JSONDecoder().decode(SigningOptions.self, from: Data(#"{"removesExtensions":true,"name":"A"}"#.utf8))
        #expect(options == SigningOptions(name: "A", removesExtensions: true))
    }
}

@Suite struct InsideTests {
    @Test func seesWhatWasAdded() throws {
        let folder = try TemporaryFolder()
        let ipa = try Fixture.app(in: folder) { app in
            try app.write("Payload/Demo.app/Demo", Fixture.binary(libraries: ["@rpath/Kit.framework/Kit", "/usr/lib/libSystem.B.dylib", "@executable_path/Frameworks/Loose.dylib"]))
        }
        let contents = try #require(AppDetails.read(from: ipa).details.contents)
        #expect(contents.libraries.map(\.isLoaded) == [true, true])
        #expect(contents.libraries.filter(\.looksAdded).map(\.name) == ["Loose.dylib"])
    }

    @Test func leavesPartsOut() throws {
        let folder = try TemporaryFolder()
        let identity = try FakeIdentity()
        let ipa = try Fixture.app(in: folder) { app in
            try app.write("Payload/Demo.app/Demo", Fixture.binary(libraries: ["@rpath/Kit.framework/Kit", "/usr/lib/libSystem.B.dylib", "@executable_path/Frameworks/Loose.dylib"]))
        }
        var options = SigningOptions()
        options.leavesOut = ["Frameworks/Loose.dylib", "PlugIns/W.appex", "Frameworks/Gone.dylib", "../../../etc/a.dylib", "Info.plist"]
        let signed = try AppSigner(identity: identity, profile: Fixture.profile(for: identity)).sign(ipa: ipa, in: folder.url.appendingPathComponent("out"), options: options)
        let files = FileManager.default
        #expect(!files.fileExists(atPath: signed.app.appendingPathComponent("Frameworks/Loose.dylib").path))
        #expect(!files.fileExists(atPath: signed.app.appendingPathComponent("PlugIns/W.appex").path))
        #expect(files.fileExists(atPath: signed.app.appendingPathComponent("Frameworks/Kit.framework/Kit").path))
        // Still in its place, but the app opens without it.
        #expect(try MachO.libraries(of: signed.app.appendingPathComponent("Demo")).map(\.isOptional) == [false, false, true])
    }

    @Test func comparesVersions() {
        func details(_ contents: AppContents, _ permissions: [String] = []) -> AppDetails {
            AppDetails(name: "A", bundleID: "a", version: "1", families: [], platforms: [], isEncrypted: false, extensionCount: 0, permissions: permissions, contents: contents)
        }
        let old = details(.init(libraries: [.init(path: "Frameworks/A.dylib", size: 1, isLoaded: true, looksAdded: true)], privacy: ["NSCalendarsUsageDescription": "x"]))
        let new = details(.init(libraries: [.init(path: "Frameworks/B.dylib", size: 1, isLoaded: true, looksAdded: true)], privacy: ["NSCalendarsFullAccessUsageDescription": "x", "NSCameraUsageDescription": "y", "NSOddThingUsageDescription": "z"]), ["aps-environment"])
        let changes = AppChanges(from: old, to: new)
        // The calendar has two names, and it had that already.
        #expect(changes.privacy == ["Camera", "Odd Thing"] && changes.needsLook)
        #expect(changes.addedLibraries == ["B.dylib"] && changes.removedLibraries == ["A.dylib"] && changes.permissions.count == 1)
        #expect(AppChanges(from: old, to: old).isEmpty)
    }

    @Test func appliesTheRest() throws {
        let folder = try TemporaryFolder()
        let identity = try FakeIdentity()
        let entitlements: [String: Any] = ["aps-environment": "development", "com.apple.developer.associated-domains": "*", ExtraOption.appGroups: ["group.a"]]
        let signer = try AppSigner(identity: identity, profile: Fixture.profile(for: identity, entitlements: entitlements))
        var options = SigningOptions()
        (options.ppqSuffix, options.version, options.isGame, options.refusesLinks) = ("abc123", "9.9", true, true)
        (options.getsEverything, options.leavesOutGroups, options.leavesOutProfile) = (true, true, true)
        let signed = try signer.sign(ipa: Fixture.app(in: folder), in: folder.url.appendingPathComponent("out"), options: options)
        #expect(signed.bundleID == "com.demo.abc123" && signed.version == "9.9")
        #expect(!FileManager.default.fileExists(atPath: signed.app.appendingPathComponent("embedded.mobileprovision").path))
        let inner = try PropertyListSerialization.propertyList(from: Data(contentsOf: signed.app.appendingPathComponent("PlugIns/W.appex/Info.plist")), format: nil) as? [String: Any]
        #expect(inner?["CFBundleIdentifier"] as? String == "com.demo.abc123.widget")
        let given = MachO.entitlements(of: signed.app.appendingPathComponent("Demo"))
        #expect(given["aps-environment"] as? String == "development" && given[ExtraOption.appGroups] == nil && given["com.apple.developer.associated-domains"] == nil)
        #expect(given["application-identifier"] as? String == "TEAM.com.demo.abc123")
        #expect(SigningOptions.newSuffix().range(of: "^[a-z][a-z0-9]{5}$", options: .regularExpression) != nil)
        #expect(SigningOptions(bundleID: "b").bundleID(for: "a") == "b")
    }
}

@Suite struct DefaultsTests {
    @Test func onlyAppliesWhatMakesADifference() {
        var usual = SigningOptions(name: "Never", removesExtensions: true)
        (usual.usesGlass, usual.appearance, usual.isSmooth) = (false, "Dark", true)
        var app = SigningOptions(bundleID: "mine")
        (app.isGame, app.appearance) = (true, "Light")
        let result = app.applying(usual, [.appearance, .smooth, .game], hasExtensions: false)
        // The app's own choices stay where there's no usual one, and names aren't shared between apps.
        #expect(result.appearance == "Dark" && result.isSmooth == true && result.isGame == true && result.bundleID == "mine" && result.name == nil)
        #expect(result.usesGlass == nil && !result.removesExtensions)
        #expect(app.applying(.init(), ExtraOption.allCases, hasExtensions: true) == app)
        #expect(app.applying(usual, [.glass], hasExtensions: true).removesExtensions)
    }
}

@Suite struct ProfileTests {
    @Test func picksTheBestProfile() throws {
        let identity = try FakeIdentity()
        func profile(_ pattern: String, _ expires: Date = .distantFuture) throws -> ProvisioningProfile {
            try Fixture.profile(for: identity, name: pattern, entitlements: ["application-identifier": "TEAM." + pattern], expires: expires)
        }
        let all = try [profile("*"), profile("com.demo.*"), profile("com.demo.widget"), profile("com.old", .distantPast)]
        func best(_ id: String) -> String? { ProvisioningProfile.best(of: all, for: id)?.name }
        #expect(best("com.demo.widget") == "com.demo.widget" && best("com.demo.other") == "com.demo.*" && best("net.else") == "*" && best("com.old") == "*")
        #expect(ProvisioningProfile.best(of: [all[2]], for: "net.else")?.name == "com.demo.widget")
        #expect(ProvisioningProfile.best(of: [all[3]], for: "net.else")?.name == "com.old")

        let folder = try TemporaryFolder()
        let signer = try AppSigner(identity: identity, profile: all[0], others: [all[2]])
        let signed = try signer.sign(ipa: Fixture.app(in: folder), in: folder.url.appendingPathComponent("out"))
        func embedded(_ path: String) throws -> String { try ProvisioningProfile(data: Data(contentsOf: signed.app.appendingPathComponent(path + "embedded.mobileprovision"))).name }
        #expect(try embedded("") == "*" && embedded("PlugIns/W.appex/") == "com.demo.widget")
        // An extension can read what its app keeps in the keychain, and not the other way round.
        #expect(MachO.entitlements(of: signed.app.appendingPathComponent("PlugIns/W.appex/W"))["keychain-access-groups"] as? [String] == ["TEAM.com.demo.widget", "TEAM.com.demo"])
        #expect(MachO.entitlements(of: signed.app.appendingPathComponent("Demo"))["keychain-access-groups"] as? [String] == ["TEAM.com.demo"])
    }

    @Test func knowsWhatABundleNeeds() throws {
        let folder = try TemporaryFolder(), ipa = try Fixture.app(in: folder)
        var options = SigningOptions()
        options.ppqSuffix = "team123"
        let all = try BundleNeeds.all(in: ipa, options: options)
        #expect(all.map(\.id) == ["com.demo.team123", "com.demo.team123.widget"] && all.map(\.name) == ["Demo", "W"])
        options.leavesOut = ["PlugIns/W.appex"]
        #expect(try BundleNeeds.all(in: ipa, options: options).count == 1)
        (options.leavesOut, options.removesExtensions) = (nil, true)
        #expect(try BundleNeeds.all(in: ipa, options: options).count == 1)
    }

    @Test func extensionsShareTheAppsOwnID() throws {
        let needs = [BundleNeeds(id: "a", name: "A", permissions: ["x"]), .init(id: "a.b", name: "B", permissions: ["y", "x"])]
        #expect(BundleNeeds.shared(needs) == [.init(id: "a", name: "A", permissions: ["x", "y"])])

        let identity = try FakeIdentity(), folder = try TemporaryFolder()
        func signed(_ days: Double, _ name: String) throws -> URL {
            let now = Date()
            let plist = try PropertyListSerialization.data(fromPropertyList: [
                "TeamIdentifier": ["TEAM"], "CreationDate": now, "ExpirationDate": now + days * 86400, "DeveloperCertificates": [identity.certificate.der],
                "Entitlements": ["application-identifier": "TEAM.com.demo", "get-task-allow": true, "keychain-access-groups": ["TEAM.*"]] as [String: Any],
            ] as [String: Any], format: .xml, options: 0)
            return try AppSigner(identity: identity, profile: ProvisioningProfile(data: plist)).sign(ipa: Fixture.app(in: folder), in: folder.url.appendingPathComponent(name)).app
        }
        let free = try signed(7, "free")
        #expect(FileManager.default.fileExists(atPath: free.appendingPathComponent("PlugIns/W.appex/embedded.mobileprovision").path))
        let entitlements = MachO.entitlements(of: free.appendingPathComponent("PlugIns/W.appex/W"))
        #expect(entitlements["application-identifier"] as? String == "TEAM.com.demo" && entitlements["keychain-access-groups"] as? [String] == ["TEAM.com.demo"])
        #expect(try !FileManager.default.fileExists(atPath: signed(365, "paid").appendingPathComponent("PlugIns/W.appex/embedded.mobileprovision").path))
    }

    @Test func takesOutWhatIsPrivate() {
        let clean = Redaction(["robin": "<name>", "Robin's iPhone": "<iPhone>", "ab": "no"])
        #expect(clean("Robin's iPhone, robin, r.b+c@example.co.uk, 00008140-001A2B3C4D5E6F70, ab") == "<iPhone>, <name>, <email>, <device>, ab")
        #expect(clean("com.demo.app 1.2.3 \(String(repeating: "Ab1/", count: 30))==") == "com.demo.app 1.2.3 <data>")
    }

    @Test func knowsFreeProfiles() throws {
        func profile(_ days: Double) throws -> ProvisioningProfile {
            let created = Date(timeIntervalSince1970: 1_800_000_000)
            let plist = try PropertyListSerialization.data(fromPropertyList: [
                "TeamIdentifier": ["TEAM"], "CreationDate": created, "ExpirationDate": created + days * 86400, "Entitlements": [String: Any](),
            ] as [String: Any], format: .xml, options: 0)
            return try ProvisioningProfile(data: plist)
        }
        #expect(try profile(7).isFree && !profile(365).isFree)
        let now = Date(), days = ExpiryReminder.all(before: now + 7 * 86400, isShort: true, now: now).map(\.days)
        #expect(days == [2, 1])
    }

    @Test func keepsSharedKeychainGroups() throws {
        let profile = try Fixture.profile(for: FakeIdentity())
        let requested: [String: Any] = ["keychain-access-groups": ["ABCDE12345.com.shared", "com.other", "*", "$(AppIdentifierPrefix)com.no", "ABCDE12345.com.demo"]]
        #expect(profile.entitlements(for: "com.demo", requested: requested)["keychain-access-groups"] as? [String] == ["TEAM.com.demo", "TEAM.com.shared", "TEAM.com.other"])
    }

    @Test func keepsOtherAppsOutOfItsOwnKeychain() throws {
        let profile = try Fixture.profile(for: FakeIdentity())
        let requested: [String: Any] = ["keychain-access-groups": ["ABCDE12345.org.signer", "org.signer", "ABCDE12345.ORG.Signer", "ABCDE12345.com.shared"]]
        func groups(_ bundleID: String, host: String? = nil, own: String?) -> [String]? {
            profile.entitlements(for: bundleID, requested: requested, host: host, keeping: own)["keychain-access-groups"] as? [String]
        }
        #expect(groups("com.demo", own: "org.signer") == ["TEAM.com.demo", "TEAM.com.shared"])
        #expect(groups("com.demo.widget", host: "com.demo", own: "org.signer") == ["TEAM.com.demo.widget", "TEAM.com.demo", "TEAM.com.shared"])
        // Its own extensions still do, when it's the one that's being signed.
        #expect(groups("org.signer.share", host: "org.signer", own: nil)?.contains("TEAM.org.signer") == true)
    }

    @Test func keepsAppsOutOfEachOthersLogins() throws {
        let profile = try Fixture.profile(for: FakeIdentity())
        let requested: [String: Any] = ["keychain-access-groups": ["ABCDE12345.com.Video", "com.sso", "ABCDE12345.com.demo.shared"]]
        func groups(_ bundleID: String, host: String? = nil, _ apart: Set<String>) -> [String]? {
            profile.entitlements(for: bundleID, requested: requested, host: host, apart: apart)["keychain-access-groups"] as? [String]
        }
        #expect(groups("com.demo", ["com.video", "com.sso"]) == ["TEAM.com.demo", "TEAM.com.demo.shared"])
        #expect(groups("com.demo", ["com.video"]) == ["TEAM.com.demo", "TEAM.com.sso", "TEAM.com.demo.shared"])
        // An app always has its own, and its extensions have that as well.
        #expect(groups("com.demo.widget", host: "com.demo", ["com.demo", "com.demo.widget", "com.video", "com.sso"]) == ["TEAM.com.demo.widget", "TEAM.com.demo", "TEAM.com.demo.shared"])
    }

    @Test func readsKeychainGroups() {
        #expect(ProvisioningProfile.plainGroup("ABCDE12345.com.shared") == "com.shared")
        #expect(ProvisioningProfile.plainGroup("com.shared") == "com.shared")
        for group in ["", "*", "ABCDE12345.*", "$(AppIdentifierPrefix)com.a", "ABCDE12345."] { #expect(ProvisioningProfile.plainGroup(group) == nil) }
    }

    @Test func neverSharesLoginsThroughAPreset() {
        var options = SigningOptions(name: "Mine"), preset = SigningPreset(name: "Games", options: options)
        options.sharesLogins = true
        #expect(options.shareable.sharesLogins == nil && SigningPreset(name: "A", options: options).options.sharesLogins == nil)
        #expect(options.using(preset, ExtraOption.allCases, hasExtensions: false).sharesLogins == true)
        preset.options.sharesLogins = true
        #expect(SigningOptions().using(preset, ExtraOption.allCases, hasExtensions: false).sharesLogins == nil)
    }

    @Test func refusesToSignAnythingElseAsItself() throws {
        let folder = try TemporaryFolder(), identity = try FakeIdentity()
        let ipa = try Fixture.app(in: folder), profile = try Fixture.profile(for: identity)
        func sign(_ name: String, own: String?, _ change: (inout SigningOptions) -> Void = { _ in }) throws {
            var options = SigningOptions()
            change(&options)
            _ = try AppSigner(identity: identity, profile: profile, keeping: own).sign(ipa: ipa, in: folder.url.appendingPathComponent(name), options: options)
        }
        try sign("other", own: "org.signer")
        try sign("itself", own: nil)
        #expect(throws: SigningError.self) { try sign("same", own: "com.demo") }
        #expect(throws: SigningError.self) { try sign("capitals", own: "COM.demo") }
        #expect(throws: SigningError.self) { try sign("renamed", own: "org.signer") { $0.bundleID = "org.signer" } }
        // What's added for a free account can make it the same.
        #expect(throws: SigningError.self) { try sign("suffix", own: "com.demo.team") { $0.ppqSuffix = "team" } }
        #expect(throws: SigningError.self) { try sign("extension", own: "com.demo.widget") }
    }

    @Test func survivesImpossibleSizesInABinary() throws {
        let folder = try TemporaryFolder()
        // A section that says it's as long as a number can be.
        var section = [UInt8](repeating: 0, count: 152)
        section.set(UInt32(0x19), at: 0)
        section.set(UInt32(152), at: 4)
        section.set(UInt32(1), at: 64)
        section.replaceSubrange(72..<84, with: "__info_plist".utf8)
        section.set(UInt64.max, at: 72 + 40)
        section.set(UInt32(0x1000), at: 72 + 48)
        // A signature that starts before the segment it's in.
        var signature = [UInt8](repeating: 0, count: 16)
        signature.set(UInt32(0x1D), at: 0)
        signature.set(UInt32(16), at: 4)
        signature.set(UInt32(0x100), at: 8)
        for (name, command) in [("section", section), ("signature", signature)] {
            var file = Array(Fixture.binary())
            let end = 32 + Int(file.u32(20))
            file.replaceSubrange(end..<(end + command.count), with: command)
            file.set(file.u32(16) + 1, at: 16)
            file.set(file.u32(20) + UInt32(command.count), at: 20)
            try folder.write(name, Data(file))
        }
        #expect(try MachO(url: folder.url.appendingPathComponent("section")).embeddedInfo == nil)
        #expect(throws: SigningError.self) { try MachO(url: folder.url.appendingPathComponent("signature")) }
    }

    @Test func refusesAnExecutableOutsideTheApp() throws {
        let folder = try TemporaryFolder(), identity = try FakeIdentity()
        let ipa = try Fixture.app(in: folder) {
            try $0.write("Payload/Demo.app/Info.plist", PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.demo", "CFBundleExecutable": "../../Demo"], format: .xml, options: 0))
        }
        #expect(throws: SigningError.self) { try AppSigner(identity: identity, profile: Fixture.profile(for: identity)).sign(ipa: ipa, in: folder.url.appendingPathComponent("out")) }
    }

    @Test func presetsReplaceEverythingButTheAppsOwn() {
        var app = SigningOptions(bundleID: "mine", removesExtensions: true)
        (app.isGame, app.ppqSuffix, app.leavesOut) = (true, "abc123", ["a"])
        var usual = SigningOptions(name: "No")
        (usual.isSmooth, usual.ppqSuffix) = (true, "zzz")
        let preset = SigningPreset(name: "Games", options: usual)
        let result = app.using(preset, ExtraOption.allCases, hasExtensions: true)
        #expect(result.bundleID == "mine" && result.name == nil && result.ppqSuffix == "abc123" && result.leavesOut == ["a"])
        #expect(result.isSmooth == true && result.isGame == nil && !result.removesExtensions)
    }
}
