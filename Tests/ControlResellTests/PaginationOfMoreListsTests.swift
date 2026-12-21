import Foundation
import Testing
@testable import ControlResell

@Suite struct PaginationOfMoreListsTests {
    private static let historyEntry = #"{"id":"11111111-1111-4111-8111-111111111111","itemId":42,"type":"PUBLISH","createdAt":"2026-10-20T10:00:00Z"}"#
    private static let activityEvent = #"{"id":"e1","kind":"publication","status":"done","at":"2026-10-20T10:00:00Z"}"#
    private static let savedFilter = #"{"id":"22222222-2222-4222-8222-222222222222","criteria":{}}"#
    private static let aiPhoto = #"{"id":"33333333-3333-4333-8333-333333333333","sourceFileId":"44444444-4444-4444-8444-444444444444","type":"background","credits":1,"status":"done","aiGenerated":true,"conditionChecked":false,"createdAt":"2026-10-20T10:00:00Z"}"#
    private static let background = #"{"id":"b1","name":"Studio","imageUrl":"https://example.test/b1.jpg"}"#

    private func page(_ element: String, next: String?) -> String {
        "{\"data\":[\(element)],\"nextCursor\":\(next.map { "\"\($0)\"" } ?? "null")}"
    }

    @Test func theItemHistoryIsIteratedOnItsPath() async throws {
        let (client, transport, _) = try makeClient { request in
            request.query.contains("cursor=c1") ? json(page(Self.historyEntry, next: nil)) : json(page(Self.historyEntry, next: "c1"))
        }
        var count = 0
        for try await entry in client.allItemHistory(itemId: 42, limit: 1) { #expect(entry.itemId == 42); count += 1 }
        #expect(count == 2)
        let requests = transport.requests
        #expect(requests.count == 2)
        #expect(requests.allSatisfy { $0.method == .get && $0.path.hasPrefix("/api/public/v1/items/42/history?") && $0.query.contains("limit=1") })
        #expect(requests[1].query.contains("cursor=c1"))
    }

    @Test func theActivityIsIteratedWithItsFilters() async throws {
        let (client, transport, _) = try makeClient { request in
            request.query.contains("cursor=c1") ? json(page(Self.activityEvent, next: nil)) : json(page(Self.activityEvent, next: "c1"))
        }
        var count = 0
        for try await event in client.allActivity(kinds: ["publication"], limit: 1) { #expect(event.status == "done"); count += 1 }
        #expect(count == 2)
        let requests = transport.requests
        #expect(requests.allSatisfy { $0.path.hasPrefix("/api/public/v1/activity?") && $0.query.contains("kinds=publication") })
        #expect(requests[1].query.contains("cursor=c1"))
    }

    @Test func theSavedFiltersAreIterated() async throws {
        let (client, transport, _) = try makeClient { request in
            request.query.contains("cursor=c1") ? json(page(Self.savedFilter, next: nil)) : json(page(Self.savedFilter, next: "c1"))
        }
        var count = 0
        for try await _ in client.allSavedFilters() { count += 1 }
        #expect(count == 2)
        #expect(transport.requests.allSatisfy { $0.path.hasPrefix("/api/public/v1/saved-filters") })
    }

    @Test func theAiPhotosAreIteratedForAnItem() async throws {
        let (client, transport, _) = try makeClient { request in
            request.query.contains("cursor=c1") ? json(page(Self.aiPhoto, next: nil)) : json(page(Self.aiPhoto, next: "c1"))
        }
        var count = 0
        for try await photo in client.allAiPhotos(itemId: 42) { #expect(photo.credits == 1); count += 1 }
        #expect(count == 2)
        #expect(transport.requests.allSatisfy { $0.path.hasPrefix("/api/public/v1/ai-photos?") && $0.query.contains("itemId=42") })
    }

    @Test func theRepublicationBackgroundsAreIterated() async throws {
        let (client, transport, _) = try makeClient { request in
            request.query.contains("cursor=c1") ? json(page(Self.background, next: nil)) : json(page(Self.background, next: "c1"))
        }
        var names: [String] = []
        for try await background in client.allAiRepublicationBackgrounds() { names.append(background.name) }
        #expect(names == ["Studio", "Studio"])
        #expect(transport.requests.allSatisfy { $0.path.hasPrefix("/api/public/v1/ai-photos/republication-backgrounds") })
    }

    @Test func aNewWriteCarriesTheSameIdempotencyKeyOnEveryRetryAndAFailingPageIsTyped() async throws {
        let calls = Counter()
        let (client, transport, _) = try makeClient { _ in calls.next() < 2 ? apiError("unavailable", status: 503) : json(Self.savedFilter, status: 201) }
        let created = try await client.call { try await $0.createSavedFilter(.init(body: .json(.init(criteria: .init())))).created.body.json }
        #expect(created.id.lowercased() == "22222222-2222-4222-8222-222222222222")
        let keys = transport.requests.compactMap { $0.header("Idempotency-Key") }
        #expect(keys.count == 2 && keys[0] == keys[1])

        let (failing, _, _) = try makeClient { _ in apiError("saved_filter_not_found", status: 404) }
        do {
            _ = try await failing.call { try await $0.deleteSavedFilter(.init(path: .init(id: "22222222-2222-4222-8222-222222222222"))).noContent }
            Issue.record("expected an error")
        } catch let error as ControlResellError {
            #expect(error.kind == .notFound)
            #expect(error.code == "saved_filter_not_found")
        }
    }
}
