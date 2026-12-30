import Foundation
import Testing
@testable import PinionInstall
@testable import PinionSigner

@Suite struct InstallTests {
    @Test(arguments: [
        (nil, 0..<100), ("bytes=0-9", 0..<10), ("bytes=90-", 90..<100), ("bytes=-5", 95..<100),
        ("bytes=50-500", 50..<100), ("bytes=100-", nil), ("bytes=9-3", nil), ("bytes=0-1,4-5", 0..<100),
    ] as [(String?, Range<Int>?)])
    func picksTheRightPart(header: String?, expected: Range<Int>?) throws {
        let line = header.map { "\r\nrange: \($0)" } ?? ""
        let request = try #require(HTTPRequest(head: Data("GET /a?b=c HTTP/1.1\r\nHost: x\(line)".utf8)))
        #expect(request.path == "/a")
        #expect(request.bytes(of: 100) == expected)
    }

    @Test func refusesWhatIsNotARequest() {
        #expect(HTTPRequest(head: Data("nonsense".utf8)) == nil)
        #expect(HTTPRequest(head: Data()) == nil)
    }

    @Test func linkSurvivesBeingInsideAnotherLink() {
        let link = InstallManifest.link(to: URL(string: "https://pinion.localhost:8080/t/manifest.plist")!)
        #expect(link.absoluteString == "itms-services://?action=download-manifest&url=https%3A%2F%2Fpinion.localhost%3A8080%2Ft%2Fmanifest.plist")
    }

    @Test func authorityCanBeSavedAndStillIssues() throws {
        let authority = try LocalAuthority()
        let restored = try LocalAuthority(saved: authority.saved())
        #expect(restored.certificate == authority.certificate)
        let root = try Certificate(der: restored.certificate)
        let server = try Certificate(der: restored.issueServerCertificate().certificate)
        #expect(server.issuer == root.subject)
        #expect(server.commonName == LocalAuthority.host)
        #expect(root.commonName == "Pinion Local Authority")
    }
}
