import ActivityKit
import AppIntents
import Foundation

@available(iOS 16.1, *)
struct PickupActivityAttributes: ActivityAttributes {
    typealias ContentState = PickupActivityContent
    let sessionID: UUID
    let expiresAt: Date
}

/// Shared by the app and widget targets. LiveActivityIntent runs in the app process.
@available(iOS 17.0, *)
struct ChangePickupActivityPageIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "切换取件码页"
    static let isDiscoverable = false
    static let openAppWhenRun = false

    @Parameter(title: "展示会话") var sessionID: String
    @Parameter(title: "页码") var pageIndex: Int

    init() {}
    init(sessionID: UUID, pageIndex: Int) {
        self.sessionID = sessionID.uuidString
        self.pageIndex = pageIndex
    }

    func perform() async throws -> some IntentResult {
        guard let activity = Activity<PickupActivityAttributes>.activities.first(where: {
            $0.attributes.sessionID.uuidString == sessionID && $0.activityState == .active
        }), activity.attributes.expiresAt > Date(), !activity.content.state.ended else { return .result() }

        let snapshot: PickupSurfaceSnapshot
        do {
            guard let container = FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: PickupSnapshotFile.appGroup
            ) else { throw PickupSnapshotFile.SnapshotError.missingAppGroup }
            snapshot = try PickupSnapshotFile.read(
                from: container.appendingPathComponent(PickupSnapshotFile.filename))
        } catch {
            // A failed source read must not masquerade as an empty inbox or a successful page turn.
            await activity.update(ActivityContent(state: activity.content.state, staleDate: .now))
            throw error
        }
        guard let state = PickupActivityContent.make(items: snapshot.items,
            appearance: activity.content.state.appearance, pageIndex: pageIndex) else {
            await activity.end(ActivityContent(state: .finished, staleDate: nil), dismissalPolicy: .immediate)
            return .result()
        }
        // An old button must never restart an expired or dismissed activity.
        guard activity.activityState == .active, activity.attributes.expiresAt > Date() else { return .result() }
        await activity.update(ActivityContent(state: state, staleDate: activity.attributes.expiresAt))
        return .result()
    }
}
