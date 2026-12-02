import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@available(iOSApplicationExtension 16.1, *)
struct PickupLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PickupActivityAttributes.self) { context in
            PickupLockScreenActivityView(context: context)
                .widgetURL(PickupSurfaceLink.url(id: context.state.recordID))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    PickupActivityView(context: context)
                }
            } compactLeading: {
                if context.pickupIsStale || context.state.ended {
                    Image(systemName: context.pickupIsStale ? "clock" : "checkmark")
                } else {
                    Text("\(context.state.remainingCount)件").font(.caption2.weight(.semibold))
                }
            } compactTrailing: {
                if context.pickupIsStale || context.state.ended {
                    Text(context.pickupIsStale ? "待更新" : "结束").font(.caption2)
                } else if let code = context.state.code {
                    ViewThatFits(in: .horizontal) {
                        Text(code).font(.system(size: 13, weight: .semibold, design: .rounded))
                            .monospacedDigit().fixedSize()
                        Text("长按看码").font(.system(size: 10)).fixedSize()
                    }
                    .foregroundStyle(Color(red: 1, green: 0.76, blue: 0.6))
                    .privacySensitive()
                }
            } minimal: {
                Image(systemName: context.pickupIsStale ? "clock" : context.state.ended ? "checkmark" : "shippingbox.fill")
            }
            .widgetURL(PickupSurfaceLink.url(id: context.state.recordID))
        }
    }
}

@available(iOSApplicationExtension 16.1, *)
private struct PickupLockScreenActivityView: View {
    let context: ActivityViewContext<PickupActivityAttributes>
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    private var usesDarkAppearance: Bool {
        if isLuminanceReduced { return true }
        if let appearance = context.state.appearance { return appearance == .dark }
        return colorScheme == .dark
    }

    // Use concrete colors: dynamic colors can resolve against the host's wallpaper theme.
    private var background: Color {
        usesDarkAppearance
            ? Color(red: 0.10, green: 0.14, blue: 0.16)
            : Color(red: 0.96, green: 0.97, blue: 0.98)
    }
    private var ink: Color {
        usesDarkAppearance ? .white : Color(red: 0.149, green: 0.216, blue: 0.275)
    }

    var body: some View {
        PickupActivityView(context: context, ink: ink, secondaryInk: ink.opacity(0.72))
            .padding(16)
            .background(background)
            .activityBackgroundTint(background)
            .activitySystemActionForegroundColor(ink)
    }
}

