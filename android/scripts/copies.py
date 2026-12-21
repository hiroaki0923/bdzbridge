#!/usr/bin/env python3
"""Writes the Kotlin copies of the values the Swift bridge hands over, from the bridge's Swift sources.

For each `public struct` of android/core/Sources/AndroidBridge it writes, in package jp.hiroaki.bdbridge.shown, a data
class of the same name with the same fields, and a function of that name that copies the Java object swift-java makes
of the struct into one, reading each field once through its getter and passing it by name. For each `public enum` of
String with cases of no value of their own -- a kind, which the screens tell apart -- it writes an enum class of the
same name, its entries the cases with the first letter capitalised, each with its raw value as `raw`, and a function of
that name that turns swift-java's object into one. The copies of one Swift file go into a Kotlin file of the same name.
A field of a type it does not know stops it, naming the file, the struct and the field, and so does an enum it cannot
copy, naming the file and the enum. An optional is known for a struct or an enum of the bridge alone (`T?`), read as
swift-java's `Optional`.

    python3 copies.py <the bridge's Swift sources> <the directory to write the Kotlin under>
"""
import pathlib
import re
import sys

PACKAGE = "jp.hiroaki.bdbridge.shown"
BRIDGE = "jp.hiroaki.bdbridge.bridge"
SCALARS = {"String": "String", "Bool": "Boolean", "Int64": "Long", "Double": "Double"}
STRUCT = re.compile(r"public struct (\w+)\s*(?::[^{<]*)?\{")
FIELD = re.compile(r"public (?:var|let) (\w+): (\S[^{=]*?)\s*$")
ENUM = re.compile(r"public (?:indirect )?enum (\w+)")
STRING_ENUM = re.compile(r"public enum \w+\s*:\s*String\s*(?:,[\w\s,]*)?\{")
CASES = re.compile(r"case\s+(\w+(?:\s*,\s*\w+)*)")


class Refused(ValueError):
    pass


def code(line):
    """The line without its comment and with its string literals emptied, so that its braces can be counted."""
    return re.sub(r'"(?:\\.|[^"\\])*"', '""', line).split("//", 1)[0]


def enum_header(file, body, stripped, depth):
    """The name of the public enum `body` opens, refused unless it is one of String at the top of the file."""
    name = ENUM.match(body).group(1)
    if depth > 0:
        raise Refused(f"{file}: {name}: a public enum inside another declaration: {stripped}")
    if not STRING_ENUM.fullmatch(body):
        # Of another raw type or of none, generic, or with its brace on another line.
        raise Refused(f"{file}: {name}: an enum it cannot read, not `public enum {name}: String {{`: {stripped}")
    return name


def declarations(file, text):
    """The public structs and enums of a Swift file, in its order: ("struct", name, doc, [(field, Swift type, doc)]),
    stored properties only, and ("enum", name, doc, [(case, doc)])."""
    found, doc, depth, current = [], [], 0, None
    for line in text.splitlines():
        stripped = line.strip()
        if stripped.startswith("///"):
            doc.append(stripped[4:] if stripped.startswith("/// ") else stripped[3:])
            continue
        body = code(line).strip()
        struct = STRUCT.match(body)
        if body.startswith("public struct") and (not struct or depth > 0):
            # Generic, inside another declaration, or with its brace on another line.
            raise Refused(f"{file}: a struct it cannot read: {stripped}")
        if struct:
            current = ("struct", struct.group(1), doc, [])
            found.append(current)
        elif ENUM.match(body):
            current = ("enum", enum_header(file, body, stripped, depth), doc, [])
            found.append(current)
        elif current and current[0] == "enum" and depth == 1 and re.match(r"(?:\w+\s+)*case\b", body):
            cases = CASES.fullmatch(body)
            if not cases:
                # A raw value of its own, a value with the case, or `indirect`: none has one copy in Kotlin.
                raise Refused(f"{file}: {current[1]}: a case it cannot read: {stripped}")
            current[3].extend((case.strip(), doc) for case in cases.group(1).split(","))
        elif (current and current[0] == "struct" and depth == 1
              and re.match(r"public\s+(?:[\w()]+\s+)*?(?:var|let)\s", body)):
            field = FIELD.match(body)
            if field:
                current[3].append((field.group(1), field.group(2), doc))
            elif not body.startswith("public static") and "{" not in body:
                # Neither a static nor a computed property: a default value, or a form it does not know.
                raise Refused(f"{file}: {current[1]}: a property it cannot read: {stripped}")
        doc = []
        depth += body.count("{") - body.count("}")
        if depth == 0:
            current = None
    return found


def getter(name, swift):
    """The name of swift-java's getter: `getName`, and for a Bool `isName`, or the name itself when it is `isX`."""
    if swift != "Bool":
        return "get" + name[0].upper() + name[1:]
    return name if len(name) > 2 and name.startswith("is") and name[2].isupper() else "is" + name[0].upper() + name[1:]


