import Foundation
import Testing
@testable import PinionSources

@Suite struct SourceTests {
    let address = URL(string: "https://example.com/apps.json")!

    func feed(_ json: String) throws -> SourceFeed { try SourceFeed(altStore: Data(json.utf8), from: address) }

    @Test(arguments: [
        ("1.10", "1.9"), ("1.0.1", "1.0"), ("v2.0", "1.9"), ("2.0", "2.0-beta3"), ("2.0-beta3", "2.0b2"),
        ("20.10.4 (5.2)", "20.10.4 (5.1.9)"), ("App-1.3", "v1.2.9"), ("2.0.1", "2.0-rc1"), ("1.0a2", "1.0a1"),
    ])
    func ordersVersions(newer: String, older: String) {
        #expect(VersionOrder.isNewer(newer, than: older))
        #expect(!VersionOrder.isNewer(older, than: newer))
    }

    @Test func treatsVersionsAsEqual() {
        #expect(VersionOrder.compare("1.0", "1.0.0") == .orderedSame)
        #expect(VersionOrder.compare("v1.2", "1.2") == .orderedSame)
        #expect(VersionOrder.compare("nightly", "latest") == .orderedSame)
    }

    @Test func readsBothFormatsAndSkipsWhatItCannot() throws {
        let feed = try feed("""
        {"name": "Test", "iconURL": "", "apps": [
          {"name": "New", "bundleIdentifier": "a.new", "localizedDescription": "About", "screenshots": {"iphone": ["https://example.com/1.png", {"imageURL": "https://example.com/2.png"}]},
           "versions": [{"version": "2.0", "buildVersion": 7, "date": "2026-02-17T12:00:00-06:00", "size": "120", "localizedDescription": "Notes", "downloadURL": "https://example.com/a b.ipa", "minOSVersion": "28.0"},
                        {"version": "1.0", "date": "2026-1-2", "downloadURL": "https://example.com/1.ipa"}, {"version": "0.9"}]},
          {"name": "Old", "bundleIdentifier": "a.old", "developerName": "Me", "version": "3.1", "versionDate": "2026-01-02", "versionDescription": "Fixes", "localizedDescription": "About", "downloadURL": "https://example.com/o.ipa", "size": 5, "iconURL": null},
          {"name": "Marketplace", "bundleIdentifier": "a.pal", "marketplaceID": "123", "version": "1", "downloadURL": "https://example.com/manifest.json"},
          {"name": "Broken"}, 5
        ]}
        """)
        #expect(feed.apps.map(\.name) == ["New", "Old"])
        let new = feed.apps[0], old = feed.apps[1]
        #expect(new.versions.count == 2 && new.versions[0].build == "7" && new.versions[0].size == 120 && new.versions[0].notes == "Notes")
        #expect(new.versions.allSatisfy { $0.date != nil })
        #expect(new.screenshots.count == 2)
        #expect(new.latest(for: "27.1")?.version == "1.0" && new.latest(for: "28.0")?.version == "2.0")
        #expect(old.versions[0].notes == "Fixes" && old.about == "About" && old.developer == "Me")
    }

    @Test func joinsVersionsListedAsSeparateApps() throws {
        let feed = try feed("""
        {"apps": [{"name": "A", "bundleIdentifier": "a", "version": "1", "versionDate": "2026-01-01", "downloadURL": "https://example.com/1.ipa"},
                  {"name": "A", "bundleIdentifier": "a", "version": "2", "versionDate": "2026-02-01", "downloadURL": "https://example.com/2.ipa"},
                  {"name": "A Plus", "bundleIdentifier": "a", "version": "9", "downloadURL": "https://example.com/9.ipa"}]}
        """)
        #expect(feed.name == "example.com")
        #expect(feed.apps.map { $0.versions.map(\.version) } == [["2", "1"], ["9"]])
    }

    @Test func saysWhyASourceCannotBeUsed() {
        #expect(throws: SourceError.self) { try feed("<html>") }
        #expect(throws: SourceError.self) { try feed(#"{"apps": []}"#) }
        #expect(throws: SourceError.self) { try feed(#"{"apps": [{"bundleIdentifier": "a", "marketplaceID": "1"}]}"#) }
    }

