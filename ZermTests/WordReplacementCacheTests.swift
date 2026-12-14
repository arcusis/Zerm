import Foundation
import SwiftData
import Testing

@testable import Zerm

struct WordReplacementCacheTests {
    @Test @MainActor func cachedTriggersRespectEditsAndWordBoundaries() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: WordReplacement.self, configurations: config)
        let context = ModelContext(container)
        let rule = WordReplacement(originalText: "xerim, זרם", replacementText: "Zerem")
        context.insert(rule)
        try context.save()
        func apply(_ text: String) -> String {
            WordReplacementService.shared.applyReplacements(to: text, using: context)
        }
        #expect(apply("Xerim זרם. בזרם xerims") == "Zerem Zerem. בזרם xerims")
        rule.replacementText = "Updated"
        try context.save()
        #expect(apply("xerim!") == "Updated!")
        rule.originalText = "new trigger"
        try context.save()
        #expect(apply("xerim new trigger") == "xerim Updated")
        rule.isEnabled = false
        try context.save()
        #expect(apply("new trigger") == "new trigger")
    }
}
