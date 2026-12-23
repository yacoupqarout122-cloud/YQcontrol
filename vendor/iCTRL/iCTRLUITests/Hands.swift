// Added for YQcontrol (2026), see vendor/VENDORED.md.

import Foundation
import XCTest

/// Fingers that stay on the screen while this runner answers other requests, so that a character in a game
/// keeps walking while the screen is read and the next move decided.
///
/// Measured with tools/TouchLab: a picture can be taken while a finger is down, but the system refuses a
/// second set of touches until the first one is over. So they go one after the other, and every other
/// touch waits for `rest`.
final class Hands {
    static let shared = Hands()

    private let queue = DispatchQueue(label: "yqcontrol.hands", qos: .userInitiated)
    private let lock = NSLock()
    private var waiting: [XCSynthesizedEventRecord] = []
    private var busy = false

    /// Whether a finger is down, or about to be.
    var isBusy: Bool { lock.withLock { busy } }

    /// Puts the fingers down as soon as those that are down now have lifted.
    func add(_ record: XCSynthesizedEventRecord) {
        let isFirst = lock.withLock { () -> Bool in
            if waiting.count < 6 { waiting.append(record) }
            defer { busy = true }
            return !busy
        }
        if isFirst { queue.async { self.work() } }
    }

    /// Forgets what hasn't begun yet.
    func clear() { lock.withLock { waiting.removeAll() } }

    private func next() -> XCSynthesizedEventRecord? {
        lock.withLock {
            guard !waiting.isEmpty else { busy = false; return nil }
            return waiting.removeFirst()
        }
    }

    private func work() {
        while let record = next() {
            for attempt in 0..<4 {
                var failure: Error?
                let raised = ObjCException.catching { do { try record.synthesize() } catch { failure = error } }
                if raised == nil, failure == nil { break }
                // Another touch was still going on.
                if attempt < 3 { usleep(60_000) } else { iCTRLUITests.logBuffer.append("🖐 fingers failed: \(raised ?? failure?.localizedDescription ?? "")") }
            }
        }
    }

    /// Returns once no finger is down any more. What is still waiting after `seconds` is dropped.
    func rest(upTo seconds: Double = 4) {
        let end = ProcessInfo.processInfo.systemUptime + seconds
        while isBusy {
            if ProcessInfo.processInfo.systemUptime > end { clear() }
            if ProcessInfo.processInfo.systemUptime > end + 11 { return }
            if Thread.isMainThread { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) } else { usleep(20_000) }
        }
    }
}
