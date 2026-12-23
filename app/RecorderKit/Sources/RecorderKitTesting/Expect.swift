import XCTest

/// `XCTAssertEqual` for a value that has to be awaited, and the three beside it for theirs. XCTest's own take
/// their arguments as autoclosures, which cannot await, so each such check took a line to read the value and
/// another to compare it. An ordinary argument is read before the call, and a failure is still reported at
/// the line that asked.
public func expectEqual<T: Equatable>(_ value: T, _ expected: T, _ message: @autoclosure () -> String = "",
                                      file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(value, expected, message(), file: file, line: line)
}

/// `XCTAssertTrue` for a value that has to be awaited.
public func expectTrue(_ value: Bool, _ message: @autoclosure () -> String = "",
                       file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(value, message(), file: file, line: line)
}

/// `XCTAssertFalse` for a value that has to be awaited.
public func expectFalse(_ value: Bool, _ message: @autoclosure () -> String = "",
                        file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertFalse(value, message(), file: file, line: line)
}

/// `XCTAssertNil` for a value that has to be awaited.
public func expectNil<T>(_ value: T?, _ message: @autoclosure () -> String = "",
                         file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertNil(value, message(), file: file, line: line)
}

/// Checks words that say how long ago something was (今, 1 秒前), which are made against the clock each time they are
/// asked for, against the same words made here: `said` is read between two of these, and compared once the two are
/// alike. Read one after the other and compared at once, they differed whenever a second turned between them.
public func expectSaidByTheClock(_ expected: () -> String, _ message: @autoclosure () -> String = "",
                                 isolation: isolated (any Actor)? = #isolation,
                                 file: StaticString = #filePath, line: UInt = #line,
                                 _ said: () async -> String?) async {
    for _ in 1...20 {
        let before = expected()
        let words = await said()
        guard expected() == before else { continue }
        return XCTAssertEqual(words, before, message(), file: file, line: line)
    }
    XCTFail("the words changed at every reading. \(message())", file: file, line: line)
}
