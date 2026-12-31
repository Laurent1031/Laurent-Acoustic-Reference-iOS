import SwiftUI
import UIKit

/// 頂欄 sheet 種類（ContentView.activeSheet）。
/// 【返修批10】.debug 已撤（Laurent 指示診斷入口直接
/// 去掉，診斷頁 TunerDebugView 一併刪除）。
enum TopSheet: Identifiable {
    case preferences
    case systemSettings
    var id: Self { self }
}

/// App 殼（階段 4）：頂欄（品牌＋調音/節拍分段切換，
/// 對照母本頂欄）＋兩頁保活切換＋節拍器背景膠囊＋螢幕常亮管理。
/// 兩頁以 ZStack 疊放、僅切透明度與命中測試：任一頁的執行期
/// 狀態（調音分析、節拍調度、動畫時鐘）在切頁後不中斷——
/// 對照母本「兩者可同時運行」（節拍器運行時切回調音頁，
/// 節拍器照常發聲、膠囊常駐）。
///
/// 數據流（階段 4 數據層）：AppStore 為唯一真源——啟動時以
/// store 的已存值初始化三個引擎；其後 store 變更經下方 onChange
/// 單向同步進引擎（設定／音域／Drone 上下文與音色），節拍器
/// ViewModel 的持久化出口反向注入 store。mode 自階段 4 起亦
/// 歸 store 落盤（取代階段 3 的 UserDefaults 佔位鍵，已遷移）。
struct ContentView: View {
    @StateObject private var store: AppStore
    @StateObject private var engine: AudioEngine
    @StateObject private var metronomeEngine: MetronomeEngine
    @StateObject private var metronomeViewModel: MetronomeViewModel
    @StateObject private var droneEngine: DroneEngine
    /// 【返修批16】App Intent 收件匣（單例）：Siri／快捷
    /// 指令的動作先投遞至此，ContentView 以 onChange 執
    /// 行、冷啟動以 onAppear 排空（見 executeIntentAction）。
    @ObservedObject private var intentCoordinator = AppIntentCoordinator.shared
    /// 頂欄喚出的 sheet（診斷／偏好／系統設定，階段 5 統一以
    /// item 呈現，避免多個 .sheet 修飾器互相衝突）。
    @State private var activeSheet: TopSheet?
    /// 【邏輯補查・低】匯入確認 sheet 的呈現副本：store
    /// 的 pendingImportPlan 為數據真源，呈現須與
    /// activeSheet 串行（兩個 item-sheet 同帧非 nil 時
    /// SwiftUI 只呈現其一、另一張可能被吞）。plan 到達
    /// 而正有 sheet 開著時先候著，該 sheet 關閉後補呈現
    /// （見下方兩條 onChange 的晉升邏輯）。
    @State private var presentedImportPlan: BackupImporter.ImportPlan?
    /// 呈現中 plan 的 id 副本：sheet(item:) 關閉時綁定
    /// 先歸 nil，onDismiss 內須靠此副本分辨「被關的就
    /// 是真源那份（滑動取消→清）」與「呈現期間有新
    /// plan 到達（→晉升呈現）」。
    @State private var presentedImportPlanID: UUID?
    @Environment(\.colorScheme) private var colorScheme
    /// 【返修批7・C5】場景階段：離開 active 時 flush 節拍器
    /// 防抖落盤（見下方 onChange）。
    @Environment(\.scenePhase) private var scenePhase
    /// 開機動畫（返修批3 補回母本 .splash）：冷啟動覆蓋層，
    /// 徽章 FLIP 飛入頂欄品牌標記後退場；brandMarkFrame 為
    /// 頂欄標記的全局矩形（飛行落點），splashRevealed 控制
    /// 真標記在飛行期間隱藏、落地／淡出時恢復。
    @State private var showSplash = true
    @State private var splashRevealed = false
    @State private var brandMarkFrame: CGRect = .zero
    /// 背景按壓亮斑（返修批3 補回母本 #pageGlow；返修
    /// 批14 邏輯重做為母本單斑事件語義，見 GlowSpotModel
    /// 註）：狀態由窗口級被動觸控追蹤維護
    /// （GlowTouchTracker）。
    /// 【返修批10】亮斑狀態隔離：原以 ContentView 的
    /// @State 持有，手指每移動一幀（最高 120 Hz）整棵根
    /// 視圖樹跟著重算——實機「亮斑特別卡頓」的根因。改由
    /// GlowSpotModel 單獨持有，只有亮斑層觀察它、只有亮
    /// 斑層重繪，根視圖不再被觸摸牽動。
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var solid
    @StateObject private var glowModel = GlowSpotModel()

    init() {
        let store = AppStore()
        _store = StateObject(wrappedValue: store)

        let tunerEngine = AudioEngine()
        tunerEngine.settings = store.tunerSettings
        tunerEngine.range = store.effectiveRange
        _engine = StateObject(wrappedValue: tunerEngine)

        // 節拍器啟動播種（階段 5）：用戶設過「設為默認」時以
        // 預設參數啟動（母本 applyUserProfileToWorkspace 語義），
        // 未設時沿用上次值（階段 3/4 既有行為）；運行中的變更
        // 仍回存 metronomeSettings（上次值），與預設並存。
        let metroSeed = store.metronomeDefault ?? store.metronomeSettings
        let metroEngine = MetronomeEngine(settings: metroSeed)
        _metronomeEngine = StateObject(wrappedValue: metroEngine)
        let metroViewModel = MetronomeViewModel(
            engine: metroEngine,
            persisted: (settings: metroSeed,
                        userPresets: store.metronomeUserPresets))
        metroViewModel.persistSettings = { store.metronomeSettings = $0 }
        metroViewModel.persistUserPresets = { store.metronomeUserPresets = $0 }
        _metronomeViewModel = StateObject(wrappedValue: metroViewModel)

        let drone = DroneEngine()
        drone.updateContext(
            a4: store.tunerSettings.a4,
            temperament: store.tunerSettings.temperament,
            justTonicPc: store.tunerSettings.justTonicPc)
        _droneEngine = StateObject(wrappedValue: drone)
    }

    private var mode: AppMode { store.appMode }

