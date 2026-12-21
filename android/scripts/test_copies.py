"""What copies.py writes for structs with every kind of field it knows. Run with `python3 -m unittest` here."""
import re
import unittest

import copies

SWIFT = '''import Foundation

/// A row of a list.
public struct Row: Sendable {
    public var id: String
    /// Being recorded now.
    public var recording: Bool
    public var isEmpty: Bool
    public var hasAsked: Bool
    public var count: Int64
    public var share: Double
    public var lines: [String]
    public var image: [UInt8]
    public var heading: String { "\\(id) {" }
    var kept: Int

    init(id: String) {
        self.init(id: id, recording: false, isEmpty: true, hasAsked: false, count: 0, share: 0, lines: [], image: [])
    }
}

public struct Screen: Sendable {
    public var picked: Row
    public var rows: [Row]
    public var maybe: Row?
    public static let none = 0
}
'''

KOTLIN = '''// Written by android/scripts/copies.py from Fixture.swift: not to be edited.
package jp.hiroaki.bdbridge.shown

import org.swift.swiftkit.core.SwiftArena

/** A row of a list. */
data class Row(
    val id: String,
    /** Being recorded now. */
    val recording: Boolean,
    val isEmpty: Boolean,
    val hasAsked: Boolean,
    val count: Long,
    val share: Double,
    val lines: List<String>,
    val image: ByteArray,
)

internal fun Row(
    it: jp.hiroaki.bdbridge.bridge.Row, arena: SwiftArena,
): Row = Row(
    id = it.getId(),
    recording = it.isRecording(),
    isEmpty = it.isEmpty(),
    hasAsked = it.isHasAsked(),
    count = it.getCount(),
    share = it.getShare(),
    lines = it.getLines().toList(),
    image = it.getImage(),
)

data class Screen(
    val picked: Row,
    val rows: List<Row>,
    val maybe: Row?,
)

internal fun Screen(
    it: jp.hiroaki.bdbridge.bridge.Screen, arena: SwiftArena,
): Screen = Screen(
    picked = Row(it.getPicked(arena), arena),
    rows = it.getRows(arena).map { element -> Row(element, arena) },
    maybe = it.getMaybe(arena).map { present -> Row(present, arena) }.orElse(null),
)
'''


class CopiesTests(unittest.TestCase):
    def test_every_kind_of_field(self):
        self.assertEqual(copies.generate({"Fixture.swift": SWIFT}), {"Fixture.kt": KOTLIN})

    def test_a_type_it_does_not_know_stops_it(self):
        # Beside a struct the file knows, so that it is the shape that is refused.
        row = "public struct Row: Sendable {\n    public var id: String\n}\n"
        for swift in ("Int", "String?", "Int64?", "[Row]?", "[Row?]", "Elsewhere?", "[String: String]", "Elsewhere"):
            refused = r"^F\.swift: Odd\.count: .*: " + re.escape(swift) + "$"
            with self.subTest(swift), self.assertRaisesRegex(copies.Refused, refused):
                odd = f"public struct Odd: Sendable {{\n    public var count: {swift}\n}}\n"
                copies.generate({"F.swift": row + odd})

    def test_a_declaration_it_cannot_read_stops_it(self):
        for line in ("public var count: Int64 = 0", "public private(set) var count: Int64", "public struct Inner {}"):
            with self.subTest(line), self.assertRaisesRegex(copies.Refused, r"^F\.swift: "):
                copies.generate({"F.swift": f"public struct Odd: Sendable {{\n    {line}\n}}\n"})


if __name__ == "__main__":
    unittest.main()
