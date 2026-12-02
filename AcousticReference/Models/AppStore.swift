import Foundation
import SwiftUI
import UIKit
import WidgetKit

/// App 模式（母本 state.mode 的 tuner/metro 子集）。階段 3 時以
/// ContentView 的 UserDefaults 佔位鍵保存，階段 4 起歸 AppStore
/// 統一落盤（遷移見 AppStore.migratedSnapshot）。
enum AppMode: String, Codable, Sendable {
    case tuner
    case metronome
    /// 同屏（母本 mode "dual"，頂欄 btnModeDual，行 5209）：
    /// 調音與節拍器雙面板同時在場（各自緊湊形態）。階段 7
    /// 驗收審計發現前段漏項、就地補齊（DualModeView）；rawValue
    /// 與母本 settings.mode 的 "dual" 一致，備份匯入直通。
    case dual
}

/// 主顯示音名模式（母本 profile.pitchMode，行 6223）：written 記譜／
/// concert 實音；母本預設 "written"。
enum PitchMode: String, Codable, Sendable {
    case written
    case concert
}

/// 調音主顯示模式（頻閃主模式段，Laurent 2026-11-26 定版）：
/// strobe 頻閃為預設主模式、needle 錶盤指針為輔助；母本無此
/// 概念（母本只有錶盤），屬原生版新增的顯示層偏好，不影響
/// 檢測與判準。state-v1 缺此欄時預設 strobe。
enum TunerDisplayMode: String, Codable, Sendable {
    case strobe
    case needle
}

/// 外觀主題偏好（補強段：樂池暗紅為第三態）。母本主題為
/// 深／淺＋隨系統三態（profile.theme），原生版在其上加 .pit
/// 樂池暗紅（近黑底＋暗紅前景、低亮度護夜視，母本無此態）。
/// 正式選擇 UI 屬階段 5 設定頁；本段先打通主題值與全 App
/// 渲染，過渡期經診斷頁的外觀 Picker 可達。缺欄預設 .system
/// （與母本「主題隨系統」預設一致）。
enum AppTheme: String, Codable, Sendable, CaseIterable {
    case system
    case light
    case dark
    /// 樂池暗紅：系統層強制深色（材質／選單／彈窗走深色渲染），
    /// 品牌 token 改走 TunerTheme 的 pit 調色盤。
    case pit
    /// 自訂背景（裝機返修批補齊，母本 themeMode=custom）：
    /// 純色漸層或自選圖片作頁面背景，淺／深 token 由背景
    /// 亮度自動判定（母本 hexLuminance／圖片亮度分析同義）。
    /// 系統層 forcedColorScheme 須隨判定走，故根視圖改用
    /// AppStore.effectiveForcedColorScheme，本屬性對 custom
    /// 回 nil（不干預）僅作保底。
    case custom

    /// 套到根視圖的 preferredColorScheme（system 為 nil＝不干預）。
    var forcedColorScheme: ColorScheme? {
        switch self {
        case .system, .custom: return nil
        case .light: return .light
        case .dark, .pit: return .dark
        }
    }

    /// 顯示名走 L10n（階段 5）：system／pit 為原生專屬字串
    /// （supplement），light／dark 為母本字典鍵。
    var displayName: String {
        switch self {
        case .system: return L10n.t("跟随系统")
        case .light: return L10n.t("浅色")
        case .dark: return L10n.t("深色")
        case .pit: return L10n.t("乐池暗红")
        case .custom: return L10n.t("自定义")
        }
    }
}

/// 收藏切換結果（母本 toggleFavoriteInstrument，行 6769）：
/// 加入／移除／因「至少保留 1 個」被拒。
enum FavoriteToggleOutcome: Sendable {
    case added
    case removed
    case rejectedMinimum
}

/// 逐欄容錯解碼（返修批7・C1／C2）：decodeIfPresent 在欄位
/// 「存在但型別不符」或枚舉 rawValue 無法識別時是 throw 的，
/// 舊版 AppStateFile／TunerSettings／MetronomeSettings 皆以
/// try decodeIfPresent 逐欄解碼——單一壞欄即整份解碼失敗、
/// 全設定靜默歸零。此 helper 把失敗收斂為 nil（呼叫端退該
/// 欄預設），只有容器本身建不起來才 throw。
extension KeyedDecodingContainer {
    func tolerantDecodeIfPresent<T: Decodable>(
        _ type: T.Type, forKey key: Key
    ) -> T? {
        (try? decodeIfPresent(type, forKey: key)) ?? nil
    }
}

/// 逐筆容錯包裝（返修批7・C13）：陣列元素逐筆嘗試解碼，
/// 壞一筆只丟該筆（value 為 nil），不拖垮整個陣列。
private struct TolerantElement<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

/// 落盤快照（state-v1.json 的形狀）。逐欄容錯解碼＋預設值：
/// 任一欄缺失或型別漂移只退回該欄預設，不整份丟棄。
private struct AppStateFile: Codable {
    var version: Int = 1
    var tunerSettings: TunerSettings = TunerSettings()
    var pitchMode: PitchMode = .written
    var selectedInstrumentId: String = "alto_sax"
    var favoriteInstrumentIds: [String] = ["alto_sax", "piano", "violin"]
    var customInstruments: [Instrument] = []
    var droneTimbre: DroneTimbre = .oboe
    var droneFollow: Bool = false
    var metronomeSettings: MetronomeSettings = MetronomeSettings()
    var metronomeUserPresets: [MetronomePreset] = []
    var appMode: String = AppMode.tuner.rawValue
    var guzhengFavMigrationDone: Bool = false
    /// 【返修批9】預設顯示模式改指針的一次性遷移旗標：
    /// 舊檔缺欄＝未遷移，載入時把 tunerDisplayMode 強制
    /// 改為 .needle 一次（Laurent：頻閃有些人看不懂）；
    /// 遷移後用戶手動改回頻閃會被尊重。
    var displayModeV9Migrated: Bool = false
    /// 【返修批15】自動麥克風預設改開啟的一次性遷移旗
    /// 標：舊檔缺欄＝未遷移，載入時把 autoMicOnEnter
    /// 強制改為 true 一次（Laurent 2026-12-02 指示：
    /// 默認開啟 App 即自動開麥克風）；遷移後用戶手動
    /// 關閉被尊重（旗標已立、不再干預）。
    var autoMicDefaultV15Migrated: Bool = false
    var tunerDisplayMode: TunerDisplayMode = .needle
    var themePreference: AppTheme = .system
    // 階段 5 新增欄（缺欄退母本預設，舊檔無痛遷移）：
    /// 顯示語言（母本 state.lang，預設 zh-TW）。
    var language: AppLanguage = .zhTW
    /// 玻璃不透明度（母本 state.glassAlpha，8–96、預設 50）。
    var glassOpacity: Int = 50
    /// 預設啟動主樂器（母本 profile.primaryInstId）：舊檔缺欄時
    /// 以當時 selectedInstrumentId 為遷移預設（見 AppStore.init
    /// 的遷移註記），不改變既有啟動選中行為。
    var primaryInstrumentId: String = "alto_sax"
    /// 自動開啟麥克風（母本 profile.autoMicOnEnter）。
    /// 【返修批15】預設改 true：Laurent 2026-12-02 指示
    /// 「默認開啟 App 就自動打開麥克風」，覆蓋母本預設
    /// false；存量檔的一次性翻轉見 autoMicDefaultV15-
    /// Migrated 遷移。
    var autoMicOnEnter: Bool = true
    /// 節拍器預設參數（母本 profile 的 defaultBpm 等五欄的整體
    /// 快照）：nil = 用戶未按過「設為默認」，啟動沿用上次值。
    var metronomeDefault: MetronomeSettings? = nil
    // 裝機返修批新增欄（自訂背景，母本 profile 三欄同名同義；
    // 缺欄退空值，舊檔無痛遷移）：
    /// 背景種類：""／"color"／"image"（母本 bgKind 原值）。
    var bgKind: String = ""
    /// 純色背景色票（母本 bgColor，#RRGGBB；"" = 未設）。
    var bgColor: String = ""
    /// 自選背景圖（母本 customBgDataUrl 的原生形：圖片 Data；
    /// 選圖時已縮放至長邊 ≤1600 並轉 JPEG，落盤體積可控）。
    var customBgData: Data? = nil

