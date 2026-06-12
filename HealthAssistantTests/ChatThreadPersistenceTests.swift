import SwiftData
import XCTest
@testable import HealthAssistant

final class ChatThreadPersistenceTests: XCTestCase {
    func testThreadPersistsMessages() throws {
        let container = try ModelContainer(
            for: ChatThread.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let thread = ChatThread()
        thread.append(.user("How did I sleep?"))
        thread.append(.assistant("You slept well."))
        context.insert(thread)
        try context.save()

        let fetched = try context.fetch(FetchDescriptor<ChatThread>())
        XCTAssertEqual(fetched.count, 1)
        XCTAssertEqual(fetched[0].messages.count, 2)
        XCTAssertEqual(fetched[0].title, "How did I sleep?")
    }

    func testThreadPersistsImageAttachments() throws {
        let container = try ModelContainer(
            for: ChatThread.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let attachment = PersistedChatImageAttachment(
            id: UUID(uuidString: "A8DD31D4-0661-448C-9D7E-08B6DD87C738")!,
            dataURL: "data:image/jpeg;base64,abc123",
            mimeType: "image/jpeg"
        )
        let thread = ChatThread()
        thread.append(.user("", imageAttachments: [attachment]))
        context.insert(thread)
        try context.save()

        let fetched = try context.fetch(FetchDescriptor<ChatThread>())
        XCTAssertEqual(fetched.count, 1)
        XCTAssertEqual(fetched[0].title, "Image")
        XCTAssertEqual(fetched[0].messages.first?.imageAttachments, [attachment])
    }
}