    var body: some View {
        let theme = store.resolvedTheme(system: colorScheme)
        // 【CI 修復・run #56 嘗試 6】型別檢查超時：body 原為
        // 單一表達式（視圖樹＋約 25 個修飾器鏈），編譯器在
        // handleDeepLink 處推斷逾時（ContentView.swift:239）。
        // 拆為 content／withSheets／return 三段各自推斷
        // （編譯器建議的拆分法；行為、版面皆不變）。
        // 【返修批14・亮斑邏輯重做】根層改三層結構（母本
        // #pageGlow 的 z-index 語義）：主題背景 → 亮斑層 →
        // 內容（頂欄＋雙頁）。批 9/10 把亮斑放在內容之上的
        // overlay 以 screen 混合，自述與母本「視覺等價」——
        // 不成立：母本亮斑在內容之下（z-index 1、僅高於頁
        // 面背景），光從玻璃背後透上來、玻璃「接住」光、
        // 不透明元素（文字／圖標）遮擋光；置頂則是一團光
        // 糊在所有元素之上、與玻璃零交互（Laurent 點名
        // 「逻辑不对」）。當年置下的障礙是雙頁各自的不透
        // 明全屏底色——本批一併移除（根層底色本就同色全
        // 覆蓋、頁內填色純屬重複，見兩頁批 14 註），亮斑
        // 回到背景之上、內容之下：頂欄與雙頁的玻璃都從
        // 背後受光，與母本逐項一致。
        let content = ZStack {
            // 【裝機返修】根層背景：頂欄區與狀態欄區一律鋪
            // 當前主題背景（延伸至全部安全區）。此前根
            // VStack 無背景，頂欄區透出跟隨
            // preferredColorScheme 的窗口底色，與頁面主題
            // 不一致時頂部留異色帶（Laurent 實機回報：切
            // 演奏態時上面留一條白）。
            theme.background.ignoresSafeArea()

            if !reduced && !solid { PageGlowView(model: glowModel, theme: theme) }

            VStack(spacing: 0) {
                topBar(theme: theme)

                ZStack {
                    TunerView(engine: engine, store: store, drone: droneEngine)
                        .opacity(mode == .tuner ? 1 : 0)
                        .offset(x: reduced || mode == .tuner ? 0 : -12)
                        .allowsHitTesting(mode == .tuner)
                        .accessibilityHidden(mode != .tuner)
                    MetronomeView(engine: metronomeEngine,
                                  viewModel: metronomeViewModel,
                                  store: store)
                        .opacity(mode == .metronome ? 1 : 0)
                        .offset(x: reduced || mode == .metronome ? 0 : 12)
                        .allowsHitTesting(mode == .metronome)
                        .accessibilityHidden(mode != .metronome)
                }
                // 【專屬系統・動效】模式切換交叉淡化（AppMotion
                // 令牌）：舊版 opacity 硬切無過渡。
                .animation(reduced ? nil : AppMotion.pageFade, value: mode)
                .clipped()
            }
        }
        .background {
            if !reduced && !solid {
                GlowTouchTracker { event in glowModel.handle(event) }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if mode == .tuner && metronomeViewModel.capsuleVisible {
                capsule(theme: theme)
                    .padding(.bottom, 6)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduced ? nil : AppMotion.capsule,
                   value: metronomeViewModel.capsuleVisible)
        // 開機動畫覆蓋層（返修批3）：最上層，退場後移除。
        .overlay {
            if showSplash {
                SplashView(theme: theme,
                           targetFrame: brandMarkFrame,
                           revealed: $splashRevealed) {
                    showSplash = false
                }
                .ignoresSafeArea()
                .zIndex(10)
            }
        }
        .environment(\.surfaceLight, glowModel)
        .onChange(of: reduced || solid) { _, _ in glowModel.reset() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { glowModel.reset() }
        }
        .preferredColorScheme(store.effectiveForcedColorScheme)
        let withSheets = content
        .sheet(item: $activeSheet) { sheet in
            // 【返修批2】sheet 內強制套 App 主題外觀＋以主題
            // 背景作呈現底：此前 sheet 的 glassEffect 與導航
            // 鉻件跟隨「裝置」外觀渲染，裝置淺色＋App 深色
            // 時整頁玻璃變灰白扁平、標題變黑字、選中字被
            // 淺色鏡片吃掉（Laurent 實機點名設定／偏好／
            // 診斷三頁）。根視圖的 preferredColorScheme 不
            // 保證傳進 sheet 呈現層，故在 sheet 內容根部
            // 再套一次，雙保險。
            Group {
                switch sheet {
                case .preferences:
                    PreferencesView(store: store,
                                    currentMetronomeSettings: metronomeViewModel.settings)
                case .systemSettings:
                    SystemSettingsView(store: store,
                                       metronomeViewModel: metronomeViewModel)
                }
            }
            .preferredColorScheme(store.effectiveForcedColorScheme)
            .presentationBackground { theme.background }
        }
        .onAppear {
            // 同屏模式已取消（2026-11-26 Laurent 指示）：舊存檔
            // 若停在 .dual 就地收斂為調音頁，避免落入無入口頁面。
            if store.appMode == .dual { store.appMode = .tuner }
            #if targetEnvironment(simulator)
            // Simulator layout checks launch into the page without a system URL confirmation sheet.
            if ProcessInfo.processInfo.arguments.contains("-LayoutMetronome") {
                store.appMode = .metronome
            }
            #endif
            HapticsEngine.shared.isEnabled = engine.settings.hapticsOn
            UISoundEngine.shared.isEnabled = engine.settings.soundsOn
            // 【返修批10】啟動即預熱震動／音效引擎：引擎
            // 建立＋圖案 player 預建＋音效預渲染的成本在
            // 啟動時先付清，第一拍震動與首個 UI 音效不
            // 再被懶建立吞掉（批9 實機「震動一開始沒有」）。
            HapticsEngine.shared.warmUp()
            UISoundEngine.shared.warmUp()
            updateIdleTimer()
            startMicIfAutoEnabled()
            refreshMetronomePageVisibility()
            // Live Activity 防殭屍（階段 6）：啟動時節拍器未
            // 播放卻有殘留活動（上一進程被殺等）→ 全數結束。
            if !metronomeViewModel.isPlaying {
                MetronomeLiveActivityController.shared.endAllActivities()
            }
            // 【返修批16】調音活動同制：引擎未運行卻有殘
            // 留 → 結束（自動麥克風隨後啟動時由 TunerView-
            // Model 的 isRunning 訂閱新建，不衝突）。
            if !engine.isRunning {
                TunerLiveActivityController.shared.endAllActivities()
            }
            // 【返修批16】冷啟動排空 Intent：Intent 先於
            // ContentView 出現時 pending 已有值、onChange
            // 不會為初始值觸發，須在此補執行一次。
            if let action = intentCoordinator.pending {
                intentCoordinator.pending = nil
                executeIntentAction(action)
            }
        }
        // 小組件深連結（階段 6）：laurent-acoustic://tuner／
        // metronome／metronome/start（切頁並直接開始）。
        // 備份分享入（階段 8）：檔案 App／分享表單送入的 .json
        // 檔案 URL → 組裝 plan 掛 store，確認 sheet 隨之呈現；
        // 組裝失敗靜默忽略（設定頁的檔案選取路徑有完整錯誤提示）。
        .onOpenURL { url in
            if url.isFileURL {
                if case .success(let plan) = BackupFileAccess.loadPlan(from: url) {
                    store.pendingImportPlan = plan
                }
            } else {
                handleDeepLink(url)
            }
        }
        // 備份匯入確認（階段 8）：兩個入口（設定頁選檔／分享入）
        // 共用此 sheet；確認才套用、取消零副作用。
        // 【邏輯補查・低】呈現改走 presentedImportPlan 副本
        // 與 activeSheet 串行（見其宣告註）：plan 在另一
        // sheet 開著時到達不再同帧相撞被吞。
        .sheet(item: $presentedImportPlan,
               onDismiss: handleImportSheetDismissed) { plan in
            BackupImportSheet(store: store, plan: plan)
                .preferredColorScheme(store.effectiveForcedColorScheme)
                .presentationBackground { theme.background }
        }
        // 【返修批21・CI 修復】run #71 attempt #6 型別檢查
        // 超時（288:16）：return 段獨自掛 17 個 onChange
        // 仍過長，沿 run #56 拆法再分三段各自推斷
        // （withLifecycle／withSceneSync／return），修飾
        // 器順序、綁定與閉包逐字不變，行為等價。
        let withLifecycle = withSheets
        // 【返修批16】App Intent 運行中到達：即時執行
        // （冷啟動路徑由 onAppear 排空，見該處註）。
        .onChange(of: intentCoordinator.pending) { _, action in
            guard let action else { return }
            intentCoordinator.pending = nil
            executeIntentAction(action)
        }
        // 【二次驗證・高】觀察值改 plan 的 id：ImportPlan
        // 僅 Identifiable、未 conform Equatable，
        // Optional<ImportPlan> 不滿足 onChange 的型別約
        // 束（原寫法無法編譯）；UUID 觀察＋閉包內讀真源。
        .onChange(of: store.pendingImportPlan?.id) { _, id in
            if id != nil, activeSheet == nil,
               presentedImportPlan == nil,
               let plan = store.pendingImportPlan {
                presentedImportPlan = plan
                presentedImportPlanID = plan.id
            }
        }
        .onChange(of: activeSheet) { _, sheet in
            if sheet == nil, let plan = store.pendingImportPlan,
               presentedImportPlan == nil {
                presentedImportPlan = plan
                presentedImportPlanID = plan.id
            }
        }
        // 語言唯一真源在 store；變更單向同步進 L10n（所有
        // @ObservedObject store 的視圖隨 @Published 變更重繪，
        // 渲染時即以新語言查表——即時生效）。
        .onChange(of: store.language) { _, newLanguage in
            L10n.setLanguage(newLanguage)
        }
        // Auto-start only on entry. A tap on another control must never undo a manual stop.
        .onChange(of: store.appMode) { _, newMode in
            // 【五維審計 F-1 雙保險】.dual 恆收斂（源頭已在
            // BackupImporter 映射層處理，此處防其他路徑直
            // 寫）：.dual 下兩頁皆透明、內容區全空白。
            if newMode == .dual { store.appMode = .tuner }
            if newMode != .metronome { startMicIfAutoEnabled() }
            refreshMetronomePageVisibility()
        }
        // 【返修批7・F11】膠囊顯隱（播放起停／暫停）改變
        // 節拍器 DisplayLink 的可見條件，同需刷新門控。
        .onChange(of: metronomeViewModel.isPlaying) { _, _ in
            refreshMetronomePageVisibility()
        }
        .onChange(of: metronomeViewModel.capsulePaused) { _, _ in
            refreshMetronomePageVisibility()
        }
        let withSceneSync = withLifecycle
        // 【返修批7・C5】離開前景（inactive／background）時
        // flush 節拍器 VM 的防抖 persist：600ms 防抖期間被殺
        // 會丟最後變更，進背景先即時落盤即無此窗。
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase != .active {
                metronomeViewModel.flushPersist()
                // 【返修批13】節拍器運行中進後台：主動喚醒
                // 一次震動引擎。系統在 App 進後台時會停掉
                // Core Haptics 引擎（Apple 文件明載），此後
                // 節拍排程在後台逐拍呼叫都會再嘗試重啟
                // （HapticsEngine 後台啟動失敗不作廢引擎與
                // player 池，見該檔批 13 註）；後台能否真
                // 正出震由系統決定，App 側把可做的做滿。
                if metronomeViewModel.isPlaying {
                    HapticsEngine.shared.warmUp()
                }
            } else {
                // 【返修批7・D4】回前台：先對齊麥克風權限狀態
                // （用戶可能在系統設定改過，App 內提示須跟上），
                // 再沿既有路徑補啟動自動麥克風（守衛：autoMic
                // 開、非節拍頁、未運行；權限未授時 start 內自
                // 落 permissionDenied）。
                engine.refreshPermissionState()
                startMicIfAutoEnabled()
                // 【返修批10】回前台重預熱：後台期間震動
                // 引擎可能已被系統停機、音效引擎已閒置拆
                // 建——回到前台先把兩者喚醒並重建 player
                // 池，恢復後的第一拍／第一個音效即刻就緒，
                // 前後台手感一致。
                HapticsEngine.shared.warmUp()
                UISoundEngine.shared.warmUp()
                // 【返修批8】節拍器中斷殭屍對帳：中斷凍結
                // 調度後若恢復路徑未跑完，回前台在此收斂
                // （仍播但調度已死 → 恢復；恢復失敗走引擎
                // 內 stop＋lastError，不留無聲假播放）。
                metronomeEngine.reconcileAfterForeground()
                // 【全邏輯複查／S-2】調音引擎同型對帳：
                // 中斷 .ended 未達的 pause 凍結在此收斂。
                engine.reconcileAfterForeground()
            }
        }
        // store → 引擎單向同步（store 為唯一真源）。
        .onChange(of: store.tunerSettings) { _, newSettings in
            engine.settings = newSettings
            HapticsEngine.shared.isEnabled = newSettings.hapticsOn
            UISoundEngine.shared.isEnabled = newSettings.soundsOn
            droneEngine.updateContext(
                a4: newSettings.a4,
                temperament: newSettings.temperament,
                justTonicPc: newSettings.justTonicPc)
        }
        return withSceneSync
        .onChange(of: store.selectedInstrumentId) { _, _ in
            engine.range = store.effectiveRange
        }
        .onChange(of: store.guzhengKey) { _, _ in
            engine.range = store.effectiveRange
        }
        // 編輯自訂樂器後引擎音域同步（審計修復）：編輯「目前已
        // 選中」的自訂樂器音域／移調並保存時，selectedInstrumentId
        // 值未變、其 onChange 不觸發，引擎會繼續以舊音域檢測；
        // 自訂樂器清單變更（編輯／新增／刪除／匯入）統一在此
        // 刷新 effectiveRange。
        .onChange(of: store.customInstruments) { _, _ in
            engine.range = store.effectiveRange
        }
        // 備份匯入的節拍器預置同步進運行中的 VM（審計修復，
        // 見 MetronomeViewModel.syncUserPresetsFromStore）。
        .onChange(of: store.metronomeUserPresets) { _, newPresets in
            metronomeViewModel.syncUserPresetsFromStore(newPresets)
        }
        .onChange(of: store.droneTimbre) { _, newTimbre in
            droneEngine.setTimbre(newTimbre)
        }
        .onChange(of: engine.isRunning) { _, _ in updateIdleTimer() }
        .onChange(of: metronomeEngine.isPlaying) { _, _ in updateIdleTimer() }
        .onChange(of: droneEngine.isPlaying) { _, _ in updateIdleTimer() }
    }

    // MARK: - 頂欄（母本 topBar：品牌＋分段＋偏好／设置＋鎖＋診斷）

    /// 【裝機返修・2026-11-26】舊版單列塞品牌＋三段分段＋
    /// 兩文字鈕＋兩圖標鈕，iPhone 寬度必溢出、右側圓鈕被裁
    /// （實機回報）。改兩列制：第一列品牌徽章＋字標＋偏好／
    /// 设置＋鎖＋診斷；第二列模式分段全寬（液態玻璃鏡片
    /// 切換、三段等寬、圖標＋文字恆顯示）。品牌字標全尺寸
    /// 保留，絕不縮放／截斷（版面鐵律）。
    private func topBar(theme: TunerTheme) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(theme.accent)
                    .frame(width: 34, height: 34)
                    .overlay {
                        Text("L")
                            .font(.system(size: 23, weight: .semibold, design: .serif))
                            .foregroundStyle(theme.onAccent)
                    }
                    // 開機動畫的飛行落點：量取全局矩形；動畫
                    // 期間真標記隱藏，落地／淡出時恢復（母本
                    // .brand-mark 飛行期 opacity 0 同義）。
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .global)
                    } action: { newFrame in
                        brandMarkFrame = newFrame
                    }
                    .opacity(showSplash && !splashRevealed ? 0 : 1)
                    // 【返修批7・開屏絲滑】落地交接時真標記
                    // 0.2s 淡入，與飛行徽章淡出交叉（見
                    // SplashView.startExit）。
                    .animation(.easeOut(duration: 0.2), value: splashRevealed)

                VStack(alignment: .leading, spacing: 1) {
                    Text("LAURENT")
                        .font(.system(size: 17, weight: .semibold, design: .serif))
                        .tracking(2.5)
                        .foregroundStyle(theme.textPrimary)
                        .fixedSize()
                    Text("ACOUSTIC REFERENCE")
                        .font(.system(size: 8.5, weight: .medium, design: .rounded))
                        .tracking(1.15)
                        .foregroundStyle(theme.textMuted)
                        .fixedSize()
                }

                Spacer(minLength: 8)

                topTextButton(title: L10n.t("偏好"), theme: theme) {
                    activeSheet = .preferences
                }
                topTextButton(title: L10n.t("设置"), theme: theme) {
                    activeSheet = .systemSettings
                }
                // 【返修批10】診斷圓鈕已依 Laurent 指示移除
                // （頂欄右側只剩偏好／設置裸文字鈕靠右）。
            }
            .frame(height: 36)

            // 【返修批12・統一分段】改全 App 統一的 Seg-
            // mentedSwitch（見 TunerTheme）：批11 的原生
            // 分段 Picker 在此處與偏好頁實機切換不過去，
            // Laurent 定版「所有切换都像记谱实音看齐」＋
            // 選中變色／變底效果（系統分段不提供）。
            SegmentedSwitch(
                options: [
                    (option: AppMode.tuner, title: L10n.t("调音"), symbol: "tuningfork"),
                    (option: AppMode.metronome, title: L10n.t("节拍"), symbol: "metronome"),
                ],
                selection: Binding(
                    get: { store.appMode },
                    set: { newMode in
                        guard newMode != store.appMode else { return }
                        store.appMode = newMode
                        // 【返修批13】切換觸感已收歸
                        // SegmentedSwitch 組件統一發，此處
                        // 不再自帶震動防雙響。
                    }),
                theme: theme, glassOpacity: store.glassOpacity,
                fontSize: 14, height: 36)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 6)
    }

    /// 頂欄文字鈕（母本 .icon-btn 形制：純文字、次級色）。
    private func topTextButton(title: String, theme: TunerTheme,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .foregroundStyle(theme.textSecondary)
                .frame(minWidth: 44, minHeight: 36)
                .contentShape(Rectangle())
                // 【返修批7・E13】命中區 32→40 高：上下各
                // 加 4pt 透明 padding（視覺尺寸不變；頂欄
                // 列高固定 36，命中溢出列外對稱延伸）。
                .padding(.vertical, 4)
        }
        .buttonStyle(GlassPressButtonStyle())
    }

    // MARK: - 背景膠囊（母本 #9 metroCapsule）

    /// 【返修批7・F1】膠囊本體抽成 MetronomeCapsuleView
    /// 單獨觀察脈衝：舊版 capsule 為 ContentView 本體函數
    /// 直讀 VM 脈衝值，120 Hz 脈衝令 App 外殼整殼重算。
    /// isPlaying／文字／主題為低頻值輸入、由外殼重算時
    /// 帶入；脈衝幀只重繪膠囊本身。
    private func capsule(theme: TunerTheme) -> some View {
        MetronomeCapsuleView(
            isPlaying: metronomeViewModel.isPlaying,
            text: metronomeViewModel.capsuleText,
            theme: theme,
            glassOpacity: store.glassOpacity,
            pulse: metronomeViewModel.pulseRender,
            onTap: { metronomeViewModel.capsuleTapped() })
    }

    // MARK: - 頁面可見性門控（返修批7・F11）

    /// 節拍器 DisplayLink 的可見條件：節拍器頁在前台，
    /// 或背景膠囊在調音頁上可見（膠囊脈衝由該 link 驅動，
    /// 見 MetronomeViewModel.setPageVisible 註解）。調音
    /// 側的門控在 TunerView 內接線（TunerViewModel 歸其
    /// @StateObject 持有，本殼觸不到）。
    private func refreshMetronomePageVisibility() {
        metronomeViewModel.setPageVisible(
            store.appMode == .metronome || metronomeViewModel.capsuleVisible)
    }

    // MARK: - 螢幕常亮（母本 Wake Lock 的原生等價）

    /// want = 麥克風運行 || 節拍器播放 || Drone 播放（母本
    /// updateWakeLock；【返修批7・D8】補 Drone：單獨放基準音
    /// 時同需常亮，舊版漏列、播放中會熄屏）。
    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled =
            engine.isRunning || metronomeEngine.isPlaying || droneEngine.isPlaying
    }

    // MARK: - 深連結（階段 6，小組件入口）

    /// laurent-acoustic:// 的三條路徑；未知路徑不動作。
    /// start 路徑在節拍器已播放時不重啟（ViewModel.start 的
    /// 引擎側亦有冪等守衛，此處先擋避免多餘的啟動觸感）。
    /// 匯入確認 sheet 關閉收尾（自 onDismiss 閉包抽出，
    /// 同為 run #56 型別超時拆分的一部分）：真源仍是剛關
    /// 掉的那份（滑動關閉＝取消）才清；呈現期間有新 plan
    /// 到達（連續分享入）時不清、直接晉升呈現新份。按鈕
    /// 路徑已先清真源者，此處比對不中、為冪等空操作。
    private func handleImportSheetDismissed() {
        if store.pendingImportPlan?.id == presentedImportPlanID {
            store.pendingImportPlan = nil
        }
        presentedImportPlanID = nil
        if let waiting = store.pendingImportPlan {
            presentedImportPlan = waiting
            presentedImportPlanID = waiting.id
        }
    }

    private func handleDeepLink(_ url: URL) {
        guard url.scheme == "laurent-acoustic" else { return }
        switch url.host {
        case "tuner":
            store.appMode = .tuner
        case "metronome":
            store.appMode = .metronome
            if url.path == "/start", !metronomeViewModel.isPlaying {
                metronomeViewModel.start()
            }
        default:
            break
        }
    }

    // MARK: - App Intent 執行（返修批 16）

    /// Intent 動作執行：與 handleDeepLink 同一套路由——
    /// 切頁走 store.appMode（其 onChange 連動自動麥克風
    /// 等既有鏈）、節拍器走 MetronomeViewModel（setBpm
    /// 內部鉗制、BPM 缺省沿用現值）、Drone 走 DroneEngine
    /// （播放中改音高走 retarget 滑音、未播放走 start，
    /// 與調音頁鎖定跟隨同路徑）。不另起第二套狀態機。
    private func executeIntentAction(_ action: PendingAppAction) {
        switch action {
        case .startMetronome(let bpm):
            store.appMode = .metronome
            if let bpm {
                metronomeViewModel.setBpm(bpm)
            }
            if !metronomeViewModel.isPlaying {
                metronomeViewModel.start()
            }
        case .stopMetronome:
            if metronomeViewModel.isPlaying {
                metronomeViewModel.stop()
            }
        case .playDrone(let midi):
            if droneEngine.isPlaying {
                droneEngine.retarget(midi: midi, glide: true)
            } else {
                droneEngine.start(targetMidi: midi, timbre: store.droneTimbre)
            }
        case .stopDrone:
            if droneEngine.isPlaying {
                droneEngine.stop()
            }
        case .openTuner:
            store.appMode = .tuner
        case .openMetronome:
            store.appMode = .metronome
        }
    }

    // MARK: - 自動開啟麥克風（母本 ensureMicOn，階段 5 接線）

    /// autoMicOnEnter 開且目前在調音模式、引擎未運行時啟動
    /// （engine.start 自帶權限申請；權限被拒時引擎自行落入
    /// permissionDenied 狀態，調音頁顯示提示）。
    /// 【返修批15】autoMicOnEnter 預設已改 true（Laurent
    /// 2026-12-02 指示＋AppStore 一次性遷移），故冷啟動
    /// 落在調音頁即自動開麥；用戶在偏好頁手動關閉後本
    /// 路徑恆不觸發（開關語義不變）。
    private func startMicIfAutoEnabled() {
        guard store.autoMicOnEnter, store.appMode != .metronome,
              !engine.isRunning else { return }
        Task { await engine.start() }
    }
}

