import Foundation
import RecorderKit

/// The samples of what the television's helper answers, in docs/port/helper.json beside the vectors: kept by hand,
/// and made by the helper's own tests from the inputs the file gives (`helper/`, ContractTest), so that a test that
/// reads an answer of the helper here reads one the helper gives. What the file leaves out of an answer -- the ETags,
/// a logo's hash, a registration's token and device id -- is not there; a test that wants it puts its own in.
public enum HelperSamples {
    /// The answer of the sample `name`, as the helper sends it: its status, its headers and its body, with `adding`
    /// put into the body.
    public static func answer(_ name: String, adding: [String: Any] = [:]) throws -> HTTPResponse {
        let answer = try sample(name).dictionary("answer")
        let body = answer.dictionary("body").merging(adding) { _, added in added }
        return HTTPResponse(statusCode: answer.int("status") ?? 0, body: try JSONSerialization.data(withJSONObject: body),
                            headers: answer["headers"] as? [String: String] ?? [:])
    }

    /// The body of the sample `name`'s answer.
    public static func body(_ name: String) throws -> [String: Any] {
        try sample(name).dictionary("answer").dictionary("body")
    }

    /// What the sample `name` asks the helper: its method, its path, and the body of a registration.
    public static func request(_ name: String) throws -> [String: Any] {
        try sample(name).dictionary("request")
    }

    private static func sample(_ name: String) throws -> [String: Any] {
        guard let sample = try Vectors.load("helper.json").dictionaries("answers").first(where: { $0.string("name") == name })
        else { throw Vectors.VectorError.shape("helper.json has no \(name)") }
        return sample
    }
}
