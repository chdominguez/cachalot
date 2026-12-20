import Foundation

/// Spanish test phrases, verbatim, from Fixtures/es/<name>.json (a test-target resource).
enum EsFixture {
    static func values(_ name: String) -> [String: Any] {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/es"),
              let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { fatalError("Missing test fixture Fixtures/es/\(name).json") }
        return json
    }

    static func string(_ name: String, _ key: String) -> String {
        guard let s = values(name)[key] as? String else { fatalError("Missing string \(key) in \(name).json") }
        return s
    }

    static func strings(_ name: String, _ key: String) -> [String] {
        guard let a = values(name)[key] as? [String] else { fatalError("Missing list \(key) in \(name).json") }
        return a
    }
}
