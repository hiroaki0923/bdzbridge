import Foundation
import XCTest

/// Gives up its turn until `done` says that what is waited for has come, for ten seconds at most, and says
/// whether it came; what follows says what did not.
///
/// By the clock, not by a number of turns: what is waited for may be sent from the main actor or come on a
/// thread, which a task giving up its turn does not wait for, and on a fast machine a hundred thousand turns
/// were over before it came (Android's emulator in CI). Only for what is to come: a check that something does
/// not happen gives it a number of turns, since a wait for it would always last its whole while.
@discardableResult
public func eventually(within limit: Duration = .seconds(10), isolation: isolated (any Actor)? = #isolation,
                       _ done: () async throws -> Bool) async rethrows -> Bool {
    let deadline = ContinuousClock.now.advanced(by: limit)
    while try await !done() {
        guard ContinuousClock.now < deadline else { return false }
        await Task.yield()
    }
    return true
}

/// Gives what is under way a thousand turns, each this task's own given up and then a task begun elsewhere waited for:
/// some hundredths of a second, many times what a request takes to reach a device made up in a test. For what would have
/// come within some turns, had it been let, and has no sign to say that it does not come: a request sent beside another,
/// a delete that did not wait. Counted and not timed, so that a machine that stands still takes no turn away from it.
public func aThousandTurns(isolation: isolated (any Actor)? = #isolation) async {
    for _ in 0..<1_000 {
        await Task.yield()
        await Task.detached {}.value
    }
}

/// Lets `count` polls go by, each as long as what polls waits between two (`poll`), and what the last of them set going
/// reach its device: for a look that expects no more reads. Slept one at a time and not as one time, so that a machine
/// that stands still uses up one of them at most, what polls having its turns in the rest.
public func polls(_ count: Int, every poll: Duration, isolation: isolated (any Actor)? = #isolation) async throws {
    for _ in 0..<count { try await Task.sleep(for: poll) }
    await aThousandTurns()
}

/// Waits for something done in a task of its own to come about, looking every 20 milliseconds, and fails the
/// test, saying `what`, and throws `StillWaiting` if it has not within `seconds`: ten unless a test says
/// otherwise, which a machine that stands still for seconds does not use up.
public func until(_ what: String, within seconds: TimeInterval = 10, isolation: isolated (any Actor)? = #isolation,
                  file: StaticString = #filePath, line: UInt = #line,
                  _ condition: () async -> Bool) async throws {
    let deadline = Date().addingTimeInterval(seconds)
    while await !condition() {
        guard Date() < deadline else {
            XCTFail("\(what): not so after \(Int(seconds)) seconds", file: file, line: line)
            throw StillWaiting()
        }
        try await Task.sleep(for: .milliseconds(20))
    }
}

extension XCTestCase {
    /// Runs `work` and hands back what it returns, failing the test if it has not returned within `seconds`.
    /// What is tested with it is something that waits, and a test of it has to fail rather than wait with it, so
    /// the work runs in a task of its own that the test can stop waiting for. The bound tells work that never
    /// returns from work that does, and is ten seconds or more, which a machine that stands still for seconds
    /// does not use up.
    @MainActor
    public func within<T: Sendable>(_ seconds: TimeInterval, _ what: String,
                                    file: StaticString = #filePath, line: UInt = #line,
                                    _ work: @escaping @MainActor () async -> T) async throws -> T {
        let returned = expectation(description: what)
        let task = Task { @MainActor in
            let value = await work()
            returned.fulfill()
            return value
        }
        guard await XCTWaiter().fulfillment(of: [returned], timeout: seconds) == .completed else {
            XCTFail("\(what): still waiting after \(Int(seconds)) seconds", file: file, line: line)
            throw StillWaiting()
        }
        return await task.value
    }
}

/// Thrown to end a test that is waiting for something that is not coming, once the failure is recorded.
public struct StillWaiting: Error {
    public init() {}
}

/// Holds whoever waits on it until it is opened, and lets through at once whoever comes after: for a fake
/// device to hold a request at.
public actor Latch {
    private var opened = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    public init() {}

    /// Returns once the latch is open.
    public func wait() async {
        guard !opened else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    /// Lets every waiter go, and whoever comes afterwards through at once.
    public func open() {
        opened = true
        waiting.forEach { $0.resume() }
        waiting = []
    }

    /// Returns once somebody waits on it.
    public func whenWaiting() async {
        while waiting.isEmpty, !opened { await Task.yield() }
    }
}
