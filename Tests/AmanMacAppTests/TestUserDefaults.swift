import XCTest

extension XCTestCase {
    func makeTestUserDefaults() -> UserDefaults {
        InMemoryTestUserDefaults()
    }
}

private final class InMemoryTestUserDefaults: UserDefaults {
    private var values: [String: Any] = [:]

    override func object(forKey defaultName: String) -> Any? {
        values[defaultName]
    }

    override func set(_ value: Any?, forKey defaultName: String) {
        values[defaultName] = value
    }

    override func removeObject(forKey defaultName: String) {
        _ = values.removeValue(forKey: defaultName)
    }

    override func dictionaryRepresentation() -> [String: Any] {
        values
    }
}