/// 背景膠囊本體（返修批7・F1 抽出）：單獨觀察
/// PulseRenderState，脈衝驅動的圓點透明度／縮放只重繪
/// 本 View；外殼（ContentView）不再被 120 Hz 脈衝牽動。
/// 視覺參數與舊 capsule 函數逐項一致。
private struct MetronomeCapsuleView: View {
    let isPlaying: Bool
    let text: String
    let theme: TunerTheme
    let glassOpacity: Int
    @ObservedObject var pulse: PulseRenderState
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 8) {
                Circle()
                    .fill(theme.accent)
                    .frame(width: 8, height: 8)
                    .opacity(isPlaying
                             ? 0.35 + 0.65 * pulse.value
                             : 0.5)
                    .scaleEffect(isPlaying
                                 ? 1 + 0.3 * pulse.value
                                 : 1)
                Text(text)
                    .font(.system(size: 13, weight: .semibold))
                    // 【五維審計・排版項11】膠囊含 BPM 數字：
                    // 補等寬數字，播放中數字跳動不改字寬。
                    .monospacedDigit()
                    .foregroundStyle(theme.textPrimary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .glassBackground(in: Capsule(), theme: theme, glassOpacity: glassOpacity)
            // 【五維審計・設計項5】手繪平色描邊刪除（同
            // 麥克風鈕理由）：批9 漸變描邊為唯一真源。
            .opacity(isPlaying ? 1 : 0.75)
        }
        .buttonStyle(GlassPressButtonStyle())
    }
}

