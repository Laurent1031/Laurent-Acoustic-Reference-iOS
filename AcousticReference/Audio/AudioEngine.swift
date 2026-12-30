import AVFoundation
import Foundation
import os

/// 音訊會話診斷值（規格書 §3.1：IO buffer 壓低並實測延遲）。
/// 這裡是系統回報的採集側延遲組成；真正的端到端實測在階段 7 驗收做。
struct EngineDiagnostics: Sendable {
    var sampleRate: Double
    /// 實際生效的 IO buffer 時長（秒）——請求值會被系統鉗制，以此為準。
    var ioBufferDuration: TimeInterval
    /// 系統回報的輸入延遲（秒）。
    var inputLatency: TimeInterval
    /// 採集延遲估算 = inputLatency + ioBufferDuration。
    var captureLatency: TimeInterval { inputLatency + ioBufferDuration }
}

/// 引擎核心：tap 線程收樣本 → 環形緩衝 → 分析佇列跑檢測與平滑。
/// 與母本 AudioWorklet 路徑（`index.html` 行 8691）等價：
/// ring 16384、每 ≥512 新樣本分析一次最新 win 個樣本。
///
/// 線程模型：ring／設定快照以 NSLock 保護；PitchDetector 與 PitchSmoother
/// 只在串行分析佇列上存取；onReading 在分析佇列呼叫（由 AudioEngine 負責
/// 跳回 MainActor）。標記 @unchecked Sendable 基於上述紀律。
final class EngineCore: @unchecked Sendable {
    static let ringCapacity = 16384
    static let analysisHop = 512

    private let lock = NSLock()
    private var settings: TunerSettings
    private var range: InstrumentRange
    /// 鎖定目標音（母本 state.lockedTargetNote 的 MIDI 形）：非 nil
    /// 時音分判準對此音而非最近音（PitchSmoother 的 lockedTargetMidi）。
    private var lockedTargetMidi: Int?
    private var sampleRate: Double = 48000

    private var ring = [Float](repeating: 0, count: EngineCore.ringCapacity)
    private var head = 0
    private var filled = 0
    private var sinceAnalysis = 0
    private var firstWindow = true
    private var analysisPending = false

    private let detector = PitchDetector()
    private var smoother: PitchSmoother
    /// 頻閃相位追蹤（頻閃主模式段）：只在分析佇列存取（與
    /// detector／smoother 同紀律），結果寫入 PitchReading.strobe。
    private let strobeTracker = StrobePhaseTracker()

    /// 分析結果回調。須在引擎啟動前設定一次，之後不變更；
    /// 在分析佇列上呼叫，接收方自行跳回主線程。
    var onReading: ((PitchReading) -> Void)?

    private let analysisQueue = DispatchQueue(
        label: "com.laurent.acousticreference.pitch-analysis", qos: .userInteractive)

    // 格式轉換器只在 tap 線程存取。
    private var converter: AVAudioConverter?
    /// 【返修批17・#11】轉換兜底的輸出緩衝（成員復用）：
    /// 舊版每 buffer 新建 AVAudioPCMBuffer，非 Float 輸入
    /// 設備（藍牙 HFP 等）的熱路徑逐幀分配。改按已見最
    /// 大幀長預分配、容量不足才重建（比照 converter 本
    /// 體的成員復用先例）；與 converter 同紀律，只在 tap
    /// 線程存取，convert 每次呼叫自行回寫 frameLength，
    /// 復用不影響結果。converter 重建（輸入格式變更）時
    /// 一併棄置，避免格式／容量假設跨格式殘留。
    private var convertOutputBuffer: AVAudioPCMBuffer?