    private enum CodingKeys: String, CodingKey {
        case version, tunerSettings, pitchMode, selectedInstrumentId
        case favoriteInstrumentIds, customInstruments, droneTimbre
        case droneFollow, metronomeSettings, metronomeUserPresets
        case appMode, guzhengFavMigrationDone, tunerDisplayMode
        case displayModeV9Migrated
        case autoMicDefaultV15Migrated
        case themePreference
        case language, glassOpacity, primaryInstrumentId
        case autoMicOnEnter, metronomeDefault
        case bgKind, bgColor, customBgData
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // 【返修批7・C1】全欄改 tolerantDecodeIfPresent：舊版
        // try decodeIfPresent 遇型別不符即 throw，單一壞欄拖
        // 垮全檔（註解宣稱的逐欄回退此前並未成立）。巢狀設定
        // （tunerSettings／metronomeSettings）各自內部亦已逐
        // 欄容錯＋鉗制，整體只在容器建立失敗時才 throw。
        version = c.tolerantDecodeIfPresent(Int.self, forKey: .version) ?? 1
        tunerSettings = c.tolerantDecodeIfPresent(TunerSettings.self, forKey: .tunerSettings) ?? TunerSettings()
        pitchMode = c.tolerantDecodeIfPresent(PitchMode.self, forKey: .pitchMode) ?? .written
        selectedInstrumentId = c.tolerantDecodeIfPresent(String.self, forKey: .selectedInstrumentId) ?? "alto_sax"
        favoriteInstrumentIds = c.tolerantDecodeIfPresent([String].self, forKey: .favoriteInstrumentIds)
            ?? ["alto_sax", "piano", "violin"]
        // 自訂樂器逐筆容錯（C13）：壞一筆只丟該筆，不整陣列
        // 歸零；id 去重／音域健全化在 AppStore.init 統一做。
        customInstruments = c.tolerantDecodeIfPresent(
            [TolerantElement<Instrument>].self, forKey: .customInstruments
        )?.compactMap(\.value) ?? []
        droneTimbre = c.tolerantDecodeIfPresent(DroneTimbre.self, forKey: .droneTimbre) ?? .oboe
        droneFollow = c.tolerantDecodeIfPresent(Bool.self, forKey: .droneFollow) ?? false
        metronomeSettings = c.tolerantDecodeIfPresent(MetronomeSettings.self, forKey: .metronomeSettings)
            ?? MetronomeSettings()
        // 【全邏輯複查・低】用戶預置改逐筆容錯（與自訂樂
        // 器 C13 同式）：舊版整陣列解碼，一筆格式漂移即
        // 全陣列歸零且被 init 末尾 persist 永久化。
        metronomeUserPresets = c.tolerantDecodeIfPresent(
            [TolerantElement<MetronomePreset>].self, forKey: .metronomeUserPresets
        )?.compactMap(\.value) ?? []
        appMode = c.tolerantDecodeIfPresent(String.self, forKey: .appMode) ?? AppMode.tuner.rawValue
        guzhengFavMigrationDone = c.tolerantDecodeIfPresent(Bool.self, forKey: .guzhengFavMigrationDone) ?? false
        displayModeV9Migrated = c.tolerantDecodeIfPresent(Bool.self, forKey: .displayModeV9Migrated) ?? false
        autoMicDefaultV15Migrated = c.tolerantDecodeIfPresent(Bool.self, forKey: .autoMicDefaultV15Migrated) ?? false
        tunerDisplayMode = c.tolerantDecodeIfPresent(TunerDisplayMode.self, forKey: .tunerDisplayMode) ?? .needle
        themePreference = c.tolerantDecodeIfPresent(AppTheme.self, forKey: .themePreference) ?? .system
        language = c.tolerantDecodeIfPresent(AppLanguage.self, forKey: .language) ?? .zhTW
        glassOpacity = min(96, max(8, c.tolerantDecodeIfPresent(Int.self, forKey: .glassOpacity) ?? 50))
        primaryInstrumentId = c.tolerantDecodeIfPresent(String.self, forKey: .primaryInstrumentId)
            ?? selectedInstrumentId
        autoMicOnEnter = c.tolerantDecodeIfPresent(Bool.self, forKey: .autoMicOnEnter) ?? true
        metronomeDefault = c.tolerantDecodeIfPresent(MetronomeSettings.self, forKey: .metronomeDefault)
        bgKind = c.tolerantDecodeIfPresent(String.self, forKey: .bgKind) ?? ""
        bgColor = c.tolerantDecodeIfPresent(String.self, forKey: .bgColor) ?? ""
        customBgData = c.tolerantDecodeIfPresent(Data.self, forKey: .customBgData)
    }
}

/// 單一持久化數據層（規格書階段 4）：設定、收藏、自訂樂器、Drone
/// 偏好、節拍器設定與自訂預置、App 模式，統一由此管理與落盤，
/// 取代階段 3 的 MetronomeStore 佔位與 ContentView 的 mode 佔位鍵。
///
/// 落盤格式：Application Support/AcousticReference/state-v1.json，
/// 單一 JSON 文件（AppStateFile，version 1），變更即存（原子寫入
/// .atomic），啟動同步載入。寫入頻率與母本 localStorage 同步存檔
/// 同級（每次狀態變更一次小檔寫入）。
///
/// 隔離設計：@MainActor 單例式 store，所有 @Published 變更只在主
/// 線程發生；落盤為同步小檔 I/O（數 KB），不引入背景佇列與跨域
/// 傳遞。引擎側（AudioEngine／MetronomeEngine／DroneEngine）不直接
/// 持有 store，由 ContentView 以 onChange 單向同步（store 為唯一
/// 真源），避免循環依賴與雙寫。
@MainActor
final class AppStore: ObservableObject {
    // MARK: - 落盤狀態（didSet 即存）

