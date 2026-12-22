import Foundation
import SwiftData

/// A named group people make themselves, such as "Lisbon in May". An item can be in several.
@Model
final class ItemCollection {
    var id: UUID = UUID()
    var name: String = ""
    var createdAt: Date = Date.now
    @Relationship(inverse: \Item.collections) var items: [Item]? = []

    init(name: String) {
        self.name = name
    }
}
