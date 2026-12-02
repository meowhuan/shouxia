import Combine
import XCTest
@testable import Shouxia

final class PickupActivityTests: XCTestCase {
    func testLegacyActivityPayloadKeepsAppearanceUnknown() throws {
        let legacy = Data(#"{"code":"0012","location":"北门","usesCommonLocation":false,"remainingCount":2,"ended":false}"#.utf8)
        let state = try JSONDecoder().decode(PickupActivityContent.self, from: legacy)
        XCTAssertNil(state.appearance)
        XCTAssertNil(state.pageItems)
        XCTAssertNil(state.pageIndex)
        XCTAssertNil(state.pageCount)
        XCTAssertEqual(state.code, "0012")
        XCTAssertEqual(state.remainingCount, 2)
        let invalid = Data(#"{"code":"0012","location":"北门","usesCommonLocation":false,"remainingCount":2,"ended":false,"appearance":"invalid"}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(PickupActivityContent.self, from: invalid))
    }

    func testPagesCoverEveryPendingRecordOnceAndClampAfterCompletion() throws {
        let now = Date()
        var records = (0..<5).map { record("100\($0)", time: now.addingTimeInterval(Double($0))) }
        let pages = try (0..<3).map { page in
            try XCTUnwrap(PickupActivityContent.make(records: records, pageIndex: page))
        }
        XCTAssertEqual(pages.map { $0.displayedItems.map(\.code) },
                       [["1004", "1003"], ["1002", "1001"], ["1000"]])
        XCTAssertTrue(pages.allSatisfy { $0.remainingCount == 5 && $0.pageCount == 3 })
        XCTAssertEqual(PickupActivityContent.make(records: records, pageIndex: -1)?.pageIndex, 0)
        XCTAssertEqual(PickupActivityContent.make(records: records, pageIndex: Int.max)?.pageIndex, 2)
        records[0].completedAt = now
        records[1].archivedAt = now
        let refreshed = try XCTUnwrap(PickupActivityContent.make(records: records, pageIndex: 2))
        XCTAssertEqual(refreshed.pageIndex, 1)
        XCTAssertEqual(refreshed.remainingCount, 3)
        XCTAssertEqual(refreshed.displayedItems.map(\.code), ["1002"])
        XCTAssertNil(PickupActivityContent.make(records: [], pageIndex: 2))
    }

    func testTwoItemsIncludeTheirOwnLocationsAndRoundTripWithoutSendingOtherPages() throws {
        let now = Date()
        var records = (0..<100).map { record("100\($0)", time: now.addingTimeInterval(Double($0))) }
        records[99].location = "北门"
        records[98].location = "南门"
        let state = try XCTUnwrap(PickupActivityContent.make(records: records, appearance: .dark))
        XCTAssertEqual(state.displayedItems.map(\.location), ["北门", "南门"])
        XCTAssertEqual(state.displayedItems.count, 2)
        XCTAssertEqual(state.pageCount, 50)
        XCTAssertEqual(state.remainingCount, 100)
        let data = try JSONEncoder().encode(state)
        XCTAssertLessThan(data.count, 4096)
        XCTAssertEqual(try JSONDecoder().decode(PickupActivityContent.self, from: data), state)
        XCTAssertEqual(PickupActivityContent.finished.displayedItems, [])
    }

    func testUnknownLocationsAreNotGroupedAndCommonLocationWarningIsPreserved() throws {
        let now = Date()
        var records = [record("1111", time: now), record("2222", time: now.addingTimeInterval(1))]
        XCTAssertTrue(try XCTUnwrap(PickupActivityContent.make(records: records)).sharesDisplayedLocation)
        records[0].location = nil
        records[1].location = nil
        XCTAssertFalse(try XCTUnwrap(PickupActivityContent.make(records: records)).sharesDisplayedLocation)
        records[0].location = "北门"
        records[1].location = "北门"
        records[0].locationSource = .commonDefault
        let state = try XCTUnwrap(PickupActivityContent.make(records: records))
        XCTAssertFalse(state.sharesDisplayedLocation)
        XCTAssertEqual(state.displayedItems.map(\.usesCommonLocation), [false, true])
    }

    @MainActor
    func testRefreshPreservesCurrentPageAndClampsWhenLastPageDisappears() async throws {
        let c = try await makeContext(); defer { c.cleanup() }
        for code in ["2345", "3456", "4567", "5678"] {
            _ = try await c.repository.importText("取件码 \(code)", source: .paste)
        }
        c.controller.setEnabled(true)
        await c.controller.waitUntilIdle()
        let session = c.controller.session?.id
        c.client.currentPageIndex = 2
        c.controller.refresh()
        await c.controller.waitUntilIdle()
        XCTAssertEqual(c.client.lastState?.pageIndex, 2)
        XCTAssertEqual(c.client.lastState?.displayedItems.count, 1)
        let before = try await c.repository.records()
        _ = try await c.repository.complete(id: before[0].id)
        c.controller.setAppearance(.dark)
        await c.controller.waitUntilIdle()
        XCTAssertEqual(c.client.lastState?.pageIndex, 1)
        XCTAssertEqual(c.client.lastState?.remainingCount, 4)
        XCTAssertEqual(c.client.lastState?.appearance, .dark)
        XCTAssertEqual(c.controller.session?.id, session)
        let after = try await c.repository.records()
        XCTAssertEqual(after.filter { $0.isCompleted }.count, 1)
    }

    @MainActor
    func testAppearanceChangesUpdateExistingActivityWithoutChangingPickupState() async throws {
        let c = try await makeContext(); defer { c.cleanup() }
        c.controller.setAppearance(.light)
        c.controller.setEnabled(true)
        await c.controller.waitUntilIdle()
        let session = c.controller.session?.id
        let before = try XCTUnwrap(c.client.lastState)
        XCTAssertEqual(before.appearance, .light)

        c.controller.setAppearance(.dark)
        await c.controller.waitUntilIdle()
        var expected = before
        expected.appearance = .dark
        XCTAssertEqual(c.client.lastState, expected)
        XCTAssertEqual(c.controller.session?.id, session)
        XCTAssertEqual(c.client.starts, 1)
        let records = try await c.repository.records()
        XCTAssertFalse(records[0].isCompleted)
    }

    @MainActor
    func testBackgroundRefreshAndRelaunchRetainLastObservedAppAppearance() async throws {
        let c = try await makeContext(); defer { c.cleanup() }
        c.controller.setAppearance(.light)
        c.controller.setEnabled(true)
        await c.controller.waitUntilIdle()
        c.client.canStart = false
        _ = try await c.repository.importText("取件码 5678", source: .smsAutomation)
        c.controller.refresh()
        await c.controller.waitUntilIdle()
        XCTAssertEqual(c.client.lastState?.appearance, .light)
        XCTAssertEqual(c.client.lastState?.remainingCount, 2)
        let restored = PickupLiveActivityController(client: c.client, repository: c.repository, defaults: c.defaults)
        restored.refresh()
        await restored.waitUntilIdle()
        XCTAssertEqual(c.client.lastState?.appearance, .light)
        XCTAssertEqual(c.client.starts, 1)
    }

    @MainActor
    func testActivityWithoutObservedAppAppearanceDoesNotAssumeLight() async throws {
        let c = try await makeContext(); defer { c.cleanup() }
        c.controller.setEnabled(true)
        await c.controller.waitUntilIdle()
        XCTAssertNil(c.client.lastState?.appearance)
    }

    @MainActor
    func testUnsupportedSystemIsDistinctFromPermissionDeniedAndDoesNotStart() async throws {
        let c = try await makeContext(); defer { c.cleanup() }
        c.client.isSupported = false
        c.controller.setEnabled(true)
        await c.controller.waitUntilIdle()
        XCTAssertEqual(c.client.starts, 0)
        XCTAssertNil(c.controller.session)
        XCTAssertEqual(c.controller.message, "锁屏与灵动岛展示需要 iOS 16.1 或更高版本")
        XCTAssertEqual(c.defaults.dictionary(forKey: "pickupActivityDiagnostic.v1")?["status"] as? String, "unsupportedSystem")
        let records = try await c.repository.records()
        XCTAssertFalse(records.isEmpty)
    }

    @MainActor
    func testActivityStatusPublishesAfterStartingAndDisabling() async throws {
        let c = try await makeContext(); defer { c.cleanup() }
        var messages: [String?] = []
        let subscription = c.controller.$message.sink { messages.append($0) }
        c.controller.setEnabled(true)
        await c.controller.waitUntilIdle()
        XCTAssertTrue(messages.contains("正在显示待取信息"))
        c.controller.setEnabled(false)
        await c.controller.waitUntilIdle()
        XCTAssertNil(messages.last!)
        withExtendedLifetime(subscription) {}
    }

    func testGuidanceSelectsOneFlowAtSystemBoundaries() {
        XCTAssertEqual(SMSAutomationFlow.resolve(majorVersion: 16), .confirmationRequired)
        for version in [17, 18, 26] {
            XCTAssertEqual(SMSAutomationFlow.resolve(majorVersion: version), .personalAutomation)
        }
        XCTAssertEqual(SMSAutomationFlow.resolve(majorVersion: 27), .inlineAutomation)
        XCTAssertTrue(SMSAutomationFlow.resolve(majorVersion: 16).verification.contains("确认"))
        XCTAssertFalse(SMSAutomationFlow.resolve(majorVersion: 27).introduction.contains("确认"))
    }

    func testStateUsesAllPendingIncludesNewArrivalsAndAlwaysShowsCode() {
        let now = Date()
        var first = record("1111", time: now)
        let second = record("2222", time: now.addingTimeInterval(1))
        let session = PickupActivitySession(now: now)
        XCTAssertEqual(session.state(records: [first], now: now)?.code, "1111")
        XCTAssertEqual(session.state(records: [first, second], now: now)?.code, "2222")
        XCTAssertEqual(session.state(records: [first, second], now: now)?.remainingCount, 2)
        first.completedAt = now
        XCTAssertEqual(session.state(records: [first, second], now: now)?.remainingCount, 1)
        XCTAssertNil(session.state(records: [first, second], now: now.addingTimeInterval(8 * 3600)))
        XCTAssertNil(session.state(records: [first], now: now))
    }

    @MainActor
    func testSettingStartsWithoutPickupModeAndDisablingDoesNotCompleteRecords() async throws {
        let c = try await makeContext(); defer { c.cleanup() }
        c.controller.refresh(); await c.controller.waitUntilIdle()
        XCTAssertEqual(c.client.starts, 0)
        c.controller.setEnabled(true); await c.controller.waitUntilIdle()
        XCTAssertEqual(c.client.starts, 1)
        XCTAssertEqual(c.client.lastState?.code, "1234")
        c.controller.setEnabled(false); await c.controller.waitUntilIdle()
        let records = try await c.repository.records()
        XCTAssertFalse(records[0].isCompleted)
        XCTAssertNil(c.controller.session)
        XCTAssertFalse(c.defaults.bool(forKey: "pickupLiveActivityEnabled"))
    }

    @MainActor
    func testCompletionEndsAndUndoAutomaticallyRestoresWhenEnabled() async throws {
        let c = try await makeContext(); defer { c.cleanup() }
        c.controller.setEnabled(true); await c.controller.waitUntilIdle()
        _ = try await c.repository.complete(id: c.records[0].id)
        c.controller.refresh(); await c.controller.waitUntilIdle()
        XCTAssertNil(c.controller.session)
        XCTAssertTrue(c.controller.isEnabled)
        _ = try await c.repository.undoCompletion(id: c.records[0].id)
        c.controller.refresh(); await c.controller.waitUntilIdle()
        XCTAssertEqual(c.client.starts, 2)
    }

    @MainActor
    func testBackgroundUpdatesExistingButWaitsForForegroundToStart() async throws {
        let c = try await makeContext(); defer { c.cleanup() }
        c.client.canStart = false
        c.controller.setEnabled(true); await c.controller.waitUntilIdle()
        XCTAssertEqual(c.client.starts, 0)
        XCTAssertTrue(c.controller.isEnabled)
        c.client.canStart = true
        c.controller.refresh(); await c.controller.waitUntilIdle()
        c.client.canStart = false
        _ = try await c.repository.importText("取件码 5678", source: .smsAutomation)
        c.controller.refresh(); await c.controller.waitUntilIdle()
        XCTAssertEqual(c.client.starts, 1)
        XCTAssertEqual(c.client.lastState?.remainingCount, 2)
        c.client.activeSessionIDs = []
        c.controller.refresh(); await c.controller.waitUntilIdle()
        XCTAssertEqual(c.client.starts, 1)
        c.client.canStart = true
        c.controller.refresh(); await c.controller.waitUntilIdle()
        XCTAssertEqual(c.client.starts, 2)
    }

    @MainActor
    func testRelaunchRestoresPreferenceAndRenewsExpiredSystemSession() async throws {
        let c = try await makeContext(); defer { c.cleanup() }
        c.controller.setEnabled(true); await c.controller.waitUntilIdle()
        let restored = PickupLiveActivityController(client: c.client, repository: c.repository, defaults: c.defaults)
        restored.refresh(); await restored.waitUntilIdle()
        XCTAssertTrue(restored.isEnabled)
        XCTAssertEqual(c.client.starts, 1)
        let expired = PickupLiveActivityController(client: c.client, repository: c.repository, defaults: c.defaults,
                                                  now: { Date().addingTimeInterval(9 * 3600) })
        expired.refresh(); await expired.waitUntilIdle()
        XCTAssertEqual(c.client.starts, 2)
        XCTAssertEqual(c.client.lastState?.remainingCount, 1)
    }

    @MainActor
    func testFailuresRemainDistinctAndDoNotLoseUserPreference() async throws {
        let c = try await makeContext(); defer { c.cleanup() }
        c.client.failStart = true
        c.controller.setEnabled(true); await c.controller.waitUntilIdle()
        XCTAssertNil(c.controller.session)
        XCTAssertTrue(c.controller.isEnabled)
        XCTAssertEqual(c.defaults.dictionary(forKey: "pickupActivityDiagnostic.v1")?["status"] as? String, "startFailed")
        c.client.failStart = false
        c.controller.refresh(); await c.controller.waitUntilIdle()
        try Data("broken".utf8).write(to: c.url)
        c.controller.refresh(); await c.controller.waitUntilIdle()
        XCTAssertNil(c.controller.session)
        XCTAssertTrue(c.client.activeSessionIDs.isEmpty)
        XCTAssertTrue(c.controller.isEnabled)
        XCTAssertEqual(c.defaults.dictionary(forKey: "pickupActivityDiagnostic.v1")?["status"] as? String, "readFailed")
    }

    @MainActor
    func testDisablingDuringSuspendedStartPreventsLateActivity() async throws {
        let c = try await makeContext(); defer { c.cleanup() }
        c.client.suspendNextEnd = true
        c.controller.setEnabled(true)
        while c.client.endContinuation == nil { await Task.yield() }
        c.controller.setEnabled(false)
        c.client.endContinuation?.resume(); c.client.endContinuation = nil
        await c.controller.waitUntilIdle()
        XCTAssertEqual(c.client.starts, 0)
        XCTAssertNil(c.controller.session)
    }

    @MainActor
    func testSystemPermissionDeniedRetainsPreferenceAndDoesNotStart() async throws {
        let c = try await makeContext(); defer { c.cleanup() }
        c.client.isAuthorized = false
        c.controller.setEnabled(true); await c.controller.waitUntilIdle()
        XCTAssertTrue(c.controller.isEnabled)
        XCTAssertEqual(c.client.starts, 0)
        XCTAssertNotNil(c.controller.message)
        c.client.isAuthorized = true
        c.controller.refresh(); await c.controller.waitUntilIdle()
        XCTAssertEqual(c.client.starts, 1)
    }

    private func record(_ code: String, time: Date) -> PickupRecord {
        PickupRecord(id: UUID(), rawText: "取件码 \(code)", code: code, location: "北门", platform: nil,
                     createdAt: time, source: .paste, fingerprint: code, completedAt: nil, archivedAt: nil)
    }

    @MainActor private func makeContext() async throws -> Context {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("records.json")
        let repository = PickupRepository(fileURL: url)
        _ = try await repository.importText("取件码 1234", source: .paste)
        let records = try await repository.records()
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let client = FakeActivityClient()
        return Context(url: url, suite: suite, repository: repository, records: records, defaults: defaults, client: client,
                       controller: PickupLiveActivityController(client: client, repository: repository, defaults: defaults))
    }

    @MainActor private struct Context {
        let url: URL
        let suite: String
        let repository: PickupRepository
        let records: [PickupRecord]
        let defaults: UserDefaults
        let client: FakeActivityClient
        let controller: PickupLiveActivityController
        func cleanup() {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
    }
}

@MainActor private final class FakeActivityClient: PickupActivityClient {
    var isSupported = true
    var isAuthorized = true
    var canStart = true
    var activeSessionIDs: [UUID] = []
    var currentPageIndex = 0
    var starts = 0
    var lastState: PickupActivityContent?
    var failStart = false
    var suspendNextEnd = false
    var endContinuation: CheckedContinuation<Void, Never>?
    func start(session: PickupActivitySession, state: PickupActivityContent) throws {
        if failStart { throw CocoaError(.featureUnsupported) }
        starts += 1
        activeSessionIDs = [session.id]
        lastState = state
    }
    func update(session: PickupActivitySession, state: PickupActivityContent) async { lastState = state }
    func end() async {
        if suspendNextEnd {
            suspendNextEnd = false
            await withCheckedContinuation { endContinuation = $0 }
        }
        activeSessionIDs = []
        lastState = nil
    }
}
