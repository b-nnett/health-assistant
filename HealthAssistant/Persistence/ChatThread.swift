import ChappieSDK
import Foundation
import SwiftData

enum PersistedChatRole: String, Codable, Sendable {
    case user
    case assistant
    case system
}

struct PersistedChatImageAttachment: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var dataURL: String
    var mimeType: String

    init(id: UUID = UUID(), dataURL: String, mimeType: String = "image/jpeg") {
        self.id = id
        self.dataURL = dataURL
        self.mimeType = mimeType
    }
}

struct PersistedChatMessage: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var role: PersistedChatRole
    var text: String
    var imageAttachments: [PersistedChatImageAttachment]
    var createdAt: Date

    init(
        id: UUID = UUID(),
        role: PersistedChatRole,
        text: String,
        imageAttachments: [PersistedChatImageAttachment] = [],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.imageAttachments = imageAttachments
        self.createdAt = createdAt
    }

    static func user(_ text: String, imageAttachments: [PersistedChatImageAttachment] = []) -> PersistedChatMessage {
        PersistedChatMessage(role: .user, text: text, imageAttachments: imageAttachments)
    }

    static func assistant(_ text: String) -> PersistedChatMessage {
        PersistedChatMessage(role: .assistant, text: text)
    }

    enum CodingKeys: String, CodingKey {
        case id
        case role
        case text
        case imageAttachments
        case createdAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        role = try container.decode(PersistedChatRole.self, forKey: .role)
        text = try container.decode(String.self, forKey: .text)
        imageAttachments = try container.decodeIfPresent([PersistedChatImageAttachment].self, forKey: .imageAttachments) ?? []
        createdAt = try container.decode(Date.self, forKey: .createdAt)
    }
}

@Model
final class ChatThread {
    @Attribute(.unique) var id: UUID
    var title: String
    var sessionID: String
    var threadID: String
    var createdAt: Date
    var updatedAt: Date
    var messagesData: Data
    var contextData: Data?

    init(
        id: UUID = UUID(),
        title: String = "New Conversation",
        sessionID: String = UUID().uuidString.lowercased(),
        threadID: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        messages: [PersistedChatMessage] = [],
        context: ChappieClientContext? = nil
    ) {
        self.id = id
        self.title = title
        self.sessionID = sessionID
        self.threadID = threadID ?? sessionID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.messagesData = (try? JSONEncoder().encode(messages)) ?? Data()
        self.contextData = context.flatMap { try? JSONEncoder().encode($0) }
    }

    var messages: [PersistedChatMessage] {
        (try? JSONDecoder().decode([PersistedChatMessage].self, from: messagesData)) ?? []
    }

    var chappieContext: ChappieClientContext {
        if let contextData,
           let context = try? JSONDecoder().decode(ChappieClientContext.self, from: contextData) {
            return context
        }

        return ChappieClientContext(sessionID: sessionID, threadID: threadID, model: AppChappie.model)
    }

    func replaceMessages(_ messages: [PersistedChatMessage]) {
        messagesData = (try? JSONEncoder().encode(messages)) ?? Data()
        if title == "New Conversation", let first = messages.first(where: { $0.role == .user }) {
            title = Self.title(from: first.text)
        }
        updatedAt = Date()
    }

    func append(_ message: PersistedChatMessage) {
        replaceMessages(messages + [message])
    }

    func saveContext(_ context: ChappieClientContext) {
        sessionID = context.sessionID
        threadID = context.threadID
        contextData = try? JSONEncoder().encode(context)
        updatedAt = Date()
    }

    static func title(from text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Image" }
        if trimmed.count <= 36 { return trimmed }
        return String(trimmed.prefix(33)) + "..."
    }
}