    @Published var tunerSettings = TunerSettings() { didSet { persist() } }
    @Published var pitchMode: PitchMode = .written { didSet { persist() } }
    @Published var selectedInstrumentId = "alto_sax" { didSet { persist() } }
    @Published var favoriteInstrumentIds: [String] = [] { didSet { persist() } }
    @Published var customInstruments: [Instrument] = [] { didSet { persist() } }
    @Published var droneTimbre: DroneTimbre = .oboe { didSet { persist() } }
    @Published var droneFollow = false { didSet { persist() } }
    @Published var metronomeSettings = MetronomeSettings() { didSet { persist() } }
    @Published var metronomeUserPresets: [MetronomePreset] = [] { didSet { persist() } }
    @Published var appMode: AppMode = .tuner { didSet { persist() } }
    /// 調音主顯示模式（頻閃／指針）：純顯示偏好，引擎不感知。
    /// 【返修批9】預設改指針（Laurent：頻閃有些人看不懂）；
    /// 頻閃保留為可選模式，設定不變。
    @Published var tunerDisplayMode: TunerDisplayMode = .needle { didSet { persist() } }
    /// 外觀主題偏好（補強段）：system／light／dark／pit 四態。
    @Published var themePreference: AppTheme = .system { didSet { persist() } }
    /// 顯示語言（階段 5）：唯一真源；ContentView 的 onChange
    /// 單向同步進 L10n 服務（init 內另有一次同步，保證首幀正確）。
    @Published var language: AppLanguage = .zhTW { didSet { persist() } }
    /// 玻璃不透明度（階段 5）：8–96、預設 50；didSet 鉗制並落盤，
    /// 全 App 玻璃材質經 GlassBackground 修飾器讀此值。
    @Published var glassOpacity: Int = 50 {
        didSet {
            let clamped = min(96, max(8, glassOpacity))
            if clamped != glassOpacity { glassOpacity = clamped }
            persist()
        }
    }
    /// 預設啟動主樂器（階段 5，母本 profile.primaryInstId）：
    /// 變更入口為 setPrimaryInstrument（連動選樂器與收藏）。
    @Published var primaryInstrumentId = "alto_sax" { didSet { persist() } }
    /// 自動開啟麥克風（階段 5，母本 profile.autoMicOnEnter）。
    /// 【返修批15】初始值改 true 與快照預設齊平（Laurent
    /// 2026-12-02 指示）；init 隨即以快照值覆寫。
    @Published var autoMicOnEnter = true { didSet { persist() } }
    /// 節拍器預設參數快照（階段 5）：nil = 未設定（啟動沿用
    /// 上次值）；非 nil 時 ContentView 啟動以此播種 ViewModel
    /// （對齊母本啟動套用 profile 默認的語義）。
    @Published var metronomeDefault: MetronomeSettings? = nil { didSet { persist() } }
    /// 自訂背景三欄（裝機返修批，母本 bgKind／bgColor／
    /// customBgDataUrl）：bgKind 為 ""／"color"／"image"；
    /// 僅 themePreference == .custom 時生效（母本同：背景
    /// 只在 custom 模式渲染，其他模式保留值不顯示）。
    @Published var bgKind: String = "" { didSet { persist() } }
    @Published var bgColorHex: String = "" { didSet { persist() } }
    @Published var customBgData: Data? = nil { didSet { persist() } }

    /// 待確認的備份匯入計劃（階段 8）：檔案選取／分享表單入的
    /// 備份先組裝成 plan 掛在此處，ContentView 以 sheet 呈現
    /// 確認畫面，用戶按下匯入才 applyImport；不落盤（AppStateFile
    /// 不含此欄，persist 的顯式組裝天然不寫它）。
    @Published var pendingImportPlan: BackupImporter.ImportPlan?

    /// 選樂器脈衝：每次 selectInstrument 呼叫 +1（含同名重選——
    /// 母本 selectInstrument 連重選也清鎖定與軌跡，行 8485）。
    /// TunerViewModel 訂閱此脈衝執行選樂器副作用；不落盤。
    @Published private(set) var selectionPulse = 0

    /// 選樂器入口（母本 selectInstrument）：設定選中 id 並發脈衝。
    func selectInstrument(id: String) {
        selectedInstrumentId = id
        selectionPulse += 1
    }

    /// 設定預設啟動主樂器（母本偏好頁主樂器 select 的 handler，
    /// 行 6949）：寫入 primary、即選中該樂器、未收藏則插入
    /// 收藏首位。偏好頁以交易式草稿操作，「完成」時才呼叫此
    /// 入口（母本為即時套用＋取消回滾，淨效果相同、時機差異
    /// 見階段 5 報告）。
    func setPrimaryInstrument(id: String) {
        primaryInstrumentId = id
        selectInstrument(id: id)
        if !favoriteInstrumentIds.contains(id) {
            favoriteInstrumentIds.insert(id, at: 0)
        }
    }

    /// 將目前節拍器參數設為預設（母本 btnSaveCurrentMetroAsDefault）：
    /// 存整份設定快照（countIn 本就不落盤，Codable 已排除）。
    func setMetronomeDefault(_ settings: MetronomeSettings) {
        metronomeDefault = settings
    }

    /// 偏好頁摘要（母本 profMetroSummaryText）：「默认：」前綴
    /// （字典前綴鍵）＋ BPM · 拍號 · 音色本地化名。有預設顯示
    /// 預設值、無預設顯示出廠默認（120 · 4/4 · 木魚）——母本
    /// 摘要恆顯示 profile 現值，原生以 metronomeDefault ??
    /// 出廠值等價呈現。static 版供設定頁草稿摘要共用。
    static func metroSummaryText(for settings: MetronomeSettings?) -> String {
        let s = settings ?? MetronomeSettings()
        return L10n.t("默认：") + "\(s.bpm) BPM · \(s.beatsPerBar)/\(s.beatUnit) · "
            + L10n.t(s.timbre.sourceName)
    }

    var metronomeDefaultSummary: String {
        Self.metroSummaryText(for: metronomeDefault)
    }

    // MARK: - 自訂背景（裝機返修批，母本 themeMode=custom）

    /// 目前背景 payload（僅 .custom 模式由 resolvedTheme 採用）。
    var customBackgroundPayload: TunerTheme.CustomBackground? {
        switch bgKind {
        case "color":
            guard let hex = Self.parseHexColor(bgColorHex) else { return nil }
            return .color(hex)
        case "image":
            guard let customBgData else { return nil }
            return .image(customBgData)
        default:
            return nil
        }
    }

    /// 背景亮度判定（返修批4：相對亮度 > 0.18 → 淺色底深字，
    /// 否則深色底白字；0.18 為黑白字對比交叉點。舊閾值 0.62
    /// 配線性加權把中灰誤判深色，實機白字糊在灰底上）。
    /// 無背景可判時回深色側（保守，與母本 custom 未設背景
    /// 的深色底一致）。
    var customBackgroundIsLight: Bool {
        switch bgKind {
        case "color":
            guard let hex = Self.parseHexColor(bgColorHex) else { return false }
            return Self.hexLuminance(hex) > 0.18
        case "image":
            guard let customBgData,
                  let lum = Self.imageLuminance(customBgData) else { return false }
            return lum > 0.18
        default:
            return false
        }
    }

