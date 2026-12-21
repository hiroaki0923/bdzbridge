import Foundation

/// Loads the conformance vectors in docs/port, which are generated from the Python implementation that talks
/// to the real recorder (`bdzbridge/tools/portkit.py`). See docs/porting.md.
public enum Vectors {
    /// Where the vectors are: docs/port in the repository this file was built from, or, for tests run away from
    /// that tree, the copy `RECORDERKIT_VECTORS` names.
    public static let directory: URL = {
        // Tests run away from the tree they were built in, on an Android device, find a copy where this says.
        if let copy = ProcessInfo.processInfo.environment["RECORDERKIT_VECTORS"] {
            return URL(fileURLWithPath: copy)
        }
        var url = URL(fileURLWithPath: #filePath)
        // .../app/RecorderKit/Sources/RecorderKitTesting/Vectors.swift -> repository root
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url.appendingPathComponent("docs/port")
    }()

    /// The file `name` as it is: `epg-sample.dat` is a guide file as a recorder serves one, which decodes, its
    /// programmes of days long past, and `logo-sample.dat` its stations' logos.
    public static func data(_ name: String) throws -> Data {
        try Data(contentsOf: directory.appendingPathComponent(name))
    }

    /// The JSON vector `name`.
    public static func load(_ name: String) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data(name)) as? [String: Any] else {
            throw VectorError.shape(name)
        }
        return object
    }

    /// What the recorder of the vectors says of itself at description.xml (description.json), under `udn` in
    /// place of its own when one is given.
    public static func descriptionXML(udn: String? = nil) throws -> String {
        let vector = try load("description.json")
        let xml = vector.string("description_xml")
        guard let udn else { return xml }
        return xml.replacingOccurrences(of: vector.dictionary("expected").string("udn"), with: udn)
    }

    /// A vector that is not a JSON object.
    public enum VectorError: Error { case shape(String) }
}

/// Reads a vector's values by their keys, with an empty value for one that is missing or of another type.
extension Dictionary where Key == String, Value == Any {
    public func dictionary(_ key: String) -> [String: Any] { self[key] as? [String: Any] ?? [:] }
    public func list(_ key: String) -> [Any] { self[key] as? [Any] ?? [] }
    public func dictionaries(_ key: String) -> [[String: Any]] { self[key] as? [[String: Any]] ?? [] }
    public func string(_ key: String) -> String { self[key] as? String ?? "" }
    public func int(_ key: String) -> Int? { self[key] as? Int }
    public func bool(_ key: String) -> Bool { self[key] as? Bool ?? false }
}
