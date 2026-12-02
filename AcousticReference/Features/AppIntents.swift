import AppIntents
import Foundation

/// App Intents／Siri／快捷指令（返修批 16）：開始／停止
/// 節拍器（BPM 參數）、播放／停止 Drone（音名參數）、打
/// 開調音器／節拍器頁。經 AppShortcutsProvider 暴露給
/// Siri、快捷指令 App 與 Spotlight，觸發短語含繁中與英
/// 文。
///
/// 路由紀律（任務書）：不另起第二套狀態機——Intent 只把
/// 動作投遞給 AppIntentCoordinator，實際執行在
/// ContentView.executeIntentAction，與小組件深連結
/// （handleDeepLink）走同一套：切頁＝store.appMode、節
/// 拍器＝MetronomeViewModel、Drone＝DroneEngine。
/// 執行路徑依賴 ContentView 持有的 ViewModel／引擎，故
/// 全部 Intent 設 openAppWhenRun＝true（App 被喚起後執
/// 行）；冷啟動時 Intent 先於 ContentView 出現，pending
/// 由 onAppear 排空、運行中由 onChange 即時執行，兩路
/// 皆收斂到同一執行函數。
///
/// 文案本地化（返修批17・#9）：標題／說明／參數名為
/// LocalizedStringResource 字面量（繁中為鍵），經 App
/// 目標的 Localizable.strings（8 語）由系統依裝置語言
/// 渲染；AppShortcuts 觸發短語維持繁中＋英文（短語屬
/// 語音觸發面，不經 .strings）。注意系統層文案跟隨裝
/// 置語言、非 App 內 L10n 選擇，兩套機制分工不同。
///
/// 【返修批20 更正・CI run #70 實證】title／
/// description／openAppWhenRun 原寫 stored static
/// var，Swift 6 嚴格併發判 nonisolated global shared
/// mutable state（18 處 error）。改為計算屬性（蘋果
/// AppIntents 定式）：回傳值逐字不變、協定要求本為
/// get-only，語義等價。
enum PendingAppAction: Equatable {
    case startMetronome(bpm: Int?)
    case stopMetronome
    case playDrone(midi: Int)
    case stopDrone
    case openTuner
    case openMetronome
}

/// Intent 動作收件匣：單例 ObservableObject，Intent 側
/// 寫入 pending，ContentView 側觀察並執行後清空。
@MainActor
final class AppIntentCoordinator: ObservableObject {
    static let shared = AppIntentCoordinator()
    @Published var pending: PendingAppAction?
    private init() {}
}

// MARK: - 節拍器

struct StartMetronomeIntent: AppIntent {
    static var title: LocalizedStringResource { "開始節拍器" }
    static var description: IntentDescription { IntentDescription("開啟節拍器並開始播放，可指定 BPM。") }
    static var openAppWhenRun: Bool { true }

    @Parameter(title: "BPM", description: "每分鐘拍數（20–300）")
    var bpm: Int?

    @MainActor
    func perform() async throws -> some IntentResult {
        AppIntentCoordinator.shared.pending = .startMetronome(bpm: bpm)
        return .result()
    }
}

struct StopMetronomeIntent: AppIntent {
    static var title: LocalizedStringResource { "停止節拍器" }
    static var description: IntentDescription { IntentDescription("停止節拍器播放。") }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        AppIntentCoordinator.shared.pending = .stopMetronome
        return .result()
    }
}

// MARK: - Drone

struct PlayDroneIntent: AppIntent {
    static var title: LocalizedStringResource { "播放基準音" }
    static var description: IntentDescription { IntentDescription("播放指定音名的持續基準音（Drone）。") }
    static var openAppWhenRun: Bool { true }

    @Parameter(title: "音名", description: "如 A4、C#3、Eb4", default: "A4")
    var note: String

    @MainActor
    func perform() async throws -> some IntentResult {
        // 解析走既有 PitchMath（非法字串回 69＝A4，與調音
        // 頁鎖定解析同源，不另寫解析器）。
        let midi = PitchMath.midi(noteString: note)
        AppIntentCoordinator.shared.pending = .playDrone(midi: midi)
        return .result()
    }
}

struct StopDroneIntent: AppIntent {
    static var title: LocalizedStringResource { "停止基準音" }
    static var description: IntentDescription { IntentDescription("停止基準音（Drone）播放。") }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        AppIntentCoordinator.shared.pending = .stopDrone
        return .result()
    }
}

// MARK: - 開頁

struct OpenTunerIntent: AppIntent {
    static var title: LocalizedStringResource { "打開調音器" }
    static var description: IntentDescription { IntentDescription("開啟 App 並切換到調音器頁。") }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        AppIntentCoordinator.shared.pending = .openTuner
        return .result()
    }
}

struct OpenMetronomeIntent: AppIntent {
    static var title: LocalizedStringResource { "打開節拍器" }
    static var description: IntentDescription { IntentDescription("開啟 App 並切換到節拍器頁。") }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        AppIntentCoordinator.shared.pending = .openMetronome
        return .result()
    }
}

// MARK: - 快捷指令暴露

/// 暴露給 Siri／快捷指令／Spotlight 的預置快捷：短語含
/// 繁中與英文、皆帶 applicationName 佔位（系統要求）。
struct AcousticShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartMetronomeIntent(),
            phrases: [
                "用 \(.applicationName) 開始節拍器",
                "Start the metronome in \(.applicationName)"
            ],
            shortTitle: "開始節拍器",
            systemImageName: "metronome")
        AppShortcut(
            intent: StopMetronomeIntent(),
            phrases: [
                "用 \(.applicationName) 停止節拍器",
                "Stop the metronome in \(.applicationName)"
            ],
            shortTitle: "停止節拍器",
            systemImageName: "metronome")
        AppShortcut(
            intent: PlayDroneIntent(),
            phrases: [
                "用 \(.applicationName) 播放基準音",
                "Play a drone in \(.applicationName)"
            ],
            shortTitle: "播放基準音",
            systemImageName: "speaker.wave.2")
        AppShortcut(
            intent: OpenTunerIntent(),
            phrases: [
                "用 \(.applicationName) 打開調音器",
                "Open the tuner in \(.applicationName)"
            ],
            shortTitle: "打開調音器",
            systemImageName: "tuningfork")
    }
}
