import XCTest
@testable import AmanMacApp

final class LanguageModelProviderTests: XCTestCase {
    func testProviderModelIdentifierKeepsProviderResultsSeparate() {
        XCTAssertEqual(
            LanguageModelProvider.modelIdentifier(
                useFoundationModels: false,
                ollamaModel: "deepseek-v4.1-flash:cloud"
            ),
            "deepseek-v4.1-flash:cloud"
        )
        XCTAssertEqual(
            LanguageModelProvider.modelIdentifier(
                useFoundationModels: true,
                ollamaModel: "deepseek-v4.1-flash:cloud"
            ),
            LanguageModelProvider.foundationModelIdentifier
        )
        XCTAssertEqual(
            LanguageModelProvider.modelIdentifier(
                useFoundationModels: false,
                useCoreAIQwen3: true,
                ollamaModel: "deepseek-v4.1-flash:cloud"
            ),
            LanguageModelProvider.coreAIQwen3ModelIdentifier
        )
    }
}