@available(iOSApplicationExtension 16.1, *)
private struct PickupActivityView: View {
    let context: ActivityViewContext<PickupActivityAttributes>
    var ink: Color = .white
    var secondaryInk: Color = .white.opacity(0.75)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if context.state.ended {
                Label("待取展示已结束", systemImage: "checkmark.circle")
            } else if context.pickupIsStale {
                Label("打开收下更新待取信息", systemImage: "clock")
            } else {
                HStack(spacing: 8) {
                    Label("待取 \(context.state.remainingCount) 件", systemImage: "shippingbox.fill")
                        .font(.caption.weight(.semibold))
                        .fixedSize()
                    Spacer(minLength: 0)
                    if let pages = context.state.pageCount, pages > 1 {
                        if #available(iOSApplicationExtension 17.0, *) {
                            pageControls(pages: pages)
                        } else {
                            Text("其余 \(max(0, context.state.remainingCount - 2)) 件 · 打开查看")
                                .font(.system(size: 10)).foregroundStyle(secondaryInk)
                        }
                    } else {
                        Text("收下").font(.caption).foregroundStyle(secondaryInk)
                    }
                }
                let items = context.state.displayedItems
                if let first = items.first, context.state.sharesDisplayedLocation {
                    HStack(alignment: .center, spacing: 12) {
                        location(first)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .trailing, spacing: 4) {
                            ForEach(items) { item in
                                Link(destination: PickupSurfaceLink.url(id: item.id)) {
                                    PickupSurfaceCode(code: item.code, hidden: false, size: 28)
                                }
                                .accessibilityLabel("取件码 \(item.code)，打开包裹")
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                } else {
                    VStack(spacing: 6) {
                        ForEach(items) { item in
                            Link(destination: PickupSurfaceLink.url(id: item.id)) {
                                HStack(alignment: .center, spacing: 12) {
                                    location(item).frame(maxWidth: .infinity, alignment: .leading)
                                    PickupSurfaceCode(code: item.code, hidden: false,
                                                      size: items.count == 1 ? 32 : 28)
                                        .frame(maxWidth: .infinity, alignment: .trailing)
                                }
                            }
                            .accessibilityLabel("\(item.location)，取件码 \(item.code)，打开包裹")
                        }
                    }
                }
            }
        }
        .shouxiaRoundedFont()
        .foregroundStyle(ink)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func location(_ item: PickupActivityItem) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.location).font(.caption.weight(.medium)).lineLimit(2)
            if item.usesCommonLocation {
                Text("常用地点 · 请确认").font(.system(size: 10)).foregroundStyle(secondaryInk)
            }
        }
        .privacySensitive()
    }

    @available(iOSApplicationExtension 17.0, *)
    private func pageControls(pages: Int) -> some View {
        let page = context.state.pageIndex ?? 0
        return HStack(spacing: 4) {
            Button(intent: ChangePickupActivityPageIntent(sessionID: context.attributes.sessionID,
                                                          pageIndex: page - 1)) {
                Image(systemName: "chevron.left").frame(width: 40, height: 32)
                    .background(ink.opacity(0.08), in: Capsule())
                    .opacity(page == 0 ? 0.3 : 1)
            }
            .disabled(page == 0)
            .accessibilityLabel("上一页取件码")
            Text("\(page + 1)/\(pages)")
                .font(.system(size: 11, weight: .medium)).monospacedDigit()
                .accessibilityLabel("第 \(page + 1) 页，共 \(pages) 页")
            Button(intent: ChangePickupActivityPageIntent(sessionID: context.attributes.sessionID,
                                                          pageIndex: page + 1)) {
                Image(systemName: "chevron.right").frame(width: 40, height: 32)
                    .background(ink.opacity(0.08), in: Capsule())
                    .opacity(page == pages - 1 ? 0.3 : 1)
            }
            .disabled(page == pages - 1)
            .accessibilityLabel("下一页取件码")
        }
        .font(.system(size: 12, weight: .semibold))
        .buttonStyle(.plain)
        .tint(ink)
    }

}

@available(iOS 17.0, *)
#Preview("待取信息", as: .content, using: PickupActivityAttributes(sessionID: UUID(), expiresAt: .now.addingTimeInterval(8 * 3600))) {
    PickupLiveActivity()
} contentStates: {
    PickupActivityContent.preview(count: 1)
    PickupActivityContent.preview(count: 2)
    PickupActivityContent.preview(count: 2, sameLocation: false)
    PickupActivityContent.preview(count: 5)
    PickupActivityContent.preview(count: 5, pageIndex: 2)
    PickupActivityContent.finished
}

@available(iOSApplicationExtension 16.1, *)
private extension ActivityViewContext where Attributes == PickupActivityAttributes {
    var pickupIsStale: Bool {
        if #available(iOSApplicationExtension 16.2, *) { return isStale }
        return Date() >= attributes.expiresAt
    }
}

private extension PickupActivityContent {
    static func preview(count: Int, sameLocation: Bool = true, pageIndex: Int = 0) -> Self {
        let items = (0..<count).map { index in
            PickupSurfaceSnapshot.Item(id: UUID(), code: ["5-5-2210", "2-6-1208", "8-1-3520", "6-2-9017", "3-7-4602"][index],
                location: sameLocation || index % 2 == 0 ? "示例小区北门快递服务中心" : "南门驿站",
                locationKey: sameLocation || index % 2 == 0 ? "示例小区北门快递服务中心" : "南门驿站", usesCommonLocation: false)
        }
        return make(items: items, pageIndex: pageIndex)!
    }
}
