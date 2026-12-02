import AVFoundation
import AudioToolbox
import Foundation

/// AVAudioSession 的共享使用者登記：調音（錄音）與節拍器（播放）
/// 可同時運行（母本兩者並行、WebAudio 同一 AudioContext），只有
/// 最後一個使用者退出時才允許 setActive(false)，避免一方停機
/// 誤殺另一方的音訊。
final class AudioSessionCoordinator: @unchecked Sendable {
    static let shared = AudioSessionCoordinator()

    enum User: Hashable, Sendable {
        case tuner
        case metronome
        /// Drone 持續音（階段 4）：純播放，與調音錄音／節拍器同
        /// session 共存，規則一致。
        case drone
    }

    private let lock = NSLock()
    private var users: Set<User> = []

    func acquire(_ user: User) {
        lock.lock()
        users.insert(user)
        lock.unlock()
    }

    /// 登記退出；回傳 true 表示已無任何使用者，呼叫方應停用 session。
    @discardableResult
    func release(_ user: User) -> Bool {
        lock.lock()
        users.remove(user)
        let empty = users.isEmpty
        lock.unlock()
        return empty
    }

    func isActive(_ user: User) -> Bool {
        lock.lock()
        let value = users.contains(user)
        lock.unlock()
        return value
    }

    // MARK: - 動態 Mode 切換（補強段，採納自 iOS 藍圖）

    /// Session 型態：有調音（錄音）在場 → 錄音型；只剩播放型
    /// 使用者（節拍器／Drone）→ 播放型；無人 → nil（不干預，
    /// 停用由最後退出者自行處理）。
    enum SessionProfile: Sendable {
        case record
        case playback
    }

    func desiredProfile() -> SessionProfile? {
        lock.lock()
        defer { lock.unlock() }
        if users.contains(.tuner) { return .record }
        return users.isEmpty ? nil : .playback
    }

    /// 依目前使用者組成套用 category／mode，與現況相同則不重設
    /// （避免無謂的硬體重配置）。切換時機由各引擎在 acquire／
    /// release 後呼叫：組成改變才可能觸發實際切換。
    ///
    /// 錄音型：.playAndRecord + .measurement（關 AGC／降噪，
    /// 規格書 §3.1；代價是外放電平被系統壓低——母本網頁版無
    /// 此問題，此為原生 measurement 模式的已知特性）。
    /// 播放型：.playback + .default，恢復正常外放電平（節拍器
    /// 與 Drone 在僅播放時不應被 measurement 壓低音量）。
    ///
    /// 注意：啟用中切 category 會觸發系統音訊路徑重配置，正在
    /// 播放的引擎不停止（AVAudioEngine 不因 category 變更而
    /// 停機），但可能有極短的電平瞬態——切換只發生在使用者
    /// 組成改變的邊界（調音啟停的那一刻），不在播放中途無故
    /// 發生；瞬態幅度待裝機實測（見補強段報告風險點）。
    func applyProfile() {
        guard let profile = desiredProfile() else {
            notifyProfileObservers(nil)
            return
        }
        let session = AVAudioSession.sharedInstance()
        switch profile {
        case .record:
            if session.category != .playAndRecord || session.mode != .measurement
                || !session.categoryOptions.contains(.defaultToSpeaker) {
                // 【返修批2 根因修正】options 必須含
                // .defaultToSpeaker：.playAndRecord 預設把
                // 播放輸出導向聽筒（earpiece），音量極低——
                // 實機「基準音放不了（聽不見）／所有音效
                // 尤其是節拍器很小」的共同根因（調音開麥後
                // session 停在錄音型，全部播放都被導去
                // 聽筒）。調音 App 的播放恆應走揚聲器。
                try? session.setCategory(.playAndRecord, mode: .measurement,
                                         options: [.defaultToSpeaker])
            }
        case .playback:
            if session.category != .playback || session.mode != .default {
                try? session.setCategory(.playback, mode: .default, options: [])
            }
        }
        notifyProfileObservers(profile)
    }

    // MARK: - 型態觀察（階段 6：播放增益補償接線）

    /// 型態觀察者：applyProfile 每次裁決出與上次不同的型態時
    /// 通知（播放引擎據此開／關 measurement 增益補償）。閉包
    /// 在呼叫 applyProfile 的線程同步觸發（現行呼叫點全在
    /// MainActor），觀察者自行跳回所需隔離域；註冊回傳的
    /// token 供移除（引擎為長生命週期單例式對象，實務上不
    /// 移除，接口備齊）。
    private var profileObservers: [UUID: (SessionProfile?) -> Void] = [:]
    private var lastNotifiedProfile: SessionProfile?
    private var hasNotifiedProfile = false

