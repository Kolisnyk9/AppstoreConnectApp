import Foundation

nonisolated struct ProfileCredentials: Codable, Sendable {
    var issuerID: String
    var keyID: String
    var privateKey: String
}

nonisolated struct Profile: Identifiable, Codable, Sendable {
    var id: UUID
    var name: String

    init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }
}
