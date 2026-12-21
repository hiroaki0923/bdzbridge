#!/usr/bin/env python3
"""Writes the Kotlin copies of the values the Swift bridge hands over, from the bridge's Swift sources.

For each `public struct` of android/core/Sources/AndroidBridge it writes, in package jp.hiroaki.bdbridge.shown, a data
class of the same name with the same fields, and a function of that name that copies the Java object swift-java makes
of the struct into one, reading each field once through its getter and passing it by name. The copies of one Swift
file go into a Kotlin file of the same name. A field of a type it does not know stops it, naming the file, the struct
and the field. An optional is known for a struct of the bridge alone (`T?`), read as swift-java's `Optional`.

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


class Refused(ValueError):
    pass


def code(line):
    """The line without its comment and with its string literals emptied, so that its braces can be counted."""
    return re.sub(r'"(?:\\.|[^"\\])*"', '""', line).split("//", 1)[0]


def structs(file, text):
    """The public structs of a Swift file: (name, doc, [(field, Swift type, doc)]), stored properties only."""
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
            current = (struct.group(1), doc, [])
            found.append(current)
        elif current and depth == 1 and re.match(r"public\s+(?:[\w()]+\s+)*?(?:var|let)\s", body):
            field = FIELD.match(body)
            if field:
                current[2].append((field.group(1), field.group(2), doc))
            elif not body.startswith("public static") and "{" not in body:
                # Neither a static nor a computed property: a default value, or a form it does not know.
                raise Refused(f"{file}: {current[0]}: a property it cannot read: {stripped}")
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


def field(file, struct, name, swift, known):
    """The field's Kotlin type and how its value is read from `it`."""
    read = f"it.{getter(name, swift)}"
    element = re.fullmatch(r"\[(\w+)\]", swift)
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
    raise Refused(f"{file}: {struct}.{name}: a type it does not know: {swift}")


def kdoc(doc, indent):
    if not doc:
        return []
    if len(doc) == 1 and len(indent) + len(doc[0]) + 7 <= 120:
        return [f"{indent}/** {doc[0]} */"]
    return [f"{indent}/**", *(f"{indent} * {line}".rstrip() for line in doc), f"{indent} */"]


def kotlin(file, found, known):
    lines = [f"// Written by android/scripts/copies.py from {file}: not to be edited.", f"package {PACKAGE}", "",
             "import org.swift.swiftkit.core.SwiftArena"]
    for name, doc, fields in found:
        if not fields:
            raise Refused(f"{file}: {name}: no public stored property to copy")
        typed = [(field_name, *field(file, name, field_name, swift, known), field_doc)
                 for field_name, swift, field_doc in fields]
        lines += ["", *kdoc(doc, ""), f"data class {name}("]
        for field_name, kind, _, field_doc in typed:
            lines += [*kdoc(field_doc, "    "), f"    val {field_name}: {kind},"]
        lines += [")", "", f"internal fun {name}(", f"    it: {BRIDGE}.{name}, arena: SwiftArena,",
                  f"): {name} = {name}(", *(f"    {field_name} = {read}," for field_name, _, read, _ in typed), ")"]
    return "\n".join(lines) + "\n"


def generate(sources):
    """Kotlin file name to its text, for Swift file name to its text."""
    found = {file: structs(file, text) for file, text in sorted(sources.items())}
    known = {name for structs_of_file in found.values() for name, _, _ in structs_of_file}
    return {file.removesuffix(".swift") + ".kt": kotlin(file, structs_of_file, known)
            for file, structs_of_file in found.items() if structs_of_file}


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