/// 亮斑觸控事件（返修批14）：識別器逐事件回報（不再是
/// 活躍觸點快照），與母本的 pointerdown／pointermove／
/// pointerup 監聽逐項對應。
enum GlowTouchEvent {
    case began(CGPoint)
    case moved(CGPoint)
    case ended
}

/// 亮斑狀態（返修批14・單斑）：母本 #pageGlow 是單一元
/// 素——全頁只有一團光。fading 為離手衰減態。
/// 【返修批15】加 stretch／angle：光斑沿移動方向拉伸
/// （第二支參考視頻的鏡面光澤語義——光是貼在表面上
/// 滑動的一道反光、不是一團圓形光球），由 GlowSpot-
/// Model 依逐事件位移算出（見其註）。
struct GlowSpot {
    var point: CGPoint
    var fading: Bool
    /// 沿移動方向的拉伸（1 = 圓形原狀，上限 ≈1.38）。
    var stretch: CGFloat = 1
    /// 移動方向角（弧度，atan2(dy, dx)）。
    var angle: Double = 0
}

/// 亮斑狀態模型（返修批10 隔離＋返修批14 邏輯重做）：
/// 獨立於根視圖的狀態持有者——觸摸更新只令 PageGlowView
/// 重繪，不觸發 ContentView 整樹重算（批 10 卡頓修復，
/// 保留）。發布帶變更守衛：落點與狀態未變的事件不發布。
///
/// 【批 14 邏輯重做】批 9 的「逐指一斑」是發明、非母本
/// 邏輯：母本只有一團光，事件語義為——pointerdown（任
/// 一指）→ 光移至該點並亮起；pointermove（任一指、亮
/// 起期間）→ 光跟隨該指；pointerup／cancel（任一指）
/// → 熄滅。本模型逐項照此：began 定點亮起（衰減中再
/// 按＝原地復亮＋移點）、moved 僅亮起期間跟隨、ended
/// 轉衰減並於 1.0 s 後移除（【返修批15】原 0.35 s／
/// 母本 0.3 s 淡出改 0.9 s 緩衰，見 GlowSpotView 註）。
/// 隔離設計同 AppStore：@MainActor（呼叫點皆在主線
/// 程——識別器回調＋main 佇列延時；批 10 CI run #59
/// 證偽無隔離版的資料競態，故保留）。
@MainActor
final class GlowSpotModel: ObservableObject {
    @Published private(set) var spot: GlowSpot?