    // 【返修批7・F8】tap 線程 scratch 復用（輕版，只動兩處
    // 明顯安全的逐 buffer／逐窗拷貝）：
    // - extractScratch：extractSamples 快路徑的通道拷貝；
    //   與 converter 同紀律（只在 tap 線程存取），回傳值由
    //   handleTapBuffer 同步餵 ingest 抄入 ring、不保留，
    //   下一 buffer 覆寫無礙。
    // - windowScratch：ingest 的分析窗快照；ingest 全程持
    //   lock，且 analysisPending 閘門保證同一時刻至多一個
    //   窗在分析佇列在途，覆寫不與讀取重疊（縱有 COW 拷貝
    //   亦僅是退回分配、正確性不變）。
    private var extractScratch: [Float] = []
    private var windowScratch: [Float] = []

    init(settings: TunerSettings, range: InstrumentRange) {
        self.settings = settings
        self.range = range
        self.smoother = PitchSmoother(settings: settings)
    }

    func update(settings: TunerSettings, range: InstrumentRange) {
        lock.lock()
        self.settings = settings
        self.range = range
        lock.unlock()
    }

    func setLockedTarget(midi: Int?) {
        lock.lock()
        lockedTargetMidi = midi
        lock.unlock()
    }

    func setSampleRate(_ sampleRate: Double) {
        lock.lock()
        self.sampleRate = sampleRate
        lock.unlock()
    }

    /// 重新啟動時清空 ring（母本 worklet 每次重建亦為空 ring）；
    /// 平滑狀態比照母本跨開關保留，不重置。
    func resetRing() {
        lock.lock()
        head = 0
        filled = 0
        sinceAnalysis = 0
        firstWindow = true
        lock.unlock()
    }

    // MARK: - Tap 入口（音訊線程）

    func handleTapBuffer(_ buffer: AVAudioPCMBuffer) {
        guard let samples = extractSamples(from: buffer) else { return }
        guard let (window, hop) = ingest(samples) else { return }
        analysisQueue.async { [self] in
            analyze(window: window, hopSamples: hop)
        }
    }