    /// 根視圖 preferredColorScheme：custom 時隨背景判定，
    /// 其餘沿 AppTheme.forcedColorScheme。
    var effectiveForcedColorScheme: ColorScheme? {
        if themePreference == .custom {
            return customBackgroundIsLight ? .light : .dark
        }
        return themePreference.forcedColorScheme
    }

    /// 全 App 主題解析唯一入口（各頁 body 呼叫，取代散列的
    /// TunerTheme.resolve(preference:system:) 直呼）。
    func resolvedTheme(system: ColorScheme) -> TunerTheme {
        TunerTheme.resolve(preference: themePreference, system: system,
                           customBackground: customBackgroundPayload,
                           customIsLight: customBackgroundIsLight)
    }

    /// 設定純色背景並切到自訂模式（母本在 custom 模式內
    /// 操作背景；原生入口自動切換，免用戶找不到開關）。
    func setCustomBackgroundColor(_ hex: String) {
        bgColorHex = hex
        bgKind = "color"
        themePreference = .custom
    }

    /// 設定圖片背景並切到自訂模式（data 須已縮放編碼，
    /// 由設定頁選圖流程負責）。
    func setCustomBackgroundImage(_ data: Data) {
        customBgData = data
        bgKind = "image"
        themePreference = .custom
    }

    /// 【邏輯補查】只存圖不切主題：選圖讀取在途時用戶
    /// 已切離自訂外觀的競態收尾——圖存底（kind 同步），
    /// 用戶日後切回自訂即見此圖，不反向搶改其主題選擇。
    func storeCustomBackgroundImageData(_ data: Data) {
        customBgData = data
        bgKind = "image"
    }

    func clearCustomBackground() {
        bgKind = ""
        bgColorHex = ""
        customBgData = nil
    }

    /// 純函數（字串→色值），供 nonisolated 的匯入器呼叫，
    /// 故標 nonisolated（CI run #27 實證：否則隔離錯誤）。
    nonisolated static func parseHexColor(_ string: String) -> UInt32? {
        var s = string.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let value = UInt32(s, radix: 16) else { return nil }
        return value
    }

    /// 【返修批4】sRGB 相對亮度（WCAG 式，分段線性化後加權）：
    /// 舊版母本式對 sRGB 原值直接線性加權（#969BA3 式的中灰
    /// 算出 0.61、判深色底白字），實機灰底上白字對比只有
    /// 約 2.8:1——截圖的整頁糊字即由此來。正確的相對亮度
    /// 是對線性化通道加權（同色中灰約 0.33），且黑字與白字
    /// 的對比交叉點在 L ≈ 0.179：L 高於此用深字、低於此用
    /// 白字，任何底色都取對比更好的一側。閾值 0.18 即該
    /// 交叉點（非母本 0.62；母本式為錯誤近似，此處以可讀
    /// 性保證為準覆寫，見返修批4 文件）。
    static func hexLuminance(_ hex: UInt32) -> Double {
        let r = Self.linearize(Double((hex >> 16) & 0xFF) / 255)
        let g = Self.linearize(Double((hex >> 8) & 0xFF) / 255)
        let b = Self.linearize(Double(hex & 0xFF) / 255)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    /// sRGB 通道線性化（WCAG 分段式）。
    private static func linearize(_ c: Double) -> Double {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    /// 圖片平均亮度：縮繪至 16×16，逐像素線性化後平均
    /// 再加權（平均線性值，而非平均 sRGB 後再線性化，
    /// 否則亮暗相抵的高對比照片會被誤判中灰）。
    static func imageLuminance(_ data: Data) -> Double? {
        guard let image = UIImage(data: data), let cg = image.cgImage
        else { return nil }
        var pixels = [UInt8](repeating: 0, count: 16 * 16 * 4)
        guard let ctx = CGContext(
            data: &pixels, width: 16, height: 16, bitsPerComponent: 8,
            bytesPerRow: 16 * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 16, height: 16))
        var rSum = 0.0, gSum = 0.0, bSum = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            rSum += Self.linearize(Double(pixels[i]) / 255)
            gSum += Self.linearize(Double(pixels[i + 1]) / 255)
            bSum += Self.linearize(Double(pixels[i + 2]) / 255)
        }
        let n = Double(16 * 16)
        return 0.2126 * rSum / n + 0.7152 * gSum / n + 0.0722 * bSum / n
    }

    // MARK: - 僅執行期狀態（母本 state 層，不落盤）

    /// 古箏調號（母本 state.guzhengKey，預設 "D"；母本不入 profile，
    /// 重開即回 D，原生版同）。
    @Published var guzhengKey = "D" {
        didSet {
            // 【全邏輯複查・低】調號不落盤，但小組件快照
            // 的調號標籤依賴它：變更時單獨刷新快照，否則
            // 小組件長期顯示舊「1 = X」直到無關的落盤變
            // 更連帶刷新。
            if guzhengKey != oldValue { publishWidgetSnapshot() }
        }
    }

    /// 演奏態附加模式（補強段採納，母本無）：調音頁開關——開啟
    /// 時隱藏輔助列（收藏／A4／目標音／Drone）、主顯示區放大。
    /// 純顯示層的執行期開關，不落盤（重開 App 回預設版面，
    /// 與防誤觸鎖同取捨：避免重啟後停在非預設版面造成困惑）。
    @Published var performanceMode = false

    private var guzhengFavMigrationDone = false
    /// 【返修批9】預設改指針的一次性遷移旗標（見 AppStateFile）。
    private var displayModeV9Migrated = false
    /// 【返修批15】自動麥克風預設改開啟的一次性遷移旗標。
    private var autoMicDefaultV15Migrated = false
    private var loading = true
    /// persist 冪等守衛（返修批 5）：與上次已寫盤內容相同則跳過
    /// 寫入；背景圖分檔的已寫值追蹤（舊版內嵌圖以空 Data 為
    /// 哨兵值，強制首輪 persist 遷移寫檔）。
    private var lastPersistedData: Data? = nil
    private var lastBgDataWritten: Data? = nil

    // MARK: - 檔案位置