    private var generation: UInt = 0
    func reset() {
        generation &+= 1
        spot = nil
    }

    func handle(_ event: GlowTouchEvent) {
        switch event {
        case .began(let point):
            generation &+= 1
            if var current = spot {
                if current.point != point || current.fading {
                    current.point = point
                    current.fading = false
                    // 【返修批15】再按復亮：拉伸歸原形（新
                    // 一段移動的速度自下一事件重算）。
                    current.stretch = 1
                    spot = current
                }
            } else {
                spot = GlowSpot(point: point, fading: false)
            }
        case .moved(let point):
            guard var current = spot, !current.fading,
                  current.point != point else { return }
            // 【返修批15】拉伸／方向：逐事件位移長度 →
            // 拉伸目標 1＋min(位移/26, 0.38)，向目標靠攏
            // 45%（低通防抖）；方向取位移向量角。靜止
            // （位移→0）時拉伸自然回落、方向雖跳變但斑
            // 近圓形、旋轉不可見，自洽。
            let dx = point.x - current.point.x
            let dy = point.y - current.point.y
            let dist = hypot(dx, dy)
            let target = 1 + min(dist / 26, 0.38)
            current.stretch += (target - current.stretch) * 0.45
            if dist > 0.5 { current.angle = atan2(dy, dx) }
            current.point = point
            spot = current
        case .ended:
            guard var current = spot, !current.fading else { return }
            current.fading = true
            current.stretch = 1
            let ended = generation
            spot = current
            // 【返修批15】移除延時 0.35→1.0 s：熄滅動畫
            // 改 0.9 s 緩衰（AppMotion.glowOut），移除須
            // 在淡出走完之後，否則尾段被硬切。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) {
                [weak self] in
                guard let self, self.generation == ended, self.spot?.fading == true else { return }
                self.spot = nil
            }
        }
    }
}