    @discardableResult
    func addProfileObserver(_ observer: @escaping (SessionProfile?) -> Void) -> UUID {
        let token = UUID()
        lock.lock()
        profileObservers[token] = observer
        lock.unlock()
        return token
    }

    func removeProfileObserver(_ token: UUID) {
        lock.lock()
        profileObservers[token] = nil
        lock.unlock()
    }

    private func notifyProfileObservers(_ profile: SessionProfile?) {
        lock.lock()
        if hasNotifiedProfile, lastNotifiedProfile == profile {
            lock.unlock()
            return
        }
        hasNotifiedProfile = true
        lastNotifiedProfile = profile
        let observers = Array(profileObservers.values)
        lock.unlock()
        // 鎖外觸發：觀察者可能回呼協調器（如引擎在回調內再
        // applyProfile），持鎖觸發會死鎖。
        for observer in observers {
            observer(profile)
        }
    }
}

/// measurement 模式播放增益補償（階段 6）：
///
/// 依據：《架構演進方案》§04 音頻子系統表 iOS 列——
/// .measurement「可能降低外放電平，需在播放節拍器/Drone 時
/// 動態切換或在軟體層適當增益補償」；藍圖 §4.1 同旨。動態
/// 切換已於補強段落地（僅播放 → .playback＋.default 恢復
/// 電平）；本補償針對「測量中同時播放」的組成態（調音開麥
/// ＋節拍器／Drone／UI 音效同場），該態下 category 必須留在
/// .playAndRecord＋.measurement，只能在播放鏈內補增益。
///
/// 兩份文件均未給 dB 數值，以下為工程值，推導自各播放鏈的
/// 合成峰值餘量（程式碼內的振幅表），待階段 7 以 SPL 實測
/// 校準（量測 .measurement 與 .default 兩態的外放電平差，
/// 若實測差異與此不符以實測為準回調本表）：
/// - Drone：【全邏輯複查・中更正】舊註寫 targetAmplitude
///   ≤ 0.32、峰值 ≲ 0.5，與定版振幅表不符（實際 0.33–
///   0.48，fork 0.48／sine 0.45 最高；波形經峰值歸一後
///   乘 targetAmplitude，再疊 chorus wet 與 Haas）。按
///   實值推導：fork／sine 於 .record 組成態疊 +6 dB 的
///   理論峰值可越過 1.0，舊註宣稱的餘量不存在。本值
///   （6.0 dB）為返修批 2 裝機裁決（當時病灶是音量過
///   小、Laurent 實機接受），不在無量測下回調；最終以
///   G9 SPL 實測校準為準（量測兩態電平差與失真），
///   在此之前本推導不得再被引用為「有餘量」的依據。
/// - 節拍器：ClickSynth.amp 強拍 0.78 × 包絡峰值係數 1.1
///   ≈ 0.86 理論峰值 → +3 dB（×1.41）；帶通路徑的實際樣本
///   峰值低於包絡峰值，此值留削波觀察項（階段 7 驗）。
/// - UI 音效：母本 uiSound 增益 ≤ 0.25 級 → +6 dB 餘量充足。
/// 補償以 AVAudioUnitEQ 的 globalGain 實現（播放鏈各插一
/// 級），型態離開 .record 即歸 0 dB——補償只存在於
/// measurement 組成態，不污染僅播放型態的母本電平。
enum PlaybackGainCompensation {
    static let droneDB: Float = 6.0
    /// 【返修批2・增益審計】3.0 → 6.0：舊值按理論峰值推導、
    /// 對 measurement 的實際電平損失明顯不足；點擊緩衝已
    /// 逐音色正規化至 0.80 峰值（ClickSynth.renderAll）。
    /// 【返修批18・專項 A-1 更正】舊註稱疊 +6 dB 後的削波
    /// 風險「由 measurement 輸出衰減對沖」——該衰減量從
    /// 未量測，不得再作對沖依據：按實值，click 峰值
    /// 0.80 ×2.0（+6 dB）= 理論 1.60 FS，越界組合實存。
    /// 硬防線已改由三條播放鏈的 limiter 承擔（見檔尾
    /// PlaybackLimiter）；SPL 實測校準仍列後續（G9，
    /// 見 enum 頭註）。
    static let metronomeDB: Float = 6.0
    /// 【返修批2・增益審計】6.0 → 9.0，且 UISoundEngine 的
    /// specs 增益已整體 ×2（母本 WebAudio 原值在原生環境
    /// 先天過小，峰值原僅 −32 至 −26 dBFS）。
    static let uiSoundDB: Float = 9.0

