import Foundation

enum PickupActivityAppearance: String, Codable, Sendable {
    case light
    case dark
}

/// System activity lifetime only; the persistent preference owns user intent.
/// No pickup-mode selection, fixed membership or privacy mode is stored here.
struct PickupActivitySession: Codable, Equatable, Sendable {
    let id: UUID
    let expiresAt: Date

    init(now: Date = Date()) {
        id = UUID()
        expiresAt = now.addingTimeInterval(8 * 60 * 60)
    }

    func state(records: [PickupRecord], now: Date = Date()) -> PickupActivityContent? {
        guard now < expiresAt else { return nil }
        return PickupActivityContent.make(records: records)
    }
}

struct PickupActivityItem: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    let code: String
    let location: String
    let locationKey: String
    let usesCommonLocation: Bool
}

struct PickupActivityContent: Codable, Hashable, Sendable {
    let recordID: UUID?
    let code: String?
    let location: String
    let usesCommonLocation: Bool
    let remainingCount: Int
    let ended: Bool
    // Missing in older activity payloads; keep unknown distinct from light/dark.
    var appearance: PickupActivityAppearance? = nil

    // Optional fields keep activities created by earlier versions decodable.
    // Only the visible page is sent to ActivityKit, regardless of inbox size.
    var pageItems: [PickupActivityItem]? = nil
    var pageIndex: Int? = nil
    var pageCount: Int? = nil

    var displayedItems: [PickupActivityItem] {
        if let pageItems { return pageItems }
        guard let recordID, let code else { return [] }
        return [PickupActivityItem(id: recordID, code: code, location: location,
                                   locationKey: "", usesCommonLocation: usesCommonLocation)]
    }

    var sharesDisplayedLocation: Bool {
        let items = displayedItems
        guard items.count == 2, let first = items.first, !first.locationKey.isEmpty else { return false }
        return items.allSatisfy {
            $0.locationKey == first.locationKey && $0.usesCommonLocation == first.usesCommonLocation
        }
    }

    static func make(records: [PickupRecord], appearance: PickupActivityAppearance? = nil,
                     pageIndex: Int = 0) -> Self? {
        make(items: PickupSurfaceSnapshot.make(records: records).items,
             appearance: appearance, pageIndex: pageIndex)
    }

    static func make(items: [PickupSurfaceSnapshot.Item], appearance: PickupActivityAppearance? = nil,
                     pageIndex: Int = 0) -> Self? {
        guard !items.isEmpty else { return nil }
        let pageCount = (items.count + 1) / 2
        let page = min(max(pageIndex, 0), pageCount - 1)
        let visible = items.dropFirst(page * 2).prefix(2).map {
            PickupActivityItem(id: $0.id, code: $0.code, location: $0.location,
                               locationKey: $0.locationKey, usesCommonLocation: $0.usesCommonLocation)
        }
        let first = visible[0]
        return Self(recordID: first.id, code: first.code, location: first.location,
                    usesCommonLocation: first.usesCommonLocation, remainingCount: items.count, ended: false,
                    appearance: appearance, pageItems: visible, pageIndex: page, pageCount: pageCount)
    }

    static let finished = Self(recordID: nil, code: nil, location: "待取展示已结束",
                               usesCommonLocation: false, remainingCount: 0, ended: true)
}
