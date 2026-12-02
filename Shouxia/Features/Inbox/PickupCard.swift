import SwiftUI

struct PickupCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let record: PickupRecord
    let isCompleting: Bool
    let onOpen: () -> Void
    let onComplete: () -> Void
    @ScaledMetric(relativeTo: .title) private var codeSize: CGFloat = 32

    var body: some View {
        Button(action: onOpen) {
            card
        }
        .buttonStyle(.plain)
        .offset(y: isCompleting ? 10 : 0)
        .scaleEffect(isCompleting ? 0.98 : 1)
        .opacity(isCompleting ? 0 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityHint("轻点放大取件码，右滑标记已取到")
        .accessibilityAction(named: "已取到", onComplete)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                ShouxiaLocationHeader(location: record.locationDisplayName, brand: nil)
                if record.locationSource == .commonDefault {
                    Label("常用取件点", systemImage: "house")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(ShouxiaPalette.mutedInk)
                }
            }

            codeRowLayout {
                ViewThatFits(in: .horizontal) {
                    Text(record.code)
                        .font(.system(size: codeSize, weight: .bold, design: .rounded))
                        .monospacedDigit().fixedSize()
                    Text(record.code)
                        .font(.title3.weight(.bold).monospacedDigit())
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(ShouxiaPalette.ink)
                .accessibilityLabel("取件码 \(record.code)")
                .layoutPriority(1)

                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }

                VStack(alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .trailing, spacing: 4) {
                    if let platform = record.platform {
                        Text(PickupDirectory.displayLabel(for: platform))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Label { Text(record.createdAt, style: .relative) } icon: { Image(systemName: "clock") }
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.caption2)
                .foregroundStyle(ShouxiaPalette.supportingInk)
            }
        }
        .padding(.vertical, 14)
        .padding(.leading, 30)
        .padding(.trailing, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ShouxiaPalette.paper,
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay(alignment: .topLeading) {
            Circle()
                .fill(ShouxiaPalette.accent(for: record))
                .frame(width: 7, height: 7)
                .padding(.leading, 13)
                .padding(.top, 20)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(ShouxiaPalette.line, lineWidth: 1)
        }
        .shadow(
            color: ShouxiaPalette.shadow.opacity(isCompleting ? 0.02 : 0.07),
            radius: isCompleting ? 10 : 18,
            y: isCompleting ? 4 : 9
        )
    }
    private var codeRowLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 0))
    }

}