    private func extractSamples(from buffer: AVAudioPCMBuffer) -> [Float]? {
        if let channelData = buffer.floatChannelData {
            let count = Int(buffer.frameLength)
            guard count > 0 else { return nil }
            // 【F8】拷貝走 tap 線程 scratch（尺寸不符才重建）。
            if extractScratch.count != count {
                extractScratch = [Float](repeating: 0, count: count)
            }
            extractScratch.withUnsafeMutableBufferPointer { dst in
                dst.baseAddress!.update(from: channelData[0], count: count)
            }
            return extractScratch
        }
        // 非 Float32 輸入格式（如藍牙 HFP 的 Int16）→ 轉換兜底。
        guard let target = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: buffer.format.sampleRate,
            channels: 1,
            interleaved: false
        ) else { return nil }
        if converter == nil || converter!.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: target)
            convertOutputBuffer = nil
        }
        guard let converter else { return nil }
        // 【返修批17・#11】輸出緩衝成員復用（見宣告處註解）。
        let neededCapacity = buffer.frameLength + 1024
        if convertOutputBuffer == nil
            || convertOutputBuffer!.frameCapacity < neededCapacity {
            convertOutputBuffer = AVAudioPCMBuffer(
                pcmFormat: target, frameCapacity: neededCapacity)
        }
        guard let out = convertOutputBuffer else { return nil }
        var error: NSError?
        // 輸入回調是 @Sendable 閉包，捕獲並修改 var 會觸發並發警告；
        // 改以 Sendable 的 OSAllocatedUnfairLock<Bool> 承載一次性旗標。
        // 回調由 convert 同步串行呼叫，旗標語義與原 var 完全相同。
        let consumed = OSAllocatedUnfairLock(initialState: false)
        let status = converter.convert(to: out, error: &error) { _, outStatus in
            let isFirstCall = consumed.withLock { flag -> Bool in
                let wasConsumed = flag
                flag = true
                return !wasConsumed
            }
            guard isFirstCall else {
                outStatus.pointee = .noDataNow
                return nil
            }
            outStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, let channelData = out.floatChannelData else { return nil }
        let count = Int(out.frameLength)
        guard count > 0 else { return nil }
        // 【返修批18・A1】尾段拷貝改走 extractScratch 復用：
        // 舊版每 buffer 新建 Array（非 Float 設備的逐 buffer
        // 分配）。與主路徑共用同一 scratch——同一 buffer 只
        // 走一條路徑、tap 線程單線程，且 handleTapBuffer 同
        // 步消費不保留（批7・F8 論證同），尺寸不符才重建。
        if extractScratch.count != count {
            extractScratch = [Float](repeating: 0, count: count)
        }
        extractScratch.withUnsafeMutableBufferPointer { dst in
            dst.baseAddress!.update(from: channelData[0], count: count)
        }
        return extractScratch
    }

    /// 寫入 ring；達分析條件時回傳最新 win 個樣本的快照與本窗
    /// 距上窗的實際 hop（新樣本數，頻閃相位差分的時間基準），
    /// 否則 nil。
    /// 分析未跟上時丟棄新快照（母本 worklet 為阻塞式背壓，原生版以
    /// 丟幀換取不積壓，檢測結果節律不變）。
    private func ingest(_ samples: [Float]) -> (window: [Float], hop: Int)? {
        lock.lock()
        defer { lock.unlock() }
        let cap = ring.count
        // 【返修批18・A1】ring 寫入改分段 memcpy：舊版逐樣
        // 本賦值（每樣本一次下標邊界檢查＋一次取模）。等
        // 價論證：逐樣本語義下樣本 i 落在 (head0+i)%cap，
        // 最終 ring 內容由最後 cap 個樣本逐位決定——先把
        // 來源裁到最後 cap 個（count ≤ cap 時即全量，現
        // 行 tap／轉換路徑恆屬此情形），再自 head 起兩段
        // 連續拷貝（head→環尾、環頭→餘段），逐位結果與
        // 逐樣本寫入相同；head／filled 仍以原始 count 更
        // 新，與舊式逐字一致。指針操作全程在 lock 內、
        // 不逃逸閉包。
        let total = samples.count
        let skip = total > cap ? total - cap : 0
        let writeCount = total - skip
        if writeCount > 0 {
            samples.withUnsafeBufferPointer { src in
                ring.withUnsafeMutableBufferPointer { dst in
                    let first = min(writeCount, cap - head)
                    dst.baseAddress!.advanced(by: head).update(
                        from: src.baseAddress!.advanced(by: skip), count: first)
                    if writeCount > first {
                        dst.baseAddress!.update(
                            from: src.baseAddress!.advanced(by: skip + first),
                            count: writeCount - first)
                    }
                }
            }
        }
        head = (head + total) % cap
        filled = min(cap, filled + total)
        sinceAnalysis += total

        let win = range.analysisWindowSize
        guard sinceAnalysis >= EngineCore.analysisHop, filled >= win else { return nil }
        // 分析未跟上時不重置 sinceAnalysis：hop 須涵蓋被丟棄的
        // 跨度，頻閃相位差分的時間基準才準（檢測本身不受影響，
        // 觸發條件恆成立、下一個 buffer 立即重試取窗）。
        guard !analysisPending else { return nil }
        // A zero span tells the tracker to re-anchor even for a same-rate restart.
        let hop = firstWindow ? 0 : sinceAnalysis
        firstWindow = false
        sinceAnalysis = 0
        analysisPending = true

        // 【F8】窗快照走 scratch（尺寸不符才重建；安全性
        // 論證見 extractScratch 宣告處註解）。
        if windowScratch.count != win {
            windowScratch = [Float](repeating: 0, count: win)
        }
        var idx = (head - win) % cap
        if idx < 0 { idx += cap }
        // 【返修批18・A1】窗快照改分段 memcpy：舊版逐元素
        // 拷貝（win 4096–16384、每步一次取模）。自 idx 起
        // 的環序連續段 = (idx→環尾)＋(環頭→餘段) 兩段連
        // 續拷貝，逐位與舊迴圈相同（win ≤ cap 恆成立：
        // filled ≥ win 且 filled ≤ cap）。
        windowScratch.withUnsafeMutableBufferPointer { dst in
            ring.withUnsafeBufferPointer { src in
                let first = min(win, cap - idx)
                dst.baseAddress!.update(
                    from: src.baseAddress!.advanced(by: idx), count: first)
                if win > first {
                    dst.baseAddress!.advanced(by: first).update(
                        from: src.baseAddress!, count: win - first)
                }
            }
        }
        return (windowScratch, hop)
    }

    // MARK: - 分析（串行分析佇列）

    private func analyze(window: [Float], hopSamples: Int) {
        lock.lock()
        let settingsSnapshot = settings
        let rangeSnapshot = range
        let lockedSnapshot = lockedTargetMidi
        let sr = sampleRate
        lock.unlock()

        smoother.settings = settingsSnapshot
        let bounds = rangeSnapshot.detectionBounds
        let detection = detector.detect(
            samples: window,
            sampleRate: sr,
            minFreq: bounds.minFrequency,
            maxFreq: bounds.maxFrequency,
            rmsGate: settingsSnapshot.noiseGate.rmsThreshold
        )
        let now = ProcessInfo.processInfo.systemUptime
        var reading = smoother.process(
            detection: detection, now: now, lockedTargetMidi: lockedSnapshot)
        // 頻閃相位追蹤：與檢測共用同一分析窗與設定快照；目標音
        // 取 smoother 的判準結果（鎖定／自動），與錶盤 cents 同源。
        reading.strobe = strobeTracker.process(
            window: window,
            hopSamples: hopSamples,
            detection: detection,
            targetMidi: reading.targetMidi,
            settings: settingsSnapshot,
            sampleRate: sr,
            now: now)
        onReading?(reading)

        lock.lock()
        analysisPending = false
        lock.unlock()
    }
}

