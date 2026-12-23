import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct AriWidgets: WidgetBundle {
    var body: some Widget {
        CallWidget()
        AgentOnLockScreen()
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

struct AgentOnLockScreen: Widget {
    private let gold = Color(red: 0.812, green: 0.722, blue: 0.486)   // the rest of the look is in App/Look.swift
    private let line = Color(red: 0.290, green: 0.251, blue: 0.161)
    private let ink = Color(red: 0.953, green: 0.937, blue: 0.902)
    private let dim = Color(red: 0.682, green: 0.655, blue: 0.588)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AgentAttributes.self) { context in
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(context.attributes.name).font(.system(.headline, design: .serif)).foregroundStyle(gold)
                    Text(context.attributes.what).font(.subheadline).foregroundStyle(ink).lineLimit(2).privacySensitive()
                    status(context)
                }
                Spacer(minLength: 0)
                if !over(context) { stop(context) }
            }
            .padding()
            .activityBackgroundTint(.black)
            .activitySystemActionForegroundColor(gold)
            .widgetURL(link(context))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Text(context.attributes.name).foregroundStyle(gold) }
                DynamicIslandExpandedRegion(.trailing) { if !over(context) { stop(context) } }
                DynamicIslandExpandedRegion(.bottom) { status(context) }
            } compactLeading: {
                Image(systemName: "waveform").foregroundStyle(gold)
            } compactTrailing: {
                Text(context.state.doing).lineLimit(1)
            } minimal: {
                Image(systemName: "waveform").foregroundStyle(gold)
            }
            .widgetURL(link(context))
        }
    }

    private typealias Context = ActivityViewContext<AgentAttributes>

    private func over(_ context: Context) -> Bool { ["Finished", "Stopped"].contains(context.state.doing) }

    private func link(_ context: Context) -> URL? { context.attributes.chat.flatMap { URL(string: "ari://chat/\($0)") } }

    private func stop(_ context: Context) -> some View {
        Button(intent: StopAgent(agent: context.attributes.id)) {
            Text("Stop").padding(.horizontal, 12).frame(minHeight: 44)
                .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(line) }
        }
        .buttonStyle(.plain)
        .foregroundStyle(ink)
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
        .foregroundStyle(dim)
    }
}
