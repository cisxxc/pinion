import Foundation
import MetricKit
import Observation

/// What iOS says about why Pinion closed by itself. It tells the next time that Pinion is opened, and nobody else hears of it.
@MainActor @Observable
final class CrashReports: NSObject {
    private(set) var last: [String] = []
    private let file = URL.applicationSupportDirectory.appendingPathComponent("crash.txt")

    override init() {
        super.init()
        last = (try? String(contentsOf: file, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
        MXMetricManager.shared.add(self)
    }

    private func take(_ lines: [String]) {
        last = lines
        try? lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    fileprivate struct Tree: Decodable {
        struct Stack: Decodable {
            var threadAttributed: Bool?
            var callStackRootFrames: [Frame]?
        }
        struct Frame: Decodable {
            var binaryName: String?
            var offsetIntoBinaryTextSegment: Int?
            var subFrames: [Frame]?
        }
        var callStacks: [Stack]
    }

    /// Where it was, the innermost first. The addresses only mean something together with the version.
    nonisolated private static func frames(_ data: Data) -> [String] {
        guard let tree = try? JSONDecoder().decode(Tree.self, from: data), let stack = tree.callStacks.first(where: { $0.threadAttributed == true }) ?? tree.callStacks.first else { return [] }
        var lines: [String] = [], next = stack.callStackRootFrames?.first
        while let frame = next, lines.count < 30 {
            lines.append("  \(frame.binaryName ?? "?") + \(frame.offsetIntoBinaryTextSegment ?? 0)")
            next = frame.subFrames?.first
        }
        return lines
    }
}

extension CrashReports: MXMetricManagerSubscriber {
    nonisolated func didReceive(_ payloads: [MXDiagnosticPayload]) {
        guard let payload = payloads.last(where: { $0.crashDiagnostics?.isEmpty == false }), let crash = payload.crashDiagnostics?.last else { return }
        let lines = [
            "Pinion \(crash.applicationVersion) closed by itself, some time before \(payload.timeStampEnd.formatted(.iso8601))",
            "Exception \(crash.exceptionType?.stringValue ?? "?"), code \(crash.exceptionCode?.stringValue ?? "?"), signal \(crash.signal?.stringValue ?? "?")",
            crash.terminationReason.map { "Reason: \($0)" }, crash.virtualMemoryRegionInfo.map { "Memory: \($0.prefix(300).replacingOccurrences(of: "\n", with: " "))" },
        ].compactMap(\.self) + Self.frames(crash.callStackTree.jsonRepresentation())
        Task { @MainActor in self.take(lines) }
    }
}