/// 通知觀察者代幣的保管袋。
///
/// AudioEngine 是 @MainActor 隔離類別，其 deinit 為 nonisolated，
/// 不得存取隔離的 stored property（否則 Swift 6 編譯錯誤）。故把
/// 代幣陣列移出 AudioEngine、收進這個非隔離的專責類別：AudioEngine
/// 釋放時連帶釋放本袋，deinit 在此移除全部觀察者——時機與原本在
/// AudioEngine.deinit 內移除等價。代幣僅在 MainActor 上註冊，
/// deinit 只讀自身陣列並呼叫 thread-safe 的 removeObserver，
/// 無跨隔離域的並發存取。
private final class SessionObserverBag {
    private var tokens: [NSObjectProtocol] = []

    var isEmpty: Bool { tokens.isEmpty }

    func add(_ token: NSObjectProtocol) {
        tokens.append(token)
    }

    deinit {
        for token in tokens {
            NotificationCenter.default.removeObserver(token)
        }
    }
}

/// 【返修批7・F2】逐幀音高讀數的獨立發布盒：latestReading
/// 原掛 AudioEngine 本體、隨分析幀以 ≈94 Hz 發布，凡觀察
/// engine 的視圖（TunerView 本體／ContentView）都被穿透
/// 重算（批 4 的渲染隔離被繞過）。拆出獨立對象後 engine
/// 本體只剩低頻發布（isRunning／diagnostics／權限／錯誤／
/// 設定／音域），讀數只流向真正消費者：TunerViewModel
/// 訂閱 $latest、診斷頁觀察本盒。寫入端不變（主線程、
/// wireReadingCallback 的 assumeIsolated 語境），發布
/// 節律與舊版逐幀一致、數值零變更。
@MainActor
final class ReadingBox: ObservableObject {
    @Published private(set) var latest: PitchReading?

    func publish(_ reading: PitchReading?) {
        latest = reading
    }
}

