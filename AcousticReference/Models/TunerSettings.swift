import Foundation

/// 噪聲門三檔（母本 gateMap，行 9530）：以置中訊號 RMS 為門檻，
/// 低於門檻視為無聲、檢測直接回絕。
enum NoiseGateProfile: String, CaseIterable, Codable, Sendable {
    case low
    case mid
    case high

    /// 母本 gateMap：low 0.004／mid 0.009／high 0.022。
    var rmsThreshold: Double {
        switch self {
        case .low: return 0.004
        case .mid: return 0.009
        case .high: return 0.022
        }
    }
}

/// 阻尼（平滑）三檔（母本 dampingCfg，行 9577）。
enum DampingProfile: String, CaseIterable, Codable, Sendable {
    case fast
    case balanced
    case smooth

    /// 中位數窗長（母本 win）。
    var medianWindow: Int {
        switch self {
        case .fast: return 3
        case .balanced: return 5
        case .smooth: return 7
        }
    }

    /// 頻率 EMA 係數（母本 freqAlpha）。
    var frequencyAlpha: Double {
        switch self {
        case .fast: return 0.48
        case .balanced: return 0.28
        case .smooth: return 0.16
        }
    }

    /// 音分臨界阻尼 spring 的 response（母本 springResponse）。
    var springResponse: Double {
        switch self {
        case .fast: return 0.16
        case .balanced: return 0.22
        case .smooth: return 0.30
        }
    }

    /// 母本 centsAlpha（fast 0.5／balanced 0.32／smooth 0.18）。
    /// 注意：母本音高路徑實際未使用此值（音分一律走 spring），
    /// 此處僅為參數對照完整性保留，勿在平滑邏輯中使用。
    var centsAlphaUnused: Double {
        switch self {
        case .fast: return 0.5
        case .balanced: return 0.32
        case .smooth: return 0.18
        }
    }
}

/// 調音器設定快照。預設值 = 母本 createDefaultProfile（行 6211）與
/// state 初始值（行 6249 起）：A4 442.0、容差 3、阻尼 balanced、
/// 噪聲門 mid、律制 equal、純律主音 pc 0。
/// Codable 為逐欄 decodeIfPresent＋預設（自訂實作於下方
/// extension）：日後新增欄位時舊檔只退該欄預設，不整份丟棄。
struct TunerSettings: Equatable, Codable, Sendable {
    /// A4 基準頻率，範圍 430–450（母本 setA4 鉗制，行 8631）。
    var a4: Double = 442.0
    /// 準音容差（音分），母本預設 3（行 6222）。
    var toleranceCents: Double = 3.0
    var damping: DampingProfile = .balanced
    var noiseGate: NoiseGateProfile = .mid
    var temperament: Temperament = .equal
    /// 純律主音 pitch class（母本 justTonicPc，預設 0）。
    var justTonicPc: Int = 0
    /// 震動回饋總開關（母本 state.hapticsOn，預設 true）：
    /// 門控 HapticsEngine 全部輸出（規格書 §3.6）。
    var hapticsOn: Bool = true
    /// UI 音效總開關（母本 state.soundsOn，行 6269，預設 true、
    /// 隨 app 設定落盤 行 8108）：門控 UISoundEngine 全部輸出；
    /// 與 hapticsOn 為兩個獨立開關（母本設定頁並列兩開關）。
    var soundsOn: Bool = true
    /// 【返修批16】調音觸感開關（原生專屬，母本無）：門控調音
    /// 專屬觸感層——接近漸強提示、入容差輕震、鎖定棘輪（見
    /// TunerViewModel 的接近狀態機與 HapticsEngine.tuning-
    /// ProximityCue）。與總開關 hapticsOn 疊加生效：總開關關
    /// 時全引擎靜默；本開關只關調音層，節拍器逐拍震動與 UI
    /// 輕觸不受影響。預設 true（與批 16 前的既有行為一致）。
    var tuningHapticsOn: Bool = true

    /// A4 步進（母本行 8638／8645）：±0.5 Hz，先 round 到 0.1，再鉗 [430, 450]。
    mutating func stepA4(by delta: Double) {
        let stepped = ((a4 + delta) * 10).rounded() / 10
        a4 = min(450, max(430, stepped))
    }

    /// A4 讀數點擊循環預設（母本行 8653）：[440, 442, 443]。
    static let a4Presets: [Double] = [440, 442, 443]
}

// MARK: - Codable（逐欄容錯：缺欄退預設，保舊檔升級不丟設定）

extension TunerSettings {
    private enum CodingKeys: String, CodingKey {
        case a4, toleranceCents, damping, noiseGate, temperament
        case justTonicPc, hapticsOn, soundsOn, tuningHapticsOn
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = TunerSettings()
        // 【返修批7・C1／C6】逐欄容錯（型別不符只退該欄預設，
        // 不再 throw 拖垮整份）＋數值鉗制：a4 沿母本 setA4 的
        // [430, 450]、容差沿匯入端的 [0.5, 10]、主音 pc 正規
        // 化至 0–11——手改 JSON 的越界值不直進引擎。
        a4 = min(450, max(430,
            c.tolerantDecodeIfPresent(Double.self, forKey: .a4) ?? defaults.a4))
        toleranceCents = min(10, max(0.5,
            c.tolerantDecodeIfPresent(Double.self, forKey: .toleranceCents)
                ?? defaults.toleranceCents))
        damping = c.tolerantDecodeIfPresent(DampingProfile.self, forKey: .damping)
            ?? defaults.damping
        noiseGate = c.tolerantDecodeIfPresent(NoiseGateProfile.self, forKey: .noiseGate)
            ?? defaults.noiseGate
        temperament = c.tolerantDecodeIfPresent(Temperament.self, forKey: .temperament)
            ?? defaults.temperament
        let rawPc = c.tolerantDecodeIfPresent(Int.self, forKey: .justTonicPc)
            ?? defaults.justTonicPc
        justTonicPc = ((rawPc % 12) + 12) % 12
        hapticsOn = c.tolerantDecodeIfPresent(Bool.self, forKey: .hapticsOn)
            ?? defaults.hapticsOn
        soundsOn = c.tolerantDecodeIfPresent(Bool.self, forKey: .soundsOn)
            ?? defaults.soundsOn
        tuningHapticsOn = c.tolerantDecodeIfPresent(Bool.self, forKey: .tuningHapticsOn)
            ?? defaults.tuningHapticsOn
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(a4, forKey: .a4)
        try c.encode(toleranceCents, forKey: .toleranceCents)
        try c.encode(damping, forKey: .damping)
        try c.encode(noiseGate, forKey: .noiseGate)
        try c.encode(temperament, forKey: .temperament)
        try c.encode(justTonicPc, forKey: .justTonicPc)
        try c.encode(hapticsOn, forKey: .hapticsOn)
        try c.encode(soundsOn, forKey: .soundsOn)
        try c.encode(tuningHapticsOn, forKey: .tuningHapticsOn)
    }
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
