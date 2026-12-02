import ActivityKit
import SwiftUI
import WidgetKit

/// AcousticWidgets 擴展（階段 6）：兩個桌面小組件＋節拍器
/// Live Activity 的渲染端。數據一律來自 App Group 快照
/// （SharedSnapshot，App 側組裝好本地化字串），擴展不持有
/// 字典、不讀 App 私有落盤；快照缺失時顯示出廠預設佔位。
/// 小組件庫的顯示名／說明（configurationDisplayName／
/// description）經擴展自身的 Localizable.strings（8 語，
/// 返修批17・#9）由系統依裝置語言渲染，與快照內容的
/// App 側本地化分工不同。
///
/// 深連結（Info.plist 已登記 laurent-acoustic scheme）：
/// - 調音小組件 → laurent-acoustic://tuner
/// - 節拍器小組件 → laurent-acoustic://metronome；
///   START 钮 → laurent-acoustic://metronome/start（回 App
///   切節拍器頁並直接開始）。
/// 調音 Live Activity 視圖（返修批 16）：與節拍器活動同
/// 待遇——鎖屏橫幅＋靈動島三態（compact／minimal／
/// expanded），顯示主顯示音名＋整數音分偏差＋方向。準音
/// 綠、偏高／偏低橙、無音高聆聽態灰（色板與節拍器視圖同
/// 源的系統色語義）。兩種活動為不同屬性類型，可同時存
/// 在、各自獨立顯示。
struct TunerLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TunerActivityAttributes.self) { context in
            // 鎖屏／橫幅：標題＋音名＋音分＋方向一列。
            HStack(spacing: 10) {
                Image(systemName: "tuningfork")
                    .font(.title3)
                    .foregroundStyle(context.state.hasPitch
                        ? (context.state.isInTune ? Color.green : Color.orange)
                        : Color.secondary)
                Text(context.state.titleText)
                    .font(.headline)
                Spacer()
                if context.state.hasPitch {
                    Text(context.state.noteName)
                        .font(.title2.weight(.semibold))
                        .monospacedDigit()
                    Text(context.state.centsText)
                        .font(.body.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(context.state.isInTune
                            ? Color.green : Color.orange)
                    Text(context.state.directionText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Text("––")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .activityBackgroundTint(Color.black.opacity(0.35))
            .activitySystemActionForegroundColor(Color.white)
        } dynamicIsland: { context in
            DynamicIsland {
                // Expanded：左音名、右音分＋方向、下標題。
                DynamicIslandExpandedRegion(.leading) {
                    Text(context.state.noteName)
                        .font(.title.weight(.semibold))
                        .monospacedDigit()
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.hasPitch {
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(context.state.centsText)
                                .font(.headline)
                                .monospacedDigit()
                                .foregroundStyle(context.state.isInTune
                                    ? Color.green : Color.orange)
                            Text(context.state.directionText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.state.titleText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } compactLeading: {
                Text(context.state.noteName)
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
            } compactTrailing: {
                if context.state.hasPitch {
                    Text(context.state.centsText)
                        .font(.callout.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(context.state.isInTune
                            ? Color.green : Color.orange)
                }
            } minimal: {
                Image(systemName: context.state.direction > 0
                      ? "arrow.up" : context.state.direction < 0
                      ? "arrow.down" : "tuningfork")
                    .foregroundStyle(context.state.hasPitch
                        ? (context.state.isInTune ? Color.green : Color.orange)
                        : Color.secondary)
            }
            .keylineTint(context.state.isInTune ? Color.green : Color.orange)
        }
    }
}

@main
struct AcousticWidgetsBundle: WidgetBundle {
    var body: some Widget {
        TunerWidget()
        MetronomeWidget()
        MetronomeLiveActivityWidget()
        TunerLiveActivityWidget()
    }
}

// MARK: - 時間線（快照驅動：entry 恆為目前快照，policy .never
// ——App 側快照變更時以 WidgetCenter.reloadAllTimelines 主動
// 刷新，擴展不自行輪詢）

struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context,
                     completion: @escaping (SnapshotEntry) -> Void) {
        completion(SnapshotEntry(date: Date(), snapshot: SharedStore.read()))
    }

    func getTimeline(in context: Context,
                     completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let entry = SnapshotEntry(date: Date(), snapshot: SharedStore.read())
        completion(Timeline(entries: [entry], policy: .never))
    }
}

// MARK: - 調音小組件（快速視圖）

struct TunerWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TunerWidget", provider: SnapshotProvider()) { entry in
            TunerWidgetView(entry: entry)
        }
        .configurationDisplayName("LAURENT 調音")
        .description("目前樂器與收藏一瞥即達，點按直達調音頁。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct TunerWidgetView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: "tuningfork")
                    .font(.system(size: 11, weight: .bold))
                Text(entry.snapshot.tunerLabel)
                    .font(.system(size: 11, weight: .bold))
                    .tracking(1.2)
                Spacer()
                Text("LAURENT")
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .tracking(1.5)
                    .opacity(0.55)
            }
            .foregroundStyle(Color(red: 0.04, green: 0.52, blue: 1.0))

            Text(entry.snapshot.instrumentName)
                .font(.system(size: family == .systemMedium ? 19 : 17, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            Text("\(entry.snapshot.instrumentKey) · \(entry.snapshot.a4Text)")
                .font(.system(size: 12, weight: .medium))
                .opacity(0.65)
                .lineLimit(1)

            if family == .systemMedium, !entry.snapshot.favoriteNames.isEmpty {
                HStack(spacing: 5) {
                    // 【邏輯補查】身分改序號：顯示名可重複
                    // （兩件同名自訂樂器同入收藏），以字串
                    // 本身為 id 時 ForEach 身分碰撞、行為未
                    // 定義；序號身分與寫入順序穩定對應。
                    ForEach(Array(entry.snapshot.favoriteNames.enumerated()),
                            id: \.offset) { _, name in
                        Text(name)
                            .font(.system(size: 10.5, weight: .semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.14), in: Capsule())
                    }
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(for: .widget) {
            Color(red: 0.07, green: 0.07, blue: 0.09)
        }
        .foregroundStyle(.white)
        .widgetURL(URL(string: "laurent-acoustic://tuner"))
    }
}

// MARK: - 節拍器小組件（BPM 快速啟動）

struct MetronomeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MetronomeWidget", provider: SnapshotProvider()) { entry in
            MetronomeWidgetView(entry: entry)
        }
        .configurationDisplayName("LAURENT 節拍")
        .description("目前 BPM 與拍號，點 START 直達節拍器並開始。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct MetronomeWidgetView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Image(systemName: "metronome")
                        .font(.system(size: 11, weight: .bold))
                    Text(entry.snapshot.metronomeLabel)
                        .font(.system(size: 11, weight: .bold))
                        .tracking(1.2)
                }
                .foregroundStyle(Color(red: 0.04, green: 0.52, blue: 1.0))

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(entry.snapshot.bpm)")
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text("BPM")
                        .font(.system(size: 12, weight: .semibold))
                        .opacity(0.6)
                }

                Text("\(entry.snapshot.timeSignature) · \(entry.snapshot.timbreName)")
                    .font(.system(size: 12, weight: .medium))
                    .opacity(0.65)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }

            if family == .systemMedium {
                Spacer(minLength: 0)
                startLink
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(for: .widget) {
            Color(red: 0.07, green: 0.07, blue: 0.09)
        }
        .foregroundStyle(.white)
        .widgetURL(URL(string: "laurent-acoustic://metronome"))
        .overlay(alignment: .bottomTrailing) {
            if family == .systemSmall {
                startLink
            }
        }
    }

    private var startLink: some View {
        Link(destination: URL(string: "laurent-acoustic://metronome/start")!) {
            HStack(spacing: 4) {
                Image(systemName: "play.fill")
                    .font(.system(size: 10, weight: .bold))
                Text("START")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.8)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(red: 0.04, green: 0.52, blue: 1.0), in: Capsule())
        }
    }
}