    static var stateFileURL: URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("AcousticReference/state-v1.json")
    }

    /// 自訂背景圖分檔（返修批 5）：背景圖 Data 不再內嵌 state
    /// JSON——persist() 在每次任一屬性變更時全量編碼＋原子寫盤，
    /// 內嵌 MB 級圖檔（base64）令每次設定變更都在主線程付出
    /// 百毫秒級編碼＋寫盤成本，是「語言選擇沒反應／反應很慢／
    /// 其他設定也是這樣」的系統性根因。圖檔分離後 state JSON
    /// 回到 KB 級，persist 成本可忽略；圖檔僅在其自身變更時
    /// 寫入／刪除。舊版內嵌值於載入時沿用、首輪 persist 自動
    /// 遷移到分檔。
    static var customBgFileURL: URL {
        stateFileURL.deletingLastPathComponent()
            .appendingPathComponent("custom-bg.bin")
    }

    /// 匯入前快照位置（專屬規範 S-4）。
    static var preImportFileURL: URL {
        stateFileURL.deletingLastPathComponent()
            .appendingPathComponent("state-pre-import.json")
    }

    /// 匯入前快照的背景圖分檔位置（專屬規範 S-4）。
    static var preImportBgFileURL: URL {
        stateFileURL.deletingLastPathComponent()
            .appendingPathComponent("state-pre-import-bg.bin")
    }

    /// 匯入前快照（專屬規範 S-4）：把現行 state 檔複製一
    /// 份（恆留 1 份、覆寫舊份）。persist 為 didSet 同步
    /// 落盤，磁碟態即現行態。還原入口已於返修批17 補完
    /// （restorePreImportSnapshot，入口在設定頁備份組）。
    func savePreImportSnapshot() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: Self.stateFileURL.path) else { return }
        try? fm.removeItem(at: Self.preImportFileURL)
        try? fm.copyItem(at: Self.stateFileURL, to: Self.preImportFileURL)
        // 【全邏輯複查・中】背景圖分檔一併存底：state
        // JSON 內 customBgData 恆為 nil（返修批 5 分檔），
        // 只複製 JSON 的回復底本先天缺背景圖——匯入帶新
        // 圖時舊圖在套用當下即被覆寫銷毀。無圖時清掉舊
        // 存底，避免還原時撿回已不存在的圖。
        try? fm.removeItem(at: Self.preImportBgFileURL)
        if fm.fileExists(atPath: Self.customBgFileURL.path) {
            try? fm.copyItem(at: Self.customBgFileURL,
                             to: Self.preImportBgFileURL)
        }
    }

    /// 匯入前快照是否存在（專屬規範 S-4）：設定頁備份組
    /// 還原入口的顯示門——無存底不顯示，不留死按鈕。
    var hasPreImportSnapshot: Bool {
        FileManager.default.fileExists(atPath: Self.preImportFileURL.path)
    }

    /// 還原匯入前狀態（專屬規範 S-4 補完，返修批17・#1）：
    /// 讀匯入前存底（state JSON＋背景圖分檔）→ applySnapshot
    /// 全量套用（與冷啟動同一路徑）→ persist 一次。存底損
    /// 壞／缺失回 false、零副作用。存底去留：還原後保留不
    /// 刪——還原為冪等操作（重覆還原結果相同），存底語義
    /// 恆為「最近一次匯入前的狀態」；下一次匯入時由
    /// savePreImportSnapshot 自然覆寫、出廠重置時隨既有
    /// 語義一併銷毀。背景已寫值追蹤比照 init 哨兵規則對
    /// 齊，避免收尾 persist 誤判圖已變更。
    @discardableResult
    func restorePreImportSnapshot() -> Bool {
        guard let data = try? Data(contentsOf: Self.preImportFileURL),
              let snapshot = try? JSONDecoder().decode(
                AppStateFile.self, from: data)
        else { return false }
        // 背景圖分檔先行復位：applySnapshot 的背景解析讀
        // customBgFileURL，須先把存底圖搬回原位；無存底
        // 圖時移除現行圖（存底語義即「當時無圖」）。
        let fm = FileManager.default
        try? fm.removeItem(at: Self.customBgFileURL)
        if fm.fileExists(atPath: Self.preImportBgFileURL.path) {
            try? fm.copyItem(at: Self.preImportBgFileURL,
                             to: Self.customBgFileURL)
        }
        loading = true
        applySnapshot(snapshot)
        loading = false
        lastBgDataWritten = snapshot.customBgData != nil
            ? Data() : customBgData
        persist()
        return true
    }

    /// 恢復初始設置（返修批10・Laurent 指示）：全部落盤
    /// 狀態回到出廠預設（AppStateFile() 默認值）——調音設
    /// 定、收藏、自訂樂器、Drone、節拍器設定與預置、外
    /// 觀、語言、玻璃不透明度、自訂背景全數歸零，與全新
    /// 安裝首啟一致（兩遷移旗標直接立起：出廠收藏不含古
    /// 箏、預設顯示本就是指針，遷移皆為空操作，立旗標只
    /// 為狀態等值）。執行期狀態（古箏調號、演奏態）一併
    /// 回預設；匯入前快照（S-4 存底）同步銷毀——其內容
    /// 是重置前狀態，留著等於留一條隱形還原路，與「恢
    /// 復初始」語義不符。選樂器走 selectInstrument 正規
    /// 入口（發脈衝，調音 VM 清鎖定/軌跡如同手動選回）。
    /// 節拍器 VM 的運行時設定不在本店真源內，由呼叫端
    /// （設置頁）在本方法後另以 syncSettingsFromStore
    /// 同步（先停播，見 SettingsView.resetGroup）。
    /// 【返修批17・#6】全程以 loading 批次旗標抑制逐欄
    /// persist 與重複發布（比照 init 的載入做法），結尾
    /// 統一 persist() 一次——舊版約 20 個 @Published 逐
    /// 一賦值、各觸發一次全量編碼＋原子寫盤與全域重繪。
    func resetToFactoryDefaults() {
        loading = true
        var defaults = AppStateFile()
        defaults.guzhengFavMigrationDone = true
        defaults.displayModeV9Migrated = true
        defaults.autoMicDefaultV15Migrated = true
        tunerSettings = defaults.tunerSettings
        pitchMode = defaults.pitchMode
        customInstruments = defaults.customInstruments
        droneTimbre = defaults.droneTimbre
        droneFollow = defaults.droneFollow
        metronomeSettings = defaults.metronomeSettings
        metronomeUserPresets = defaults.metronomeUserPresets
        appMode = AppMode(rawValue: defaults.appMode) ?? .tuner
        tunerDisplayMode = defaults.tunerDisplayMode
        themePreference = defaults.themePreference
        language = defaults.language
        glassOpacity = defaults.glassOpacity
        primaryInstrumentId = defaults.primaryInstrumentId
        autoMicOnEnter = defaults.autoMicOnEnter
        metronomeDefault = defaults.metronomeDefault
        bgKind = defaults.bgKind
        bgColorHex = defaults.bgColor
        customBgData = nil
        guzhengFavMigrationDone = true
        displayModeV9Migrated = true
        autoMicDefaultV15Migrated = true
        favoriteInstrumentIds = defaults.favoriteInstrumentIds
        guzhengKey = "D"
        performanceMode = false
        pendingImportPlan = nil
        selectInstrument(id: defaults.selectedInstrumentId)
        try? FileManager.default.removeItem(at: Self.preImportFileURL)
        try? FileManager.default.removeItem(at: Self.preImportBgFileURL)
        L10n.setLanguage(language)
        // 【返修批17・#6】批次結束：統一 persist 一次（此
        // 次 persist 同時把小組件快照刷新為出廠態）。
        loading = false
        persist()
    }

    // MARK: - 載入與遷移

    init() {
        let snapshot: AppStateFile
        if let loaded = Self.loadStateFile() {
            snapshot = loaded
        } else {
            snapshot = Self.migratedSnapshot()
        }
        applySnapshot(snapshot)

        // 【返修批15・冷啟動首頁】Laurent 2026-12-02 指示：
        // App 打開第一頁恆為調音器——冷啟動一律收斂
        // .tuner，不恢復上次離開時的節拍器頁（覆蓋母本
        // 「模式記憶」在啟動落點上的效果；會話內切換、
        // 小組件深連結的切頁發生在首幀之後，不受影響）。
        appMode = .tuner

        // 背景圖已寫值追蹤（返修批 5）：內嵌舊值以空 Data 哨兵
        // 強制首輪 persist 遷移；分檔載入者即其現值；無圖 nil。
        lastBgDataWritten = snapshot.customBgData != nil ? Data() : customBgData

        loading = false
        persist()
    }

    /// 快照套用（返修批17・#1 自 init 抽出）：把一份
    /// AppStateFile 全量賦值進本 store——背景圖解析、逐欄
    /// 賦值、語言同步、收藏／選中健全化與三項一次性遷移
    /// （古箏收藏／顯示模式／自動麥克風）皆在此，init 冷
    /// 啟動與 S-4 還原共用同一路徑，行為恆一致。呼叫端
    /// 負責 loading 旗標（抑制逐欄 persist）與收尾的單
    /// 次 persist；冷啟動專屬收斂（appMode 恆 .tuner、
    /// 背景已寫值哨兵）不在此段，留在 init。
    private func applySnapshot(_ snapshot: AppStateFile) {
        // 背景圖解析（返修批 5）：新版在分檔 custom-bg.bin；舊版
        // 內嵌於快照者沿用其值，首輪 persist 自動遷移寫檔。
        let resolvedBgData: Data?
        if let inline = snapshot.customBgData {
            resolvedBgData = inline
        } else if let bin = try? Data(contentsOf: Self.customBgFileURL),
                  !bin.isEmpty {
            resolvedBgData = bin
        } else {
            resolvedBgData = nil
        }
        tunerSettings = snapshot.tunerSettings
        pitchMode = snapshot.pitchMode
        customInstruments = Self.sanitizedCustomInstruments(snapshot.customInstruments)
        droneTimbre = snapshot.droneTimbre
        droneFollow = snapshot.droneFollow
        metronomeSettings = snapshot.metronomeSettings
        metronomeUserPresets = snapshot.metronomeUserPresets
        appMode = AppMode(rawValue: snapshot.appMode) ?? .tuner
        tunerDisplayMode = snapshot.tunerDisplayMode
        themePreference = snapshot.themePreference
        language = snapshot.language
        glassOpacity = snapshot.glassOpacity
        primaryInstrumentId = snapshot.primaryInstrumentId
        autoMicOnEnter = snapshot.autoMicOnEnter
        metronomeDefault = snapshot.metronomeDefault
        bgKind = snapshot.bgKind
        bgColorHex = snapshot.bgColor
        customBgData = resolvedBgData
        guzhengFavMigrationDone = snapshot.guzhengFavMigrationDone
        displayModeV9Migrated = snapshot.displayModeV9Migrated
        autoMicDefaultV15Migrated = snapshot.autoMicDefaultV15Migrated
        // 首幀前同步語言進 L10n（其後由 ContentView onChange 維護）。
        L10n.setLanguage(snapshot.language)

        // 收藏／選中樂器健全化：剔除無法解析的 id；收藏為空時回母本
        // 預設 [INSTRUMENTS[0], piano, violin]（createDefaultProfile）。
        // 【全邏輯複查・低】目錄降級（instruments.json 載入
        // 失敗、僅剩兜底樂器）時跳過健全化：否則一次性的
        // 資源故障會把收藏修剪到只剩可解析者、並被 init
        // 末尾 persist 永久寫回。降級態保留存檔原值，運
        // 行期各處以 instrument(id:) ?? builtins[0] 兜底
        // 不崩；目錄恢復後下次啟動照常健全化。
        if InstrumentCatalog.isDegraded {
            favoriteInstrumentIds = snapshot.favoriteInstrumentIds
            selectedInstrumentId = snapshot.selectedInstrumentId
        } else {
            var favorites = snapshot.favoriteInstrumentIds.filter { instrument(id: $0) != nil }
            if favorites.isEmpty {
                favorites = ["alto_sax", "piano", "violin"].filter { instrument(id: $0) != nil }
            }
            favoriteInstrumentIds = favorites
            selectedInstrumentId = instrument(id: snapshot.selectedInstrumentId) != nil
                ? snapshot.selectedInstrumentId
                : InstrumentCatalog.builtins[0].id
            // 主樂器健全化：指向已刪除的自訂樂器時退回目前選中樂器。
            if instrument(id: primaryInstrumentId) == nil {
                primaryInstrumentId = selectedInstrumentId
            }
        }

        // 古箏收藏遷移（母本行 6550，旗標 laurent_fav_guzheng_removed_v1）：
        // 未遷移過且收藏 >1 且含古箏 → 移除一次；其後手動加回保留。
        if !guzhengFavMigrationDone {
            if favoriteInstrumentIds.count > 1,
               favoriteInstrumentIds.contains("guzheng") {
                favoriteInstrumentIds.removeAll { $0 == "guzheng" }
            }
            guzhengFavMigrationDone = true
        }

        // 【返修批9】預設顯示模式改指針的一次性遷移：
        // 未遷移過的存檔（即批9 之前所有安裝）首次載入
        // 強制切到指針一次；遷移後用戶手動改回頻閃會被
        // 尊重（旗標已立、不再干預）。
        if !displayModeV9Migrated {
            tunerDisplayMode = .needle
            displayModeV9Migrated = true
        }

        // 【返修批15】自動麥克風預設改開啟的一次性遷移
        // （Laurent 2026-12-02 指示：默認開啟 App 即自
        // 動開麥克風開始測量）：未遷移過的存檔首次載入
        // 強制改為 true 一次——存量檔裡的 false 是舊預
        // 設寫下的、非用戶手動選擇；遷移後用戶在偏好
        // 頁手動關閉被尊重（旗標已立、不再干預）。啟動
        // 路徑本身不變（ContentView.startMicIfAutoEna-
        // bled → engine.start：未授權時 start 內走系統
        // 權限申請、被拒落 permissionDenied 並在調音頁
        // 提示，不靜默失敗）。
        if !autoMicDefaultV15Migrated {
            autoMicOnEnter = true
            autoMicDefaultV15Migrated = true
        }
    }

    /// 【返修批7・C13】自訂樂器自 state 載入的健全化：解碼層
    /// 已逐筆容錯（壞筆在 AppStateFile 解碼時丟棄），此處再
    /// 擋語義壞筆——id 為空、音域反轉（maxF ≤ minF）整筆跳
    /// 過；id 去重保留首筆（與 instrument(id:) 先到先得的
    /// 解析序一致）。舊版零健全化，重複 id／反轉音域可直達
    /// 目錄解析與引擎音域。
    private static func sanitizedCustomInstruments(
        _ list: [Instrument]
    ) -> [Instrument] {
        var seen = Set<String>()
        return list.filter { inst in
            !inst.id.isEmpty
                && inst.maxFrequency > inst.minFrequency
                && seen.insert(inst.id).inserted
        }
    }

    private static func loadStateFile() -> AppStateFile? {
        let url = stateFileURL
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let decoded = try? JSONDecoder().decode(AppStateFile.self, from: data) {
            return decoded
        }
        // 【返修批7・C1】檔案存在但整體解碼失敗（損壞／非本
        // 格式）：先把原檔改名備份保留證據，再回 nil 走預設
        // ／遷移路徑——舊版直接回 nil，init 末尾的 persist()
        // 隨即以預設值覆寫原檔，損壞前的設定靜默歸零且不可
        // 逆。備份名帶時間戳，多次損壞不互相覆蓋。
        let backupURL = url.deletingLastPathComponent()
            .appendingPathComponent(
                "state-corrupt-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: url, to: backupURL)
        return nil
    }

    /// 階段 3 佔位鍵遷移：MetronomeStore 的兩個 UserDefaults 鍵與
    /// ContentView 的 mode 鍵。僅執行一次（state 文件存在後不再
    /// 走此路徑）。節拍器設定／自訂預置以原 Codable 形狀直讀，
    /// 內容零轉換、零遺失。【返修批7・C12】舊鍵改逐鍵「解碼／
    /// 遷移成功才刪」：舊版末尾無條件刪三鍵，某鍵解碼失敗時
    /// 資料既沒遷走、原鍵又被刪，永久遺失；失敗鍵現保留原鍵
    /// 待下次啟動重試（state 檔一旦寫成，此路徑不再執行，
    /// 保留僅為不刪證據）。
    private static func migratedSnapshot() -> AppStateFile {
        var snapshot = AppStateFile()
        let defaults = UserDefaults.standard
        let decoder = JSONDecoder()
        if let data = defaults.data(forKey: "laurent.metro.settings.v1"),
           let settings = try? decoder.decode(MetronomeSettings.self, from: data) {
            snapshot.metronomeSettings = settings
            defaults.removeObject(forKey: "laurent.metro.settings.v1")
        }
        if let data = defaults.data(forKey: "laurent.metro.userPresets.v1"),
           let presets = try? decoder.decode([MetronomePreset].self, from: data) {
            snapshot.metronomeUserPresets = presets
            defaults.removeObject(forKey: "laurent.metro.userPresets.v1")
        }
        if let mode = defaults.string(forKey: "laurent.app.mode") {
            snapshot.appMode = mode
            defaults.removeObject(forKey: "laurent.app.mode")
        }
        return snapshot
    }

    private func persist() {
        guard !loading else { return }
        var snapshot = AppStateFile()
        snapshot.tunerSettings = tunerSettings
        snapshot.pitchMode = pitchMode
        snapshot.selectedInstrumentId = selectedInstrumentId
        snapshot.favoriteInstrumentIds = favoriteInstrumentIds
        snapshot.customInstruments = customInstruments
        snapshot.droneTimbre = droneTimbre
        snapshot.droneFollow = droneFollow
        snapshot.metronomeSettings = metronomeSettings
        snapshot.metronomeUserPresets = metronomeUserPresets
        snapshot.appMode = appMode.rawValue
        snapshot.guzhengFavMigrationDone = guzhengFavMigrationDone
        snapshot.displayModeV9Migrated = displayModeV9Migrated
        snapshot.autoMicDefaultV15Migrated = autoMicDefaultV15Migrated
        snapshot.tunerDisplayMode = tunerDisplayMode
        snapshot.themePreference = themePreference
        snapshot.language = language
        snapshot.glassOpacity = glassOpacity
        snapshot.primaryInstrumentId = primaryInstrumentId
        snapshot.autoMicOnEnter = autoMicOnEnter
        snapshot.metronomeDefault = metronomeDefault
        snapshot.bgKind = bgKind
        snapshot.bgColor = bgColorHex
        // 背景圖不內嵌（返修批 5）：快照恆寫 nil，圖檔走分檔。
        snapshot.customBgData = nil
        // 背景圖分檔：僅在圖檔本身變更時寫入／刪除。
        // 【返修批7・C8】已寫值改「寫入成功才標記」：舊版
        // try? 寫入後無條件標記，寫入失敗（磁碟滿／權限）
        // 即靜默遺失且永不重試；現失敗時保留未標記，下次
        // persist 以同值再試。刪除分支以「檔已不存在」為
        // 成功判準（本就不存在時 removeItem 報錯屬已達標）。
        if customBgData != lastBgDataWritten {
            let bgURL = Self.customBgFileURL
            if let customBgData {
                try? FileManager.default.createDirectory(
                    at: bgURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                if (try? customBgData.write(to: bgURL, options: [.atomic])) != nil {
                    lastBgDataWritten = customBgData
                }
            } else {
                try? FileManager.default.removeItem(at: bgURL)
                if !FileManager.default.fileExists(atPath: bgURL.path) {
                    lastBgDataWritten = nil
                }
            }
        }
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        // 冪等守衛：內容未變不重寫盤（didSet 連發時的常見情形）。
        if data != lastPersistedData {
            let url = Self.stateFileURL
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // 【返修批7・C8】同上：寫入成功才標記已寫並發布
            // 小組件快照；失敗保留 lastPersistedData 舊值，
            // 下次 persist 自動重試同一內容。
            if (try? data.write(to: url, options: [.atomic])) != nil {
                lastPersistedData = data
            // 【返修批7・F10】小組件快照組裝移入變更分支：
            // 舊版每次 persist 都先組裝快照（多次 L10n 查表
            // ＋樂器名本地化）才在 publish 內做相等守衛——
            // 滑桿拖動 ~60 次/秒 persist 時全數白做。快照的
            // 輸入（選中樂器／A4／收藏／節拍器值／語言）全
            // 為 state 欄位子集且已編入上方 data，data 未變
            // ⇒ 快照必未變，整段跳過與舊行為等價。
                publishWidgetSnapshot()
            }
        }
    }

    // MARK: - 小組件快照（階段 6）

    /// 上次發布的快照（內容未變不重寫、不刷 timeline——
    /// persist 觸發頻率高，快照相關欄位只是其中一小子集）。
    private var lastPublishedSnapshot: WidgetSnapshot?

    /// 自現行狀態組裝快照：顯示字串一律在此依目前語言
    /// 本地化（擴展側不持有字典）；節拍器值取 store 現行
    /// metronomeSettings（ViewModel 變更經防抖回存，與 App
    /// 內顯示收斂一致）。
    private func makeWidgetSnapshot() -> WidgetSnapshot {
        let inst = selectedInstrument
        let a4 = tunerSettings.a4
        let a4Text = a4 == a4.rounded()
            ? "A4 \(Int(a4))"
            : String(format: "A4 %.1f", a4)
        return WidgetSnapshot(
            instrumentName: L10n.localizedName(inst.name),
            instrumentKey: keyLabel(of: inst),
            a4Text: a4Text,
            favoriteNames: favoriteInstrumentIds.prefix(4).compactMap { id in
                instrument(id: id).map { L10n.localizedName($0.name) }
            },
            bpm: metronomeSettings.bpm,
            timeSignature: metronomeSettings.currentSignatureKey,
            timbreName: L10n.t(metronomeSettings.timbre.sourceName),
            tunerLabel: L10n.t("调音"),
            metronomeLabel: L10n.t("节拍"))
    }

    private func publishWidgetSnapshot() {
        let snapshot = makeWidgetSnapshot()
        guard snapshot != lastPublishedSnapshot else { return }
        lastPublishedSnapshot = snapshot
        SharedStore.write(snapshot)
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: - 目錄解析

    /// 母本 allInstruments()：內建（目錄序）＋自訂（新增序）。
    var allInstruments: [Instrument] {
        InstrumentCatalog.builtins + customInstruments
    }

    func instrument(id: String) -> Instrument? {
        customInstruments.first { $0.id == id } ?? InstrumentCatalog.builtin(id: id)
    }

    var selectedInstrument: Instrument {
        instrument(id: selectedInstrumentId) ?? InstrumentCatalog.builtins[0]
    }

    func isFavorite(_ id: String) -> Bool {
        favoriteInstrumentIds.contains(id)
    }

    /// 有效移調：古箏隨目前調號（母本行 8615，選調即改寫
    /// currentInst.trans = GUZHENG_KEY_SEMITONES[key]）。
    func effectiveTransposition(of inst: Instrument) -> Int {
        if inst.isGuzheng {
            return InstrumentCatalog.guzhengKeySemitones[guzhengKey] ?? inst.transposition
        }
        return inst.transposition
    }

    /// 選中樂器的有效檢測音域（供 AudioEngine.range）。
    var effectiveRange: InstrumentRange {
        let inst = selectedInstrument
        return InstrumentRange(
            id: inst.id,
            transposition: effectiveTransposition(of: inst),
            minFrequency: inst.minFrequency,
            maxFrequency: inst.maxFrequency)
    }

    /// 頂行調號標籤（母本行 8498）：古箏顯示目前調號，其餘 keyName。
    func keyLabel(of inst: Instrument) -> String {
        inst.isGuzheng ? "1 = \(guzhengKey)" : inst.keyName
    }

    // MARK: - 收藏（母本 toggleFavoriteInstrument，行 6769）

    @discardableResult
    func toggleFavorite(id: String) -> FavoriteToggleOutcome {
        if favoriteInstrumentIds.contains(id) {
            guard favoriteInstrumentIds.count > 1 else { return .rejectedMinimum }
            favoriteInstrumentIds.removeAll { $0 == id }
            return .removed
        }
        favoriteInstrumentIds.append(id)
        return .added
    }

    /// 收藏步進切換（母本 stepFavoriteInstrument，行 6837，階段 4
    /// 遺留補完）：dir +1 下一個／−1 上一個，環繞；收藏 <2 不動作；
    /// 目前樂器不在收藏中時，+1 自第一個起、−1 自最後一個起
    /// （母本 idx 缺省：dir>0 → −1、dir≤0 → 0，再加 dir 取模）。
    /// 經 selectInstrument 走完整選樂器路徑（清鎖定等副作用）。
    func stepFavoriteInstrument(dir: Int) {
        let favs = favoriteInstrumentIds.filter { instrument(id: $0) != nil }
        guard favs.count >= 2, dir != 0 else { return }
        let step = dir > 0 ? 1 : -1
        var idx = favs.firstIndex(of: selectedInstrumentId)
        if idx == nil { idx = step > 0 ? -1 : 0 }
        let next = favs[(idx! + step + favs.count) % favs.count]
        selectInstrument(id: next)
    }

    /// 收藏拖曳排序提交（母本 wireFavChipDrag 的 drop 提交，
    /// 行 6704）：新序必須是現有收藏的同一集合（防手勢狀態
    /// 漂移寫入異物），不同則忽略；相同不觸發落盤。
    func reorderFavorites(_ newOrder: [String]) {
        guard newOrder.count == favoriteInstrumentIds.count,
              Set(newOrder) == Set(favoriteInstrumentIds),
              newOrder != favoriteInstrumentIds
        else { return }
        favoriteInstrumentIds = newOrder
    }

    // MARK: - 自訂樂器（母本保存處理，行 7836）

    /// 新增或更新一筆自訂樂器，回傳保存後的樂器。換算逐項對照
    /// 母本：en 空 → "Custom"；keyName 空 → `1 = ${NOTE_NAMES[trans 的 pc]}`；
    /// minF = max(20, freqOf440(low)×0.85)、maxF = freqOf440(high)×1.15；
    /// catLabel 恆 "CUSTOM · 自訂樂器"；新 id = `custom_${毫秒時間戳}`。
    @discardableResult
    func saveCustomInstrument(
        editingId: String?, name: String, englishName: String, keyName: String,
        transposition: Int, category: InstrumentCategory,
        lowMidi: Int, highMidi: Int
    ) -> Instrument {
        let trimmedEn = englishName.trimmingCharacters(in: .whitespaces)
        let trimmedKey = keyName.trimmingCharacters(in: .whitespaces)
        let pc = ((transposition % 12) + 12) % 12
        let inst = Instrument(
            id: editingId ?? "custom_\(Int(Date().timeIntervalSince1970 * 1000))",
            category: category,
            categoryLabel: "CUSTOM · 自訂樂器",
            name: name,
            englishName: trimmedEn.isEmpty ? "Custom" : trimmedEn,
            keyName: trimmedKey.isEmpty ? "1 = \(PitchMath.noteNames[pc])" : trimmedKey,
            transposition: transposition,
            minFrequency: max(20, PitchMath.frequency440(midi: Double(lowMidi)) * 0.85),
            maxFrequency: PitchMath.frequency440(midi: Double(highMidi)) * 1.15,
            refTargets: nil, stringNotes: nil,
            isGuzheng: false, isCustom: true)
        if let editingId, let idx = customInstruments.firstIndex(where: { $0.id == editingId }) {
            customInstruments[idx] = inst
        } else {
            customInstruments.append(inst)
        }
        return inst
    }

    /// 刪除自訂樂器（母本 deleteCustomInstrument，行 7693）：連帶移出
    /// 收藏；若為目前選中樂器，選回 INSTRUMENTS[0]。
    func deleteCustomInstrument(id: String) {
        customInstruments.removeAll { $0.id == id }
        favoriteInstrumentIds.removeAll { $0 == id }
        // 收藏最低 1 個不變量（審計修復）：toggleFavorite 有守衛，
        // 刪除路徑此前無——刪掉唯一收藏的自訂樂器會令收藏歸零
        // （運行期收藏列只剩「＋常用」，要下次啟動才回填）。比照
        // init 的空收藏回填預設。
        if favoriteInstrumentIds.isEmpty {
            favoriteInstrumentIds = ["alto_sax", "piano", "violin"]
                .filter { instrument(id: $0) != nil }
        }
        if selectedInstrumentId == id {
            selectInstrument(id: InstrumentCatalog.builtins[0].id)
        }
        // 主樂器懸空清理（審計修復）：被刪樂器若是預設主樂器，
        // primary 此前要等下次啟動的健全化才修正，期間偏好頁
        // 主樂器 Picker 草稿指向不存在的 id（無選中項）。
        if primaryInstrumentId == id {
            primaryInstrumentId = selectedInstrumentId
        }
    }
}
