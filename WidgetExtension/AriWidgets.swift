import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct AriWidgets: WidgetBundle {
    var body: some Widget {
        CallWidget()
        CommitsWidget()
        WaitingWidget()
        DashboardWidget()
        UsageWidget()
        RunningWidget()
        SavedWidget()
        AgentOnLockScreen()
        TalkOnLockScreen()
        if #available(iOS 18.0, *) { TalkControl() }
    }
}

@available(iOS 18.0, *)
struct TalkControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.braydenp.ari.talk") {
            ControlWidgetButton(action: OpenToTalk()) { Label("Talk to Ari", systemImage: "waveform") }
        }
        .displayName("Talk to Ari")
        .description("Starts a conversation.")
    }
}

/// Mute and End while you talk to Ari with the phone locked. A call that Ari made has Apple's own buttons.
struct TalkOnLockScreen: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TalkAttributes.self) { context in
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Talking with Ari").font(.system(.headline, design: .serif)).foregroundStyle(Color.gold)
                    status(context)
                }
                Spacer(minLength: 0)
                buttons(context)
            }
            .padding()
            .activityBackgroundTint(.ground)
            .activitySystemActionForegroundColor(.gold)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Text("Ari").foregroundStyle(Color.gold) }
                DynamicIslandExpandedRegion(.trailing) { status(context) }
                DynamicIslandExpandedRegion(.bottom) { buttons(context) }
            } compactLeading: {
                Image(systemName: "waveform").foregroundStyle(Color.gold)
            } compactTrailing: {
                Image(systemName: context.state.muted ? "mic.slash" : "mic").foregroundStyle(Color.gold)
            } minimal: {
                Image(systemName: context.state.muted ? "mic.slash" : "waveform").foregroundStyle(Color.gold)
            }
        }
    }

    private typealias Context = ActivityViewContext<TalkAttributes>

    private func status(_ context: Context) -> some View {
        Text(context.isStale ? "Open Ari to check" : context.state.muted ? "Muted" : context.state.doing).font(.footnote).foregroundStyle(Color.dim)
    }

    private func buttons(_ context: Context) -> some View {
        HStack(spacing: 8) {
            Button(intent: MuteTalk()) { label(context.state.muted ? "Unmute" : "Mute") }.foregroundStyle(Color.ink)
            Button(intent: EndTalk()) { label("End") }.foregroundStyle(Color.warning)
        }
        .buttonStyle(.plain)
    }

    private func label(_ text: String) -> some View {
        Text(text).padding(.horizontal, 12).frame(minHeight: 40).key(.raise)
    }
}

struct AgentOnLockScreen: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AgentAttributes.self) { context in
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(context.attributes.name).font(.system(.headline, design: .serif)).foregroundStyle(Color.gold)
                    Text(context.attributes.what).font(.subheadline).foregroundStyle(Color.ink).lineLimit(2).privacySensitive()
                    status(context)
                }
                Spacer(minLength: 0)
                if !over(context) { stop(context) }
            }
            .padding()
            .activityBackgroundTint(.ground)
            .activitySystemActionForegroundColor(.gold)
            .widgetURL(link(context))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Text(context.attributes.name).foregroundStyle(Color.gold) }
                DynamicIslandExpandedRegion(.trailing) { if !over(context) { stop(context) } }
                DynamicIslandExpandedRegion(.bottom) { status(context) }
            } compactLeading: {
                Image(systemName: "waveform").foregroundStyle(Color.gold)
            } compactTrailing: {
                Text(context.state.doing).lineLimit(1)
            } minimal: {
                Image(systemName: "waveform").foregroundStyle(Color.gold)
            }
            .widgetURL(link(context))
        }
    }

    private typealias Context = ActivityViewContext<AgentAttributes>

    private func over(_ context: Context) -> Bool { ["Finished", "Stopped"].contains(context.state.doing) }

    private func link(_ context: Context) -> URL? { context.attributes.chat.flatMap { URL(string: "ari://chat/\($0)") } }

    private func stop(_ context: Context) -> some View {
        Button(intent: StopAgent(agent: context.attributes.id)) {
            Text("Stop").padding(.horizontal, 12).frame(minHeight: 40)
                .key(.raise)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.ink)
        .accessibilityLabel("Stop \(context.attributes.name)")
    }

    private func status(_ context: Context) -> some View {
        HStack(spacing: 6) {
            Text(context.isStale && !over(context) ? "No news for a while" : context.state.doing)
            if !over(context), !context.isStale {
                Text(Date(timeIntervalSince1970: TimeInterval(context.attributes.since)), style: .timer).monospacedDigit()
            }
        }
        .font(.footnote)
        .foregroundStyle(Color.dim)
    }
}