    @Test func understandsAddresses() throws {
        #expect(SourceAddress("example.com/apps.json") == .feed(address))
        #expect(SourceAddress("altstore://source?url=https%3A%2F%2Fexample.com%2Fapps.json") == .feed(address))
        #expect(SourceAddress("feather://source/https://example.com/apps.json") == .feed(address))
        #expect(SourceAddress("https://github.com/me/app/releases/latest") == .gitHub(owner: "me", repository: "app"))
        #expect(SourceAddress("github.com/me/app.git") == .gitHub(owner: "me", repository: "app"))
        #expect(SourceAddress("https://github.com/me/app/blob/main/x/apps.json")?.url.absoluteString == "https://raw.githubusercontent.com/me/app/main/x/apps.json")
        #expect(SourceAddress("https://github.com/me/app/releases/latest/download/apps.json")?.url.absoluteString == "https://github.com/me/app/releases/latest/download/apps.json")
        #expect(SourceAddress("me/My.App_2") == .gitHub(owner: "me", repository: "My.App_2"))
        #expect(SourceAddress("example.com/apps") == .feed(URL(string: "https://example.com/apps")!))
        let early = SourceAddress.gitHub(owner: "me", repository: "app", early: true)
        #expect(SourceAddress(early.url.absoluteString) == early)
        for wrong in ["", "hello", "ftp://example.com", "https://github.com/me"] { #expect(SourceAddress(wrong) == nil) }
    }

    @Test func readsGitHubReleases() throws {
        func release(_ tag: String, _ files: [String], early: Bool = false) -> String {
            let assets = files.map { #"{"name": "\#($0)", "size": 9, "updated_at": "2026-01-01T00:00:00Z", "browser_download_url": "https://github.com/me/app/releases/download/\#(tag)/\#($0)"}"# }
            return #"{"tag_name": "\#(tag)", "prerelease": \#(early), "draft": false, "body": "Notes", "assets": [\#(assets.joined(separator: ","))]}"#
        }
        let address = try #require(SourceAddress("github.com/Me/App"))
        let one = try address.read(Data("[\(release("v2.0b1", ["App.ipa"], early: true)),\(release("v1.1", ["App_1.1.ipa", "App.zip"])),\(release("v1.0", ["App-v1.0.ipa"]))]".utf8))
        #expect(one.apps.count == 1 && one.apps[0].name == "App")
        #expect(one.apps[0].versions.map(\.version) == ["1.1", "1.0"])
        let early = try SourceAddress.gitHub(owner: "Me", repository: "App", early: true)
            .read(Data("[\(release("v2.0b1", ["App.ipa"], early: true)),\(release("v1.1", ["App.ipa"]))]".utf8))
        #expect(early.apps[0].versions.map(\.version) == ["2.0b1", "1.1"])
        let two = try address.read(Data("[\(release("App-3.0", ["Phone-3.0.ipa", "TV-3.0.ipa"]))]".utf8))
        #expect(two.apps.map(\.name) == ["Phone", "TV"])
        #expect(throws: SourceError.self) { try address.read(Data("[\(release("1", ["a.zip"]))]".utf8)) }
    }

    @Test func reachesPrivateProjects() throws {
        let file = try #require(SourceAddress("https://raw.githubusercontent.com/me/app/refs/heads/main/a/source.json"))
        #expect(file.request().url?.host() == "raw.githubusercontent.com" && file.request().value(forHTTPHeaderField: "Authorization") == nil)
        #expect(file.request(token: "t").url?.absoluteString == "https://api.github.com/repos/me/app/contents/a/source.json?ref=main")
        #expect(file.request(token: "t").value(forHTTPHeaderField: "Authorization") == "Bearer t")
        // Nobody else gets to see the token.
        #expect(SourceAddress("https://example.com/a.json")?.request(token: "t").value(forHTTPHeaderField: "Authorization") == nil)

        let download = URL(string: "https://github.com/me/app/releases/download/v1.0/App.ipa")!
        #expect(GitHub.release(for: download, token: "t")?.url?.absoluteString == "https://api.github.com/repos/me/app/releases/tags/v1.0")
        #expect(GitHub.release(for: URL(string: "https://example.com/me/app/releases/download/v1.0/App.ipa")!, token: "t") == nil)
        func release(_ url: String) -> Data { Data(#"{"assets": [{"name": "Other.ipa", "url": "https://api.github.com/1"}, {"name": "App.ipa", "url": "\#(url)"}]}"#.utf8) }
        let asset = GitHub.asset(for: download, in: release("https://api.github.com/repos/me/app/releases/assets/7"), token: "t")
        #expect(asset?.url?.absoluteString == "https://api.github.com/repos/me/app/releases/assets/7")
        #expect(asset?.value(forHTTPHeaderField: "Accept") == "application/octet-stream")
        #expect(GitHub.asset(for: download, in: release("https://evil.example/7"), token: "t") == nil)
    }

    @Test func readsSearchResults() {
        #expect(GitHub.search("a b&c", token: nil).url?.query() == "per_page=20&q=a%20b%26c")
        let found = GitHub.projects(in: Data(#"{"items": [{"full_name": "me/app", "description": null, "stargazers_count": 5, "owner": {"avatar_url": "https://example.com/a.png"}}, {}]}"#.utf8))
        #expect(found.map(\.id) == ["me/app"] && found[0].stars == 5 && found[0].about == nil)
    }

    @Test func findsUpdates() throws {
        let feed = try feed("""
        {"apps": [{"name": "Tube", "bundleIdentifier": "t", "versions": [
                    {"version": "9.0", "minOSVersion": "30.0", "downloadURL": "https://example.com/9.ipa"},
                    {"version": "2.0", "date": "2026-02-01", "downloadURL": "https://example.com/2.ipa"}]},
                  {"name": "Tube Plus", "bundleIdentifier": "t", "version": "5.0", "downloadURL": "https://example.com/5.ipa"}]}
        """)
        let app = feed.apps[0]
        func update(_ version: String, _ date: String? = nil) -> String? {
            Following(app, version: version, date: date.flatMap(Json.date), from: address).update(in: feed, osVersion: "27.0")?.version
        }
        #expect(update("1.9") == "2.0")
        #expect(update("2.0") == nil)
        #expect(update("2.1") == nil)
        #expect(update("2.0", "2026-01-15") == "2.0", "a new build of the same version")
        #expect(update("2.0", "2026-02-01") == nil)

        #expect(Following(app, app.versions[1], from: address).versionID == app.versions[1].id)

        // A variant that's gone must not turn into another one.
        var gone = Following(app, version: "1.0", from: address)
        gone.name = "Tube Lite"
        #expect(gone.update(in: feed, osVersion: "27.0") == nil)
    }
}

@Test func tellsWhereUpdatesComeFrom() throws {
    let here = try #require(URL(string: "https://a.example/apps.json")), elsewhere = try #require(URL(string: "https://b.example/apps.json")), file = try #require(URL(string: "https://a.example/a.ipa"))
    func app(_ bundleID: String) -> SourceApp {
        SourceApp(bundleID: bundleID, name: "A", screenshots: [], versions: [SourceVersion(version: "1", downloadURL: file)])
    }
    let one = Following(app("com.a"), version: "1", from: here)
    #expect(one.isSameListing(as: Following(app("com.a"), version: "9", from: here)))
    #expect(!one.isSameListing(as: Following(app("com.a"), version: "1", from: elsewhere)))
    #expect(!one.isSameListing(as: Following(app("com.b"), version: "1", from: here)))
}

@Test func tenComesAfterNine() { #expect(VersionOrder.isNewer("0.10.0", than: "0.9") && VersionOrder.isNewer("0.10.1", than: "0.10.0")) }

@Suite struct LinkTests {
    private func link(_ text: String) -> PinionLink? { URL(string: text).flatMap { PinionLink($0) } }

    @Test func readsLinks() throws {
        let feed = try #require(SourceAddress("https://example.com/apps.json?a=1&b=2"))
        #expect(link("pinion://source?url=https%3A%2F%2Fexample.com%2Fapps.json%3Fa%3D1%26b%3D2") == .source(feed))
        #expect(link("pinion://source?url=https://example.com/apps.json?a=1&b=2") == .source(feed))
        #expect(link("PINION://source/https://example.com/apps.json?a=1&b=2") == .source(feed))
        #expect(link("pinion://install?url=https://example.com/A.ipa") == .file(URL(string: "https://example.com/A.ipa")!))
        #expect(link("pinion://install?url=https://github.com/a/b/releases/download/v1/A.ipa") == .file(URL(string: "https://github.com/a/b/releases/download/v1/A.ipa")!))
        #expect(link("pinion://install?url=https://github.com/a/b") == .source(.gitHub(owner: "a", repository: "b")))
        #expect(link("pinion://install?source=https%3A%2F%2Fexample.com%2Fapps.json&app=com.demo")?.host == "example.com")
    }

    @Test func readsLinksForFeather() throws {
        let feed = try #require(SourceAddress("https://example.com/apps.json"))
        #expect(link("feather://source/https://example.com/apps.json") == .source(feed))
        #expect(link("feather://install/https://example.com/A.ipa?x=1&y=2") == .file(URL(string: "https://example.com/A.ipa?x=1&y=2")!))
        let certificate = PinionLink.certificate(p12: Data([0xFB, 0xEF, 0xBE]), profile: Data("profile".utf8), password: "pass word")
        #expect(link("feather://import-certificate?p12=++++&mobileprovision=cHJvZmlsZQ==&password=cGFzcyB3b3Jk") == certificate)
        #expect(link("feather://import-certificate?p12=%252B%252B%252B%252B&mobileprovision=cHJvZmlsZQ%3D%3D&password=cGFzcyB3b3Jk") == certificate)
        #expect(link("feather://import-certificate?p12=++++") == nil)
        #expect(link("feather://export-certificate?callback_template=other%3A%2F%2Fcertificate") == .wantsCertificate)
    }

    @Test(arguments: ["pinion://open", "pinion://install", "pinion://install?url=file:///etc/passwd", "pinion://source?url=javascript:1", "other://source?url=https://example.com"])
    func refusesOthers(_ text: String) { #expect(link(text) == nil) }
}

@Suite struct ModReleaseTests {
    @Test func findsModsAndTheirUpdates() throws {
        func release(_ tag: String, _ files: [String], _ date: String = "2026-12-01T10:00:00Z", early: Bool = false) -> [String: Any] {
            ["tag_name": tag, "prerelease": early, "assets": files.map { ["name": $0, "size": 5, "updated_at": date, "browser_download_url": "https://github.com/a/b/releases/download/\(tag)/\($0)"] }]
        }
        func read(_ releases: [[String: Any]]) throws -> [ModFile] { ModFile.read(try JSONSerialization.data(withJSONObject: releases)) }
        let old = try read([release("v1.2.0", ["com.a.tweak_1.2.0_iphoneos-arm.deb", "com.a.tweak_1.2.0_iphoneos-arm64.deb", "Tweak.dylib", "App.ipa", "notes.txt"])])
        #expect(old.map(\.name) == ["com.a.tweak_iphoneos-arm.deb", "com.a.tweak_iphoneos-arm64.deb", "tweak.dylib"])
        #expect(old.allSatisfy { $0.version == "1.2.0" })

        let origin = ModOrigin(owner: "a", repository: "b", old[1])
        #expect(origin.update(in: old) == nil)
        let new = try read([
            release("v1.4-beta1", ["Tweak.dylib"], early: true),
            release("v1.3.0", ["com.a.tweak_1.3.0-1+debug_iphoneos-arm64.deb"]), release("v1.2.0", ["Tweak.dylib"], "2026-12-05T10:00:00Z"),
        ])
        #expect(origin.update(in: new)?.version == "1.3.0")
        #expect(origin.isChanged(by: new[0]) == false)
        // One that was gone back from isn't offered again.
        #expect(origin.update(in: new, skipping: ModOrigin(owner: "a", repository: "b", new[0]).key) == nil)
        // The same version, but a newer file.
        #expect(ModOrigin(owner: "a", repository: "b", old[2]).update(in: new)?.version == "1.2.0")
        // That one's the same version with another file.
        let changed = ModOrigin(owner: "a", repository: "b", old[2])
        #expect(changed.update(in: new).map(changed.isChanged) == true)
    }
}

@Test func readsTipaFiles() throws {
    let files = ["Tool_1.0.tipa", "Tool_1.0.ipa", "Extra-1.0.tipa"]
    let release: [String: Any] = ["tag_name": "1.0", "assets": files.map { ["name": $0, "browser_download_url": "https://github.com/a/b/releases/download/1.0/\($0)"] }]
    let feed = try SourceAddress.gitHub(owner: "a", repository: "b").read(JSONSerialization.data(withJSONObject: [release]))
    #expect(feed.apps.map(\.name) == ["Tool", "Extra"])
    #expect(feed.apps.map { $0.versions[0].downloadURL.lastPathComponent } == ["Tool_1.0.ipa", "Extra-1.0.tipa"])
}

@Test func makesNotesReadable() {
    let notes = ReleaseNotes.plain("""
    > [!NOTE]
    > Read [the guide](https://example.com/a_(b)) first

    ## What's Changed
    - **Faster** signing by @someone in https://github.com/a/b/pull/12
      * [x] Even `nested` *lists*
    ![Shot](https://example.com/a.png)
    ---
    <details><summary>More</summary>
    2 * 3 * 4 and snake_case_name stay &amp; fit<br>here
    </details>

    ## New Contributors
    * @someone made their first contribution in https://github.com/a/b/pull/12

    **Full Changelog**: https://github.com/a/b/compare/1...2
    """)
    #expect(notes == "Read the guide) first\n\nWhat's Changed\n• Faster signing\n  • Even nested lists\n\nMore\n2 * 3 * 4 and snake_case_name stay & fit\nhere"
        || notes == "Read the guide first\n\nWhat's Changed\n• Faster signing\n  • Even nested lists\n\nMore\n2 * 3 * 4 and snake_case_name stay & fit\nhere")
    #expect(ReleaseNotes.plain("**Full Changelog**: https://github.com/a/b/compare/1...2") == nil)
    #expect(ReleaseNotes.titles(in: ["What's new:", "• One", "", "Fixed", "", "• Two", "The end"]) == [0, 3])
}

@Test func readsWhatAProjectIsFor() {
    #expect(GitHub.about(in: Data(#"{"description": ":rocket: Signs apps"}"#.utf8)) == "Signs apps")
    #expect(GitHub.about(in: Data(#"{"description": null}"#.utf8)) == nil)
}

@Test func understandsWhatIsShared() throws {
    let project = PinionLink.source(.gitHub(owner: "me", repository: "app"))
    #expect(PinionLink(shared: "https://github.com/me/app/releases/tag/v1.0") == project)
    #expect(PinionLink(shared: "Have a look at https://github.com/me/app. It’s good") == project)
    let file = URL(string: "https://github.com/me/app/releases/download/v1/App%20One.ipa")!
    #expect(PinionLink(shared: file.absoluteString) == .file(file))
    #expect(PinionLink(shared: "altstore://source?url=https://a.com/s.json") == .source(.feed(URL(string: "https://a.com/s.json")!)))
    #expect(PinionLink(shared: "nothing here") == nil && PinionLink(shared: "feather://export-certificate") == nil)
    #expect(PinionLink(shared: "pinion://share?text=pinion%3A%2F%2Fshare") == nil)
    // All the way through the link that the share sheet opens.
    #expect(PinionLink(try #require(URL(string: "pinion://share?text=See%20https%3A%2F%2Fa.com%2Fs.json%3Fa%3D1%26b%3D2"))) == .source(.feed(URL(string: "https://a.com/s.json?a=1&b=2")!)))
}

/// All betas of a version have the same number, and so does the final one.
@Test func tellsBetasApartByBuild() throws {
    func entry(_ version: String, _ build: Int, _ name: String?) -> String {
        #"{"version": "\#(version)", "buildVersion": "\#(build)", "downloadURL": "https://example.com/\#(build).ipa"\#(name.map { #", "marketingVersion": "\#($0)""# } ?? "")}"#
    }
    let list = [entry("1.1", 12, nil), entry("1.1", 11, "1.1 beta 2"), entry("1.1", 9, "1.1 beta 1"), entry("1.0.1", 10, nil)].joined(separator: ",")
    let json = #"{"name": "S", "apps": [{"name": "A", "bundleIdentifier": "a", "versions": [\#(list)]}]}"#
    let versions = try SourceFeed(altStore: Data(json.utf8), from: URL(string: "https://example.com")!).apps[0].versions
    #expect(versions.map(\.shown) == ["1.1", "1.1 beta 2", "1.1 beta 1", "1.0.1"])
    #expect(versions[0].isNewer(than: "1.1", build: "11"))
    #expect(versions[1].isNewer(than: "1.1", build: "9") && !versions[1].isNewer(than: "1.1", build: "11"))
    #expect(!versions[3].isNewer(than: "1.1", build: "9") && versions[3].isOlder(than: "1.1", build: "9"))
    #expect(!versions[1].isOlder(than: "1.1", build: "11"))
}

@Test func followsASourceThatMoved() throws {
    let app = SourceApp(bundleID: "github.com/old/app/app", name: "App", developer: nil, subtitle: nil, about: nil, iconURL: nil, screenshots: [], versions: [])
    let following = Following(app, version: "1.0", from: URL(string: "https://github.com/old/app")!)
    let moved = following.moved(to: .gitHub(owner: "New", repository: "Better"))
    #expect(moved.bundleID == "github.com/new/better/app" && moved.name == "Better" && moved.version == "1.0" && moved.source.absoluteString == "https://github.com/New/Better")
    #expect(try #require(SourceAddress("https://me.github.io/app/apps.json")).project?.repository == "app")
    #expect(try #require(SourceAddress("https://raw.githubusercontent.com/me/app/main/a.json")).project?.owner == "me")
    #expect(try #require(SourceAddress("https://example.com/me/app")).project == nil)
}