/// 背景按壓亮斑（母本 #pageGlow，行 1960–1980／12352–12398）：
/// 單團徑向光、1:1 跟隨（返修批14 回母本單斑語義）。
/// 【返修批15・光質重做】Laurent 點名光斑照第二支參考
/// 視頻（深色介面玻璃膠囊上的鏡面光澤）重做：原 340×340
/// ＋漸層止點 0.70 硬收尾＝邊界可見的圓形光球、0.3 s
/// 硬切熄滅；改 440×440、止點拉滿至 1.0 的高斯式柔和
/// 衰減（峰值同步略降、內容恆可讀）、沿移動方向拉伸
/// （GlowSpot.stretch）、熄滅改 0.9 s 緩衰。深色 screen
/// 混合（中心 rgba(130,175,255) 低 alpha → 白 → 透明）；
/// 淺色 normal（白 → 透明）。亮起 0.25 s（AppMotion.
/// glowIn）。本層位於根層背景之上、內容之下（批 14）：
/// 光從玻璃背後透上來，不透明元素遮擋之——與參考影
/// 片「光澤活在玻璃表面、內容在其上保持清晰」同構。
struct PageGlowView: View {
    /// 【返修批10】改觀察獨立模型（見 GlowSpotModel）：
    /// 觸摸幀只重繪本層。
    @ObservedObject var model: GlowSpotModel
    let theme: TunerTheme

