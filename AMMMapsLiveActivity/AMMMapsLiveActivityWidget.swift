import ActivityKit
import SwiftUI
import WidgetKit

@main
struct AMMMapsLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        AMMMapsLiveActivityWidget()
    }
}

struct AMMMapsLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AMMLiveActivityAttributes.self) { context in
            // Lock Screen / Notification Center Live Banner
            let isUnsafe = context.state.mode == "unsafe" || context.state.isUrgent
            let accent = isUnsafe ? Color.red : Color.orange

            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(accent.opacity(0.22))
                        .frame(width: 42, height: 42)
                    Image(systemName: isUnsafe ? "exclamationmark.triangle.fill" : "scope")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundColor(accent)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(isUnsafe ? "ZONA TIDAK AMAN" : "AMM STAKEOUT")
                            .font(.caption2.weight(.heavy))
                            .foregroundColor(accent)
                        if !context.state.queueProgress.isEmpty {
                            Text(context.state.queueProgress)
                                .font(.caption2.monospaced().weight(.bold))
                                .foregroundColor(.white.opacity(0.85))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.green.opacity(0.35))
                                .clipShape(Capsule())
                        }
                    }
                    Text(context.state.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text(context.state.subtitle)
                        .font(.caption.monospaced())
                        .foregroundColor(.white.opacity(0.82))
                        .lineLimit(1)
                }

                Spacer()

                Text(context.state.metricPill)
                    .font(.headline.monospaced().weight(.heavy))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(accent)
                    .clipShape(Capsule())
            }
            .padding(14)
            .activityBackgroundTint(isUnsafe ? Color(red: 0.45, green: 0.06, blue: 0.06) : Color(red: 0.05, green: 0.14, blue: 0.11))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let isUnsafe = context.state.mode == "unsafe" || context.state.isUrgent
            let accent = isUnsafe ? Color.red : Color.orange

            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: isUnsafe ? "exclamationmark.triangle.fill" : "scope")
                            .foregroundColor(accent)
                            .font(.title3.weight(.bold))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(isUnsafe ? "BAHAYA" : "STAKEOUT")
                                .font(.caption2.weight(.heavy))
                                .foregroundColor(accent)
                            if !context.state.queueProgress.isEmpty {
                                Text("Patok \(context.state.queueProgress)")
                                    .font(.caption2.monospaced())
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.metricPill)
                        .font(.headline.monospaced().weight(.heavy))
                        .foregroundColor(accent)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(context.state.title)
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(context.state.subtitle)
                            .font(.caption.monospaced())
                            .foregroundColor(.white.opacity(0.82))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: isUnsafe ? "exclamationmark.triangle.fill" : "scope")
                    .foregroundColor(accent)
                    .font(.caption.weight(.bold))
            } compactTrailing: {
                Text(context.state.metricPill)
                    .font(.caption2.monospaced().weight(.heavy))
                    .foregroundColor(accent)
                    .lineLimit(1)
            } minimal: {
                Image(systemName: isUnsafe ? "exclamationmark.triangle.fill" : "scope")
                    .foregroundColor(accent)
                    .font(.caption2.weight(.bold))
            }
            .keylineTint(accent)
        }
    }
}
