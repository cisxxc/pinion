import Foundation

/// Small wrappers around the POSIX calls, which are quicker than FileHandle
/// and report which file went wrong.
package enum FileIO {
    package static let chunk = 1 << 18

    package static func open(_ url: URL, _ flags: Int32, mode: mode_t = 0o644) throws -> Int32 {
        let descriptor = url.path.withCString { posixOpen($0, flags, mode) }
        guard descriptor >= 0 else { throw failure("open", url) }
        return descriptor
    }

    package static func read(_ url: URL, _ body: (UnsafeRawBufferPointer) throws -> Void) throws {
        let descriptor = try open(url, O_RDONLY)
        defer { close(descriptor) }
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: chunk, alignment: 16)
        defer { buffer.deallocate() }
        while true {
            let count = posixRead(descriptor, buffer.baseAddress!, chunk)
            if count < 0, errno == EINTR { continue }
            guard count >= 0 else { throw failure("read", url) }
            if count == 0 { return }
            try body(UnsafeRawBufferPointer(rebasing: buffer[0..<count]))
        }
    }

    package static func write(_ bytes: UnsafeRawBufferPointer, to descriptor: Int32, _ url: URL) throws {
        var done = 0
        while done < bytes.count {
            let count = posixWrite(descriptor, bytes.baseAddress! + done, bytes.count - done)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { throw failure("write", url) }
            done += count
        }
    }

    package static func write(_ bytes: [UInt8], to descriptor: Int32, at offset: Int, _ url: URL) throws {
        try bytes.withUnsafeBytes { buffer in
            var done = 0
            while done < buffer.count {
                let count = pwrite(descriptor, buffer.baseAddress! + done, buffer.count - done, off_t(offset + done))
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw failure("write", url) }
                done += count
            }
        }
    }

    package static func failure(_ action: String, _ url: URL) -> ArchiveError {
        ArchiveError("Couldn't \(action) \(url.lastPathComponent): \(String(cString: strerror(errno)))")
    }

    private static func posixOpen(_ path: UnsafePointer<CChar>, _ flags: Int32, _ mode: mode_t) -> Int32 {
        #if canImport(Darwin)
        Darwin.open(path, flags, mode)
        #else
        Glibc.open(path, flags, mode)
        #endif
    }

    private static func posixRead(_ descriptor: Int32, _ buffer: UnsafeMutableRawPointer, _ count: Int) -> Int {
        #if canImport(Darwin)
        Darwin.read(descriptor, buffer, count)
        #else
        Glibc.read(descriptor, buffer, count)
        #endif
    }

    private static func posixWrite(_ descriptor: Int32, _ buffer: UnsafeRawPointer, _ count: Int) -> Int {
        #if canImport(Darwin)
        Darwin.write(descriptor, buffer, count)
        #else
        Glibc.write(descriptor, buffer, count)
        #endif
    }
}

/// Runs `body` for every index across all cores and throws the first error.
package func concurrently(_ count: Int, _ body: @Sendable (Int) throws -> Void) throws {
    let failure = Locked<(any Error)?>(nil)
    DispatchQueue.concurrentPerform(iterations: count) { index in
        guard failure.withLock({ $0 == nil }) else { return }
        do {
            try body(index)
        } catch {
            failure.withLock { if $0 == nil { $0 = error } }
        }
    }
    if let error = failure.withLock({ $0 }) { throw error }
}

package final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    package init(_ value: Value) { self.value = value }

    package func withLock<Result>(_ body: (inout Value) throws -> Result) rethrows -> Result {
        lock.lock()
        defer { lock.unlock() }
        return try body(&value)
    }
}