    var body: some View {
        ZStack {
            if let spot = model.spot, !theme.isPit {
                GlowSpotView(spot: spot, theme: theme)
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }
}

private struct GlowSpotView: View {
    let spot: GlowSpot
    let theme: TunerTheme
    @State private var shown = false

    var body: some View {
        Circle()
            .fill(RadialGradient(
                stops: theme.isDark
                    // 【返修批15】止點重排：原 @0.42→@0.70
                    // 收尾令光斑有可見邊界（圓形光球感）；
                    // 改四段高斯式衰減拉滿至 1.0、峰值
                    // 0.15→0.14，邊界消失、只剩光澤。
                    ? [.init(color: Color(red: 130 / 255, green: 175 / 255, blue: 255 / 255).opacity(0.14), location: 0),
                       .init(color: Color.white.opacity(0.05), location: 0.38),
                       .init(color: Color.white.opacity(0.015), location: 0.68),
                       .init(color: .clear, location: 1.0)]
                    : [.init(color: Color.white.opacity(0.5), location: 0),
                       .init(color: Color.white.opacity(0.14), location: 0.38),
                       .init(color: Color.white.opacity(0.04), location: 0.68),
                       .init(color: .clear, location: 1.0)],
                center: .center, startRadius: 0, endRadius: 220))
            .frame(width: 440, height: 440)
            // 【返修批15】沿移動方向拉伸＋旋轉對齊：scale
            // 與 rotation 只作用於本圖形層、jelly 動畫只
            // 綁 stretch 值——外層 .position 不受此動畫影
            // 響，跟隨恆 1:1 無延遲（批 14 的位置不動畫
            // 紀律不變）。scaleY 反向微縮守體積感。
            .scaleEffect(x: spot.stretch,
                         y: 1 - (spot.stretch - 1) * 0.35)
            .rotationEffect(.radians(spot.angle))
            .animation(AppMotion.jelly, value: spot.stretch)
            .blendMode(theme.isDark ? .screen : .normal)
            .position(spot.point)
            .opacity(spot.fading ? 0 : (shown ? 1 : 0))
            .animation(spot.fading ? AppMotion.glowOut : AppMotion.glowIn,
                       value: spot.fading)
            .animation(AppMotion.glowIn, value: shown)
            .onAppear { shown = true }
    }
}

/// 觸控追蹤（返修批9 窗口級被動觀察＋返修批14 事件
/// 化）：自訂手勢識別器掛在窗口上、永不進入 recognized
/// 狀態、不取消不延遲任何既有手勢，逐事件回報觸控
/// （窗口座標，與根層全局座標一致）。
private struct GlowTouchTracker: UIViewRepresentable {
    var onUpdate: (GlowTouchEvent) -> Void

    /// 【CI 修復・run #55】自訂 Coordinator 類別在場時
    /// 框架的預設 makeCoordinator（Coordinator == Void
    /// 專用）不再適用，須顯式給出——原實現漏寫，協議
    /// 符合性失敗（唯一的編譯錯誤）。
    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> GlowAnchorView {
        let view = GlowAnchorView()
        view.isUserInteractionEnabled = false
        view.onMoveToWindow = { [weak coordinator = context.coordinator] window in
            coordinator?.attach(window: window)
        }
        return view
    }

    func updateUIView(_ uiView: GlowAnchorView, context: Context) {
        context.coordinator.onUpdate = onUpdate
        context.coordinator.attach(window: uiView.window)
    }

    static func dismantleUIView(_ uiView: GlowAnchorView,
                                coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor
    final class Coordinator {
        var onUpdate: (GlowTouchEvent) -> Void = { _ in }
        private var recognizer: GlowTouchRecognizer?
        private weak var window: UIWindow?

        func attach(window: UIWindow?) {
            guard let window else { detach(); return }
            if recognizer != nil {
                if self.window === window { return }
                detach()
            }
            let recognizer = GlowTouchRecognizer()
            recognizer.cancelsTouchesInView = false
            recognizer.delaysTouchesBegan = false
            recognizer.delaysTouchesEnded = false
            recognizer.onEvent = { [weak self] event in
                self?.onUpdate(event)
            }
            window.addGestureRecognizer(recognizer)
            self.recognizer = recognizer
            self.window = window
        }

        func detach() {
            if let recognizer, let window {
                window.removeGestureRecognizer(recognizer)
            }
            recognizer = nil
            window = nil
        }
    }
}

private final class GlowAnchorView: UIView {
    var onMoveToWindow: ((UIWindow?) -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onMoveToWindow?(window)
    }
}

/// 【返修批14】改逐事件回報（母本 pointer 事件語義）：
/// 批 9 的「活躍觸點快照＋逐指建斑」令多指同按出現多
/// 團光、且任一指靜止也恆亮——母本只有一團光：按下定
/// 點亮起、移動跟隨、任一指離手即熄。同批多指事件以
/// timestamp 排序逐個回報（最後一個事件定點，與母本
/// 後到事件覆寫同一元素的行為一致）。
private final class GlowTouchRecognizer: UIGestureRecognizer {
    var onEvent: ((GlowTouchEvent) -> Void)?
    private weak var primary: UITouch?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard primary == nil, let first = touches.first else { return }
        primary = first
        onEvent?(.began(first.location(in: view)))
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        if let primary, touches.contains(primary) { onEvent?(.moved(primary.location(in: view))) }
    }

    private func finish(_ touches: Set<UITouch>) {
        guard let primary, touches.contains(primary) else { return }
        self.primary = nil
        onEvent?(.ended)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(touches)
        super.touchesEnded(touches, with: event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(touches)
        super.touchesCancelled(touches, with: event)
    }

    override func reset() {
        if primary != nil { primary = nil; onEvent?(.ended) }
        super.reset()
    }
}

/// 開機動畫（返修批3 補回母本 .splash，規格見
/// docs/2026-11-27_母本規格提取-返修批3.md 第 1 節）。
/// 【返修批7・絲滑重做（Laurent 點名：好絲滑、不要卡頓）】
/// 舊版卡頓三源：徽章飛行走 frame＋position 的版面動畫
/// （逐幀 layout）、雙層陰影逐幀重繪、各元素混用三種曲線
/// 家族分段進場（段落感）。改為蘋果式單一彈簧系統：
/// 全部動效同一 spring 家族、相位重疊無死區；徽章飛行
/// 改純 transform（scale＋offset，合成器路徑、零 layout）；
/// 陰影收為單層隨 transform 走；落地最後 0.16s 與真標記
/// 交叉淡化交接。視覺內容（柔光底、字標、副標、落點、
/// 總時長 ≈2.0s）與母本規格不變。點按任意處跳過；減
/// 動效或無落點矩形時走淡出路徑。
struct SplashView: View {
    let theme: TunerTheme
    let targetFrame: CGRect
    @Binding var revealed: Bool
    let onFinished: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var played = false
    @State private var exitStarted = false
    @State private var flying = false
    @State private var crossfaded = false
    @State private var landingFade = false
    @State private var faded = false
    @State private var finished = false

    private var dark: Bool { theme.isDark }

    // 單一彈簧家族：入場微彈、飛行近臨界阻尼（落點不彈跳、
    // 只輕輕收住），全體元素共用同一物理語言。
    private static let entrySpring = Animation.spring(response: 0.5, dampingFraction: 0.8)
    private static let wordSpring = Animation.spring(response: 0.55, dampingFraction: 0.85)
    private static let subSpring = Animation.spring(response: 0.6, dampingFraction: 0.85)
    private static let flightSpring = Animation.spring(response: 0.62, dampingFraction: 0.88)

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            // core 居中、底部 padding 8.5vh → 整體上移 4.25%h；
            // core 高 ≈ 74＋12＋14＋30＋14＋12 = 156。
            let coreCY = h / 2 - h * 0.0425
            // 徽章飛行改純 transform：版面恆為 74×74 居中於
            // 起點，飛行＝scale（74→落點邊長）＋offset（起點
            // 中心→落點中心）；圓角與字形隨 scale 同步縮放
            // （20 × 34/74 ≈ 9.2，與真標記圓角 9 幾乎一致）。
            let badgeCenter = CGPoint(x: w / 2, y: coreCY - 41)
            let canFly = targetFrame != .zero
            let flyScale = canFly ? targetFrame.width / 74 : 1
            let flyOffset = canFly
                ? CGSize(width: targetFrame.midX - badgeCenter.x,
                         height: targetFrame.midY - badgeCenter.y)
                : .zero
            ZStack {
                backdrop(w: w, h: h)
                    .opacity(flying || faded ? 0 : 1)
                    .animation(Self.flightSpring.delay(0.05), value: flying)
                    .animation(.easeInOut(duration: 0.34), value: faded)

                Group {
                    // 字標與副標（彈簧上浮入場；飛行時同彈簧淡出）
                    Text("LAURENT")
                        .font(.system(size: 25, weight: .heavy))
                        .tracking(8.5)
                        .foregroundStyle(dark ? Color(red: 238 / 255, green: 243 / 255, blue: 255 / 255)
                                             : Color(red: 18 / 255, green: 32 / 255, blue: 58 / 255))
                        .position(x: w / 2 + 4.25, y: coreCY + 28)
                        .opacity(flying || faded ? 0 : (played ? 1 : 0))
                        .offset(y: flying ? -5 : (played ? 0 : 7))
                        .animation(Self.wordSpring.delay(0.06), value: played)
                        .animation(Self.flightSpring, value: flying)
                    Text("STUDIO EDITION")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(4.2)
                        .foregroundStyle(dark ? Color(red: 160 / 255, green: 178 / 255, blue: 214 / 255).opacity(0.85)
                                             : Color(red: 70 / 255, green: 90 / 255, blue: 130 / 255).opacity(0.8))
                        .position(x: w / 2 + 2.1, y: coreCY + 56)
                        .opacity(flying || faded ? 0 : (played ? 1 : 0))
                        .offset(y: flying ? -5 : (played ? 0 : 5))
                        .animation(Self.subSpring.delay(0.16), value: played)
                        .animation(Self.flightSpring, value: flying)

                    // 徽章本體：版面固定 74×74，入場彈簧縮放
                    // 淡入、飛行 transform 直達落點、落地交叉
                    // 淡化交接給真標記；單層陰影隨 transform。
                    badgeFace
                        .frame(width: 74, height: 74)
                        .shadow(color: Color(red: 31 / 255, green: 107 / 255, blue: 255 / 255).opacity(0.38),
                                radius: 24, x: 0, y: 8)
                        .position(x: badgeCenter.x, y: badgeCenter.y)
                        .scaleEffect(faded ? 0.97 : (flying ? flyScale : (played ? 1 : 0.94)))
                        .offset(flying ? flyOffset : .zero)
                        .opacity(faded || landingFade ? 0 : (played ? 1 : 0))
                        .animation(Self.entrySpring, value: played)
                        .animation(Self.flightSpring, value: flying)
                        .animation(.easeOut(duration: 0.18), value: landingFade)
                        .animation(.easeInOut(duration: 0.3), value: faded)
                }
                .opacity(faded ? 0 : 1)
                .animation(.easeInOut(duration: 0.34), value: faded)
            }
            .contentShape(Rectangle())
            .onTapGesture { skip() }
            .onAppear { run() }
        }
    }

    /// 徽章面：splash 漸變面與品牌標記面疊放，飛行末段
    /// （crossfaded）交叉淡化為標記本色。圓角恆 20——飛行
    /// 靠父層 transform 縮放，渲染圓角隨之縮至 ≈9.2，與
    /// 真標記 9 幾乎一致，不再逐幀改版面圓角。
    private var badgeFace: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(LinearGradient(
                    colors: [Color(red: 47 / 255, green: 123 / 255, blue: 255 / 255),
                             Color(red: 10 / 255, green: 92 / 255, blue: 255 / 255)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
                .opacity(crossfaded ? 0 : 1)
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(theme.accent)
                .opacity(crossfaded ? 1 : 0)
            Text("L")
                .font(.system(size: 34, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
        }
        .animation(.easeInOut(duration: 0.22), value: crossfaded)
    }

    /// 三團柔光＋基底（母本 .splash 背景四層 radial）。
    private func backdrop(w: CGFloat, h: CGFloat) -> some View {
        ZStack {
            RadialGradient(
                colors: dark
                    ? [Color(red: 20 / 255, green: 31 / 255, blue: 56 / 255),
                       Color(red: 9 / 255, green: 14 / 255, blue: 26 / 255),
                       Color(red: 7 / 255, green: 9 / 255, blue: 14 / 255)]
                    : [Color(red: 232 / 255, green: 238 / 255, blue: 252 / 255),
                       Color(red: 223 / 255, green: 231 / 255, blue: 248 / 255),
                       Color(red: 207 / 255, green: 219 / 255, blue: 242 / 255)],
                center: .top, startRadius: 0, endRadius: h * 0.95)
            RadialGradient(colors: [Color(red: 64 / 255, green: 120 / 255, blue: 255 / 255)
                                        .opacity(dark ? 0.20 : 0.16), .clear],
                           center: UnitPoint(x: 0.16, y: 0.06),
                           startRadius: 0, endRadius: w * 0.62)
            RadialGradient(colors: [Color(red: 124 / 255, green: 92 / 255, blue: 255 / 255)
                                        .opacity(dark ? 0.13 : 0.10), .clear],
                           center: UnitPoint(x: 0.88, y: 0.30),
                           startRadius: 0, endRadius: w * 0.56)
            RadialGradient(colors: [Color(red: 48 / 255, green: 160 / 255, blue: 190 / 255)
                                        .opacity(dark ? 0.10 : 0.08), .clear],
                           center: UnitPoint(x: 0.5, y: 1.1),
                           startRadius: 0, endRadius: w * 0.72)
        }
    }

    private func run() {
        played = true
        Task { @MainActor in
            if reduceMotion {
                try? await Task.sleep(nanoseconds: 450_000_000)
                // 【邏輯補查・低】守衛補 !exitStarted 與
                // 非 RM 分支齊平：RM 下點按 skip 已走淡出
                // 退場時，本 Task 醒來不得再疊一條淡出。
                guard !finished, !exitStarted else { return }
                exitStarted = true
                revealed = true
                withAnimation(.easeInOut(duration: 0.34)) { faded = true }
                try? await Task.sleep(nanoseconds: 380_000_000)
                finish()
            } else {
                try? await Task.sleep(nanoseconds: 1_100_000_000)
                guard !finished, !exitStarted else { return }
                startExit()
            }
        }
    }

    private func startExit() {
        guard !exitStarted else { return }
        exitStarted = true
        // 【邏輯補查・低】Reduce Motion 下一律走淡出路徑：
        // 舊版 skip() 不判 RM、停留期點按直入飛行退場，
        // 與 RM 意圖相違且與 run() 的 450ms 淡出路徑疊加
        // 截斷。RM 與無落點同路（淡出），飛行僅留常規路徑。
        if reduceMotion || targetFrame == .zero {
            revealed = true
            withAnimation(.easeInOut(duration: 0.34)) { faded = true }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 380_000_000)
                finish()
            }
        } else {
            withAnimation(Self.flightSpring) { flying = true }
            withAnimation(.easeInOut(duration: 0.22).delay(0.5)) {
                crossfaded = true
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 680_000_000)
                guard !finished else { return }
                // 落地交接：真標記同帧恢復（ContentView 側
                // 0.2s 淡入）、飛行徽章 0.18s 淡出——位置
                // 重合，讀作無縫落地而非硬切。
                revealed = true
                withAnimation(.easeOut(duration: 0.18)) { landingFade = true }
                try? await Task.sleep(nanoseconds: 220_000_000)
                finish()
            }
        }
    }

    /// 點按跳過：飛行中立即交接淡出；停留中直接進退場。
    private func skip() {
        if flying {
            revealed = true
            withAnimation(.easeOut(duration: 0.2)) { landingFade = true }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 240_000_000)
                finish()
            }
        } else if !faded {
            startExit()
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        revealed = true
        onFinished()
    }
}

#Preview {
    ContentView()
}