/// 音訊引擎門面：AVAudioSession 測量模式＋AVAudioEngine 麥克風管線。
///
/// 母本對應：getUserMedia {echoCancellation:false, autoGainControl:false,
/// noiseSuppression:false}（行 9045）→ 原生等價為 AVAudioSession
/// `.measurement` 模式（關閉語音處理）。母本的 Android 專屬門檻適應
/// （IS_ANDROID 分支）為平台特例，原生版不移植。
@MainActor
final class AudioEngine: ObservableObject {
    /// 逐幀讀數發布盒（返修批7・F2，見 ReadingBox 註解；
    /// 取代原掛本體的 latestReading）。
    let readingBox = ReadingBox()
    @Published private(set) var isRunning = false
    @Published private(set) var diagnostics: EngineDiagnostics?
    @Published private(set) var permissionDenied = false
    @Published private(set) var lastError: String?

    /// 設定變更即時同步進引擎核心（分析佇列下一個 hop 生效）。
    @Published var settings = TunerSettings() {
        didSet { core.update(settings: settings, range: range) }
    }
    /// 檢測音域（階段 1 固定預設樂器；樂器庫在階段 4 接入）。
    @Published var range: InstrumentRange = .altoSax {
        didSet { core.update(settings: settings, range: range) }
    }

    private let core: EngineCore
    private var engine: AVAudioEngine?
    /// 最近一次 startEngine 的 uptime（配置變更自愈的去抖基準）。
    private var lastEngineStartUptime: TimeInterval = 0
    /// start() 重入守衛（見 start 註解）。
    private var startInFlight = false
    /// 中斷凍結旗標（.began 已 pause、.ended 未達）：前台
    /// 對帳 reconcileAfterForeground 據此判定殭屍凍結。
    private var interruptionPaused = false
    /// 是否已向 AudioSessionCoordinator 登記（與節拍器共用 session
    /// 時，setActive(false) 由協調器裁決，避免誤殺對方播放）。
    private var sessionAcquired = false
    /// 觀察者代幣由專責保管袋持有，本類釋放時代幣隨袋釋放並自動
    /// 移除觀察者（見 SessionObserverBag）；deinit 不再碰隔離狀態。
    private let observerBag = SessionObserverBag()

    init() {
        core = EngineCore(settings: TunerSettings(), range: .altoSax)
    }

    // MARK: - 啟停

    func start() async {
        // 【全邏輯複查・高】重入守衛：權限請求 await 懸掛期
        // 間 isRunning 尚未置位，第二個 start()（自動開麥與
        // 手動點按/媒體服務重置重疊）可穿過舊守衛、兩台引
        // 擎各裝一個 tap 餵同一核心，第一台永不停止（殭屍
        // 採樣＋隱私指示燈失真）。startInFlight 在 await 前
        // 同步置位、defer 落下，MainActor 串行下原子。
        guard !isRunning, !startInFlight else { return }
        startInFlight = true
        defer { startInFlight = false }
        let granted = await AVAudioApplication.requestRecordPermission()
        guard granted else {
            permissionDenied = true
            return
        }
        permissionDenied = false
        lastError = nil
        do {
            try startEngine()
            isRunning = true
            // 【返修批17・#13】成功啟動即清中斷凍結旗標：
            // 舊版只在 reconcileAfterForeground 清，stop 後
            // 殘留的旗標會令日後回前台對正常引擎誤走一
            // 次恢復路徑（stop 側同步清理，見 stop()）。
            interruptionPaused = false
            if !sessionAcquired {
                AudioSessionCoordinator.shared.acquire(.tuner)
                sessionAcquired = true
                // 【返修批2・增益審計】acquire 後須 applyProfile
                // （與 stop 對稱）：此前漏呼叫——節拍器／Drone
                // 已在播放中才開麥時，型態觀察者收不到 .record
                // 通知、三路播放增益補償永不生效（疊加聽筒
                // 路由為最壞組合，審計根因 #2）。
                AudioSessionCoordinator.shared.applyProfile()
            }
        } catch {
            lastError = error.localizedDescription
            isRunning = false
            // 【返修批17・#4】啟動失敗收尾：configureSession-
            // AndStart 已 setActive(true) 才走到 start() 拋
            // 錯點，而 sessionAcquired 僅成功後置位——不收
            // 尾則 session 殘留在啟用態無人持有（stop() 的
            // 釋放分支以 sessionAcquired 為門、管不到這
            // 次）。未登記者在此補停用；已登記者不碰（其
            // session 由協調器會計持有，另有 stop 路徑）。
            if !sessionAcquired {
                try? AVAudioSession.sharedInstance().setActive(
                    false, options: [.notifyOthersOnDeactivation])
            }
        }
    }