def field(file, struct, name, swift, known, enums):
    """The field's Kotlin type and how its value is read from `it`."""
    read = f"it.{getter(name, swift)}"
    element = re.fullmatch(r"\[(\w+)\]", swift)
    of_enums = re.fullmatch(r"\[(\w+)\??\]\??", swift)
    if swift in SCALARS:
        return SCALARS[swift], f"{read}()"
    if swift == "[String]":
        return "List<String>", f"{read}().toList()"
    if swift == "[UInt8]":
        return "ByteArray", f"{read}()"
    if swift in known:
        return swift, f"{swift}({read}(arena), arena)"
    if swift.endswith("?") and swift[:-1] in known:
        kind = swift[:-1]
        return swift, f"{read}(arena).map {{ present -> {kind}(present, arena) }}.orElse(null)"
    if element and element.group(1) in known:
        kind = element.group(1)
        return f"List<{kind}>", f"{read}(arena).map {{ element -> {kind}(element, arena) }}"
    if swift in enums:
        return swift, f"{swift}({read}(arena))"
    if swift.endswith("?") and swift[:-1] in enums:
        kind = swift[:-1]
        return swift, f"{read}(arena).map {{ present -> {kind}(present) }}.orElse(null)"
    if of_enums and of_enums.group(1) in enums:
        # None is needed yet: swift-java hands one over as an array of its objects, each to be turned.
        raise Refused(f"{file}: {struct}.{name}: an array of an enum, which it does not copy: {swift}")
    raise Refused(f"{file}: {struct}.{name}: a type it does not know: {swift}")


def kdoc(doc, indent):
    if not doc:
        return []
    if len(doc) == 1 and len(indent) + len(doc[0]) + 7 <= 120:
        return [f"{indent}/** {doc[0]} */"]
    return [f"{indent}/**", *(f"{indent} * {line}".rstrip() for line in doc), f"{indent} */"]


def struct_kotlin(file, name, doc, fields, known, enums):
    if not fields:
        raise Refused(f"{file}: {name}: no public stored property to copy")
    typed = [(field_name, *field(file, name, field_name, swift, known, enums), field_doc)
             for field_name, swift, field_doc in fields]
    lines = ["", *kdoc(doc, ""), f"data class {name}("]
    for field_name, kind, _, field_doc in typed:
        lines += [*kdoc(field_doc, "    "), f"    val {field_name}: {kind},"]
    return lines + [")", "", f"internal fun {name}(", f"    it: {BRIDGE}.{name}, arena: SwiftArena,",
                    f"): {name} = {name}(", *(f"    {field_name} = {read}," for field_name, _, read, _ in typed), ")"]


def enum_kotlin(file, name, doc, cases):
    if not cases:
        raise Refused(f"{file}: {name}: an enum with no case")
    entries = [(case[0].upper() + case[1:], case, case_doc) for case, case_doc in cases]
    if len({entry for entry, _, _ in entries}) < len(entries):
        raise Refused(f"{file}: {name}: two cases that are one entry once capitalised")
    lines = ["", *kdoc(doc, ""), f"enum class {name}(val raw: String) {{"]
    for entry, case, case_doc in entries:
        lines += [*kdoc(case_doc, "    "), f'    {entry}("{case}"),']
    # By the case's place: the entries are in the order of the Swift declaration, and so are the constants of
    # swift-java's Discriminator, which it numbers by the case's place in Swift too. Neither name is read.
    return lines + ["}", "", f"internal fun {name}(", f"    it: {BRIDGE}.{name},",
                    f"): {name} = {name}.entries[it.discriminator.ordinal]"]


def kotlin(file, found, known, enums):
    lines = [f"// Written by android/scripts/copies.py from {file}: not to be edited.", f"package {PACKAGE}"]
    if any(kind == "struct" for kind, *_ in found):
        lines += ["", "import org.swift.swiftkit.core.SwiftArena"]
    for kind, name, doc, members in found:
        if kind == "struct":
            lines += struct_kotlin(file, name, doc, members, known, enums)
        else:
            lines += enum_kotlin(file, name, doc, members)
    return "\n".join(lines) + "\n"


def generate(sources):
    """Kotlin file name to its text, for Swift file name to its text."""
    found = {file: declarations(file, text) for file, text in sorted(sources.items())}
    known = {name: file for file, of_file in found.items() for kind, name, _, _ in of_file if kind == "struct"}
    enums = {name: file for file, of_file in found.items() for kind, name, _, _ in of_file if kind == "enum"}
    for name, file in enums.items():
        if name in known:
            raise Refused(f"{file}: {name}: an enum with the name of a struct of {known[name]}")
    return {file.removesuffix(".swift") + ".kt": kotlin(file, of_file, known, enums)
            for file, of_file in found.items() if of_file}


def main(swift, out):
    sources = {path.name: path.read_text() for path in pathlib.Path(swift).glob("*.swift")}
    try:
        written = generate(sources)
    except Refused as refused:
        sys.exit(f"copies.py: {refused}")
    target = pathlib.Path(out, *PACKAGE.split("."))
    target.mkdir(parents=True, exist_ok=True)
    for old in target.glob("*.kt"):
        old.unlink()
    for name, text in written.items():
        (target / name).write_text(text)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__.strip().splitlines()[-1].strip())
    main(sys.argv[1], sys.argv[2])