// MARK: - 節拍器 Live Activity（鎖屏＋靈動島）

struct MetronomeLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MetronomeActivityAttributes.self) { context in
            // 鎖屏／橫幅面：BPM 大字＋拍號＋拍點列。
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.state.isCountIn ? context.state.countInText : context.state.titleText)
                        .font(.system(size: 11, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(Color(red: 0.04, green: 0.52, blue: 1.0))
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(context.state.bpm)")
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text(context.state.tempoText.isEmpty
                             ? "BPM · \(context.state.timeSignature)"
                             : "BPM · \(context.state.timeSignature) · \(context.state.tempoText)")
                            .font(.system(size: 13, weight: .semibold))
                            .opacity(0.65)
                    }
                }
                Spacer()
                beatDots(state: context.state, dotSize: 11)
            }
            .padding(16)
            .activityBackgroundTint(Color(red: 0.07, green: 0.07, blue: 0.09))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(context.state.bpm)")
                            .font(.system(size: 26, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text(context.state.tempoText.isEmpty
                             ? "BPM"
                             : "BPM · \(context.state.tempoText)")
                            .font(.system(size: 10, weight: .semibold))
                            .opacity(0.6)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(context.state.timeSignature)
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                        Text(context.state.isCountIn ? context.state.countInText : context.state.beatText)
                            .font(.system(size: 10, weight: .semibold))
                            .opacity(0.6)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    beatDots(state: context.state, dotSize: 9)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 4)
                }
            } compactLeading: {
                Image(systemName: "metronome")
                    .foregroundStyle(Color(red: 0.04, green: 0.52, blue: 1.0))
            } compactTrailing: {
                Text("\(context.state.bpm)")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .monospacedDigit()
            } minimal: {
                Image(systemName: "metronome")
                    .foregroundStyle(Color(red: 0.04, green: 0.52, blue: 1.0))
            }
            .keylineTint(Color(red: 0.04, green: 0.52, blue: 1.0))
        }
    }

    /// 拍點列：目前拍亮藍（預備拍琥珀）、已過拍半亮、未到拍暗。
    private func beatDots(state: MetronomeActivityAttributes.ContentState,
                          dotSize: CGFloat) -> some View {
        HStack(spacing: 6) {
            ForEach(0..<max(1, state.beatsInBar), id: \.self) { index in
                Circle()
                    .fill(dotColor(state: state, index: index))
                    .frame(width: dotSize, height: dotSize)
            }
        }
    }

    private func dotColor(state: MetronomeActivityAttributes.ContentState,
                          index: Int) -> Color {
        if index == state.beat - 1 {
            return state.isCountIn
                ? Color(red: 1.0, green: 0.62, blue: 0.04)
                : Color(red: 0.04, green: 0.52, blue: 1.0)
        }
        return Color.white.opacity(index < state.beat - 1 ? 0.45 : 0.18)
    }
}