    /// 型態 → 補償值：.record（measurement）回 path 值，
    /// 其餘（.playback／nil）回 0。
    static func gainDB(profile: AudioSessionCoordinator.SessionProfile?,
                       pathValue: Float) -> Float {
        profile == .record ? pathValue : 0
    }
}

/// 播放鏈削波硬防線（返修批18・震動音效專項檢查 A-1）：
/// 三條播放鏈（節拍器／Drone／UI 音效）各於補償 EQ 之
/// 後、mainMixer 之前插一級本工廠產出的 dynamics
/// processor，設為 limiter 形。
///
/// 取捨（專項改法 (a) 與 (b) 二選一）：採 (a) limiter，
/// 不採 (b) 補償值按各鏈峰值反推保守值——(b) 會在 SPL
/// 實測（G9）之前先動返修批2 裝機裁決的補償電平、改掉
/// 聽感電平關係，且須逐鏈反推；limiter 不改任何鏈的標
/// 稱電平，只在峰值逼近門檻時動作。參數對照母本總線
/// DynamicsCompressor 的 threshold −0.5 dBFS：
/// threshold −0.5 dB、headRoom 取最小 0.1 dB（輸出上
/// 限 ≈ −0.4 dBFS）、attack 1 ms、release 50 ms；
/// expansionRatio = 1 關閉向下擴展段（斜率 1、增益恆
/// 等，不改低電平尾音）；overallGain 0。
///
/// 不動作區（等價依據）：播放型態（補償 0 dB）下各鏈
/// 峰值——click 正規化 0.80、Drone targetAmplitude
/// ≤0.48＋chorus／Haas wet、UI 音效峰值 ≈0.10——均低
/// 於 −0.5 dBFS（≈0.944），limiter 恆不動作、聽感零
/// 變化；僅錄音型態疊補償後的理論越界組合（click
/// 1.60 FS、Drone fork／organ 可越 1.0）落入其工作
/// 區，被削峰至門檻——此為防線本旨（防削波優先於該
/// 組合的理論電平）。【返修批19 更正】節拍器試聽鏈
/// 自本批起比照正式鏈插補償 EQ＋本 limiter（專項
/// A-2），舊註「不經補償、不設本級」作廢。
///
/// 【返修批20 更正・CI run #70 實證】批 18 寫的
/// `AVAudioUnitDynamicsProcessor` 類型在 SDK 中不存在
/// （蘋果文件無此類、AVAudioUnit 子類只有 Effect／
/// Generator／MIDIInstrument／TimeEffect），CI 編譯
/// cannot find type in scope。DynamicsProcessor 是
/// 傳統 Audio Unit、無型別化 AVAudioUnit 子類：正規定
/// 式為 AVAudioUnitEffect(audioComponentDescription:)
/// 以 kAudioUnitType_Effect／
/// kAudioUnitSubType_DynamicsProcessor／
/// kAudioUnitManufacturer_Apple 實例化，再經
/// AudioUnitSetParameter 以 kDynamicsProcessorParam_*
/// 設參（批 18 的參數名本就源自這組常數，一一對應）。
/// 參數值逐字沿用批 18：threshold −0.5、headRoom
/// 0.1、expansionRatio 1、attackTime 0.001、
/// releaseTime 0.05、overallGain 0
/// （kDynamicsProcessorParam_OverallGain；同義的
/// MasterGain 已被蘋果標 Deprecated，不用）。
/// ExpansionThreshold 不設：expansionRatio＝1 時擴展
/// 段斜率為 1、增益恆等，門檻值不影響增益（與批 18
/// 未設此項等價）。參數於 AU 初始化前寫入（與
/// AVAudioUnitEQ 型別化屬性的內部做法相同，引擎
/// attach／prepare 初始化時生效）。
enum PlaybackLimiter {
    static func make() -> AVAudioUnitEffect {
        let description = AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: kAudioUnitSubType_DynamicsProcessor,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0)
        let unit = AVAudioUnitEffect(audioComponentDescription: description)
        let audioUnit = unit.audioUnit
        func setParameter(_ parameter: AudioUnitParameterID, _ value: Float) {
            _ = AudioUnitSetParameter(audioUnit, parameter,
                                      kAudioUnitScope_Global, 0, value, 0)
        }
        setParameter(kDynamicsProcessorParam_Threshold, -0.5)
        setParameter(kDynamicsProcessorParam_HeadRoom, 0.1)
        setParameter(kDynamicsProcessorParam_ExpansionRatio, 1)
        setParameter(kDynamicsProcessorParam_AttackTime, 0.001)
        setParameter(kDynamicsProcessorParam_ReleaseTime, 0.05)
        setParameter(kDynamicsProcessorParam_OverallGain, 0)
        return unit
    }
}