    /// 【返修批7・D4】回前台時對齊權限顯示狀態：用戶可能在
    /// 系統設定改過麥克風權限（授予→撤銷或反之），引擎內的
    /// permissionDenied 須跟上現況，調音頁提示才不失真。
    /// 只同步旗標：不主動申請權限、不啟停引擎（自動啟動由
    /// ContentView 沿 startMicIfAutoEnabled 另行裁決）。
    func refreshPermissionState() {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            permissionDenied = false
        case .denied:
            permissionDenied = true
        case .undetermined:
            break
        @unknown default:
            break
        }
    }

    /// 【全邏輯複查・中／專屬規範 S-2 調音側】前台對帳：
    /// 中斷 .began 後 .ended 未送達（中斷在背景結束等已知
    /// iOS 情形）時引擎停在 pause、isRunning 恆 true、無
    /// 讀數不報錯的殭屍凍結——節拍器側批 8 已有等價對
    /// 帳，調音側補齊。回前台時若仍凍結：重新啟動引擎
    /// 恢復採樣；失敗走 stop() 統一收尾並留 lastError。
    /// 未凍結時恆為 no-op。
    func reconcileAfterForeground() {
        guard isRunning, interruptionPaused else { return }
        interruptionPaused = false
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            try engine?.start()
        } catch {
            lastError = "中断后恢复失败：\(error.localizedDescription)"
            stop()
        }
    }

    func stop() {
        // 【返修批17・#13】停止即清中斷凍結旗標：凍結中手
        // 動 stop 後殘留 true，日後重新 start 成功、回前台
        // 時 reconcileAfterForeground 會誤判殭屍凍結而對
        // 正常引擎多走一次恢復（其 catch 更會升級為
        // stop）。start 成功路徑同步清理（見 start()）。
        interruptionPaused = false
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        // 僅在協調器確認無其他使用者（節拍器運行中）時才停用
        // session；未登記者（未成功 start 過）不碰 session。
        // 尚有播放型使用者時（補強段動態 Mode）：調音退出使組成
        // 轉為僅播放，交協調器切至播放型（.playback）恢復其
        // 外放電平——切換在邊界發生，播放引擎不因此停機。
        if sessionAcquired {
            sessionAcquired = false
            if AudioSessionCoordinator.shared.release(.tuner) {
                try? AVAudioSession.sharedInstance().setActive(
                    false, options: [.notifyOthersOnDeactivation])
            } else {
                AudioSessionCoordinator.shared.applyProfile()
            }
        }
        isRunning = false
    }

    /// 鎖定目標音接線（階段 4）：TunerViewModel 的鎖定狀態變更時
    /// 呼叫；nil = 自動識別（最近音）。
    func setLockedTarget(midi: Int?) {
        core.setLockedTarget(midi: midi)
    }

    // MARK: - 內部

    /// 引擎啟動錯誤（可恢復形）：呈現於調音頁 lastError，
    /// 取代進程級中止（見 startEngine 的防禦註記）。
    enum EngineStartError: LocalizedError {
        case invalidInputFormat(sampleRate: Double, channels: Int)
        var errorDescription: String? {
            switch self {
            case .invalidInputFormat(let sampleRate, let channels):
                // 【返修批7・A4】組裝期經 L10n format 鍵本地化
                // （鍵登記於 supplement 八語）；顯示端再走
                // L10n.t 時已組裝串查無鍵、原樣直出。
                return String(format: L10n.t("麦克风输入格式未就绪（%ld Hz／%ld ch），请重试"),
                              Int(sampleRate), channels)
            }
        }
    }

    private func startEngine() throws {
        let session = AVAudioSession.sharedInstance()
        do {
            try configureSessionAndStart(session, mode: .measurement)
        } catch {
            // 【裝機返修・防禦】實機首裝一點麥克風即退出：
            // .ips 未到手前先做雙層防禦——(1) 下方格式守衛攔
            // installTap 的 NSException 路徑；(2) 可抛錯的
            // setCategory／start 若在 .measurement 下失敗，
            // 退 .default 重試一次（犧牲 AGC 關閉，換不閃退；
            // 檢測路徑與判準不變）。兩次皆敗才交回 UI 顯示。
            try configureSessionAndStart(session, mode: .default)
        }
    }

    private func configureSessionAndStart(_ session: AVAudioSession,
                                          mode: AVAudioSession.Mode) throws {
        // 【返修批2】options 恆含 .defaultToSpeaker：與
        // AudioSessionCoordinator 的錄音型裁決一致——
        // .playAndRecord 預設把播放導向聽筒，本函數若以
        // 空 options 重設 category 會把協調器的揚聲器
        // 路由蓋掉（基準音聽不見／節拍器小聲的根因鏈）。
        try session.setCategory(.playAndRecord, mode: mode,
                                options: [.defaultToSpeaker])
        // IO buffer 壓向硬體下限（規格書 §3.1）：先請求 3 ms，
        // 失敗退 5 ms；實際生效值以 session.ioBufferDuration 為準（診斷顯示）。
        if (try? session.setPreferredIOBufferDuration(0.003)) == nil {
            try? session.setPreferredIOBufferDuration(0.005)
        }
        try session.setActive(true)

        // 【返修批8】輸入增益恆設滿：session 的 inputGain 是
        // 跨 App 持久值（語音備忘錄／通話類 App 可調低），且
        // .measurement 模式關閉系統自動增益後無人託管——原
        // 生路徑從未設定此值，殘值偏低時麥克風「在跑」但訊
        // 號整體低於噪聲門，檢測恆無輸出（實機「校音中但
        // 0.0 Hz」）。可設時恆設 1.0，與母本 getUserMedia
        // 在 iOS 上由系統託管的等效增益對齊；不可設（外接
        // 麥等）時跳過，不影響啟動。
        if session.isInputGainSettable {
            try? session.setInputGain(1.0)
        }

        let audioEngine = AVAudioEngine()
        let input = audioEngine.inputNode
        let format = input.outputFormat(forBus: 0)
        // 格式未就緒（取樣率／聲道為 0）時 installTap 會以
        // NSException 直接中止進程、Swift 層攔不到：先守衛，
        // 改以可恢復錯誤呈現（同上 EngineStartError）。
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw EngineStartError.invalidInputFormat(
                sampleRate: format.sampleRate,
                channels: Int(format.channelCount))
        }
        core.setSampleRate(format.sampleRate)
        core.resetRing()
        Self.wireReadingCallback(core: core, engine: self)
        Self.installInputTap(on: input, format: format, core: core)
        audioEngine.prepare()
        try audioEngine.start()
        engine = audioEngine
        lastEngineStartUptime = ProcessInfo.processInfo.systemUptime

        diagnostics = EngineDiagnostics(
            sampleRate: session.sampleRate,
            ioBufferDuration: session.ioBufferDuration,
            inputLatency: session.inputLatency
        )
        registerSessionObservers()
    }

    /// 【裝機返修・.ips 實證 2026-11-26】tap 閉包必須在
    /// nonisolated 語境形成：在 @MainActor 方法內形成的閉包
    /// 帶 MainActor 隔離註記，AVAudioEngine 在即時音訊線程
    /// 呼叫時觸發 swift_task_checkIsolatedSwift 斷言
    /// （EXC_BREAKPOINT／SIGTRAP，三份 crash log 同棧：
    /// closure #2 in startEngine → TapMessage::Realtime
    /// Messenger_Perform）。麥克風一點即退出的真因。
    nonisolated private static func installInputTap(
        on input: AVAudioInputNode, format: AVAudioFormat, core: EngineCore
    ) {
        input.installTap(onBus: 0, bufferSize: 512, format: format) { buffer, _ in
            core.handleTapBuffer(buffer)
        }
    }

    /// onReading 同理：回調由 EngineCore 的分析佇列呼叫，
    /// 閉包須 nonisolated 形成；主線程跳轉在閉包內以
    /// main.async + assumeIsolated 完成（原設計，合法）。
    nonisolated private static func wireReadingCallback(
        core: EngineCore, engine: AudioEngine
    ) {
        core.onReading = { [weak engine] reading in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    engine?.readingBox.publish(reading)
                }
            }
        }
    }

    private func registerSessionObservers() {
        guard observerBag.isEmpty else { return }
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()

        observerBag.add(center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: session, queue: nil
        ) { [weak self] note in
            guard let rawType = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: rawType)
            else { return }
            Task { @MainActor in
                guard let self, self.isRunning else { return }
                switch type {
                case .began:
                    self.interruptionPaused = true
                    self.engine?.pause()
                case .ended:
                    self.interruptionPaused = false
                    // 中斷自愈（階段 6，藍圖 Pass 標準）：調音
                    // 是用戶主動開啟的監測而非媒體播放，中斷
                    // 結束即嘗試恢復，不以 shouldResume 為門
                    // （該旗標是給播放類的建議）；恢復失敗不
                    // 靜默——寫 lastError（調音頁可見）並落回
                    // 未運行狀態，UI 與現實一致。
                    do {
                        try AVAudioSession.sharedInstance().setActive(true)
                        try self.engine?.start()
                    } catch {
                        // 【返修批7・D7】舊版手寫收尾漏了協調器
                        // 註銷：.tuner 登記殘留，型態裁決永遠以
                        // 為調音在場。改走 stop() 統一收尾（拆
                        // tap／停引擎／release 會計／落回未運行，
                        // 與正常停止路徑對稱）；lastError 先寫，
                        // stop() 不觸碰它。
                        self.lastError = "中断后恢复失败：\(error.localizedDescription)"
                        self.stop()
                    }
                @unknown default:
                    break
                }
            }
        })

        // 路由／格式變更自愈（階段 6）：耳機／外接麥克風插拔
        // 觸發 AVAudioEngineConfigurationChange——舊 tap 格式
        // 可能已失效，整引擎重建（isRunning 與 session 登記
        // 不動）。重建自身的配置變更以 0.75 s 去抖忽略，防
        // 重建→變更→重建的回環。
        observerBag.add(center.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: nil, queue: nil
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isRunning, self.engine != nil,
                      ProcessInfo.processInfo.systemUptime - self.lastEngineStartUptime >= 0.75
                else { return }
                self.engine?.stop()
                self.engine = nil
                do {
                    try self.startEngine()
                } catch {
                    // 【全邏輯複查・中】舊版手寫收尾漏拆 tap
                    // 與協調器註銷（sessionAcquired 殘留、
                    // 型態永遠 .record）——與 D7 同型漏改。
                    // 改走 stop() 統一收尾（引擎已 nil 時其
                    // 拆卸步為 no-op、會計照常結清）。
                    self.lastError = "音频路由变更后重建失败：\(error.localizedDescription)"
                    self.stop()
                }
            }
        })

        observerBag.add(center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: nil, queue: nil
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isRunning else { return }
                self.stop()
                await self.start()
            }
        })
    }
}
