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


ENUM_SWIFT = '''import Foundation

/// What a screen shows.
/// In two lines.
public enum Shows: String, Sendable {
    /// The programmes.
    case programmes
    /// On its way, or empty.
    case fetching, empty
    /// Nothing to show, said
    /// over two lines.
    case nothingFound // after the case
    case registerTV

    var isEmpty: Bool { self == .empty }
}

enum Hidden {
    static let tag = "x"
}

public struct Screen: Sendable {
    /// What it shows.
    public var shows: Shows
    public var offers: Shows?
    public var said: String
}

extension Shows {
    init(_ other: Int) {
        switch other {
        case 0: self = .programmes
        default: self = .empty
        }
    }
}
'''

ENUM_KOTLIN = '''// Written by android/scripts/copies.py from Fixture.swift: not to be edited.
package jp.hiroaki.bdbridge.shown

import org.swift.swiftkit.core.SwiftArena

/**
 * What a screen shows.
 * In two lines.
 */
enum class Shows(val raw: String) {
    /** The programmes. */
    Programmes("programmes"),
    /** On its way, or empty. */
    Fetching("fetching"),
    /** On its way, or empty. */
    Empty("empty"),
    /**
     * Nothing to show, said
     * over two lines.
     */
    NothingFound("nothingFound"),
    RegisterTV("registerTV"),
}

internal fun Shows(
    it: jp.hiroaki.bdbridge.bridge.Shows,
): Shows = Shows.entries[it.discriminator.ordinal]

data class Screen(
    /** What it shows. */
    val shows: Shows,
    val offers: Shows?,
    val said: String,
)

internal fun Screen(
    it: jp.hiroaki.bdbridge.bridge.Screen, arena: SwiftArena,
): Screen = Screen(
    shows = Shows(it.getShows(arena)),
    offers = it.getOffers(arena).map { present -> Shows(present) }.orElse(null),
    said = it.getSaid(),
)
'''

KIND = "public enum Kind: String, Sendable {\n    case a, b\n}\n"


class CopiesTests(unittest.TestCase):
    def test_every_kind_of_field(self):
        self.assertEqual(copies.generate({"Fixture.swift": SWIFT}), {"Fixture.kt": KOTLIN})

    def test_an_enum_and_the_fields_of_its_type(self):
        self.assertEqual(copies.generate({"Fixture.swift": ENUM_SWIFT}), {"Fixture.kt": ENUM_KOTLIN})

    def test_a_file_of_enums_alone_imports_nothing(self):
        written = copies.generate({"F.swift": KIND})["F.kt"]
        self.assertNotIn("import", written)
        self.assertIn('enum class Kind(val raw: String) {\n    A("a"),\n    B("b"),\n}\n', written)

    def test_an_enum_that_is_not_public_is_left_alone(self):
        self.assertEqual(copies.generate({"F.swift": "enum Kind: String {\n    case a(String)\n}\n"}), {})

    def test_an_enum_it_cannot_copy_stops_it(self):
        for swift in ("public enum Kind: Sendable {\n    case a\n}\n",
                      "public enum Kind: Int, Sendable {\n    case a\n}\n",
                      "public enum Kind {\n    case a\n}\n",
                      "public enum Kind<T>: String, Sendable {\n    case a\n}\n",
                      "public enum Kind: String, Sendable\n{\n    case a\n}\n",
                      "public enum Kind: String, Sendable {\n    case a = \"b\"\n}\n",
                      "public enum Kind: String, Sendable {\n    case a(String)\n}\n",
                      "public enum Kind: String, Sendable {\n    indirect case a\n}\n",
                      "public enum Kind: String, Sendable {\n    case a, A\n}\n",
                      "public enum Kind: String, Sendable {\n    static let none = 0\n}\n",
                      "public struct Outer: Sendable {\n    public var id: String\n    "
                      + KIND.replace("\n", "\n    ") + "}\n",
                      "extension String {\n    " + KIND.replace("\n", "\n    ") + "}\n"):
            with self.subTest(swift), self.assertRaisesRegex(copies.Refused, r"^F\.swift: Kind: "):
                copies.generate({"F.swift": swift})

    def test_an_enum_with_the_name_of_a_struct_stops_it(self):
        struct = "public struct Kind: Sendable {\n    public var id: String\n}\n"
        with self.assertRaisesRegex(copies.Refused, r"^G\.swift: Kind: .*F\.swift"):
            copies.generate({"F.swift": struct, "G.swift": KIND})

    def test_a_field_of_an_enum_it_does_not_copy_stops_it(self):
        for swift in ("[Kind]", "[Kind]?", "[Kind?]", "Kind??"):
            refused = r"^F\.swift: Odd\.kind: .*: " + re.escape(swift) + "$"
            with self.subTest(swift), self.assertRaisesRegex(copies.Refused, refused):
                odd = f"public struct Odd: Sendable {{\n    public var kind: {swift}\n}}\n"
                copies.generate({"F.swift": KIND + odd})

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
