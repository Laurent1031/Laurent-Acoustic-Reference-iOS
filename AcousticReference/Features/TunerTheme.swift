import SwiftUI
import UIKit

/// 調音主畫面的設計 token，逐項對照母本 CSS 變量（index.html 行 151–198）。
///
/// 深色：--accent #77C3FF、--ok #56E5B2、--needle-color #EDF5FD、
/// --text-primary #EDF5FD、--text-secondary rgba(235,235,245,.6)、
/// --text-muted rgba(235,235,245,.34)。
/// 淺色：--accent #095FA8、--ok #008563、--needle-color #13283C、
/// --text-primary #13283C、--text-secondary #344D63、--text-muted #51657A；
/// 音名準音色淺色另用 #00694E（母本行 4645 的對比度修正）。
/// 偏差弧的「偏高」色 #FFB061 為母本 paintGauge 寫死值，雙主題相同。
///
/// 樂池暗紅（補強段新增第三態，母本無）：近黑底＋全套前景收進
/// 紅色譜、低亮度護夜視——accent 深紅、ok 亮朱紅（在單色紅
/// 環境中以亮度而非色相區分準音）、文字為暗紅白；節拍光色、
/// 推子填充、收藏星等原本的高亮色面一律改走 pit token，
/// 不得有漏網亮色（逐處核對見補強段報告的主題掃描表）。
/// pit 的 isDark = true：所有以 isDark 分支的透明度／材質選擇
/// 沿用深色行為，系統層另以 preferredColorScheme(.dark) 強制
/// 材質與選單走深色渲染（ContentView）。
struct TunerTheme {
    enum Kind: Sendable {
        case light
        case dark
        case pit
    }

    let kind: Kind
    var isDark: Bool { kind != .light }
    var isPit: Bool { kind == .pit }
    let accent: Color
    let ok: Color
    /// 音名大字在準音／鎖定時的顏色（淺色與 --ok 不同，見上）。
    let okText: Color
    let needle: Color
    let textPrimary: Color
    let textSecondary: Color
    let textMuted: Color
    /// 偏差弧偏高色（母本 #FFB061 寫死）。
    let sharp: Color
    /// 警示色（母本 --warn：深色 #FFD60A／淺色 #FF9500，行 157／196）：
    /// 收藏星標蹦出特效的火花色（母本 .burst-dot）。
    let warn: Color
    /// 削波警示色（補強段新增）：深 #FF453A／淺 #D70015（系統
    /// red 的深淺對應值）；pit 用亮橙紅，在單色紅環境中靠
    /// 色溫與亮度跳出。
    let clipWarning: Color
    /// 節拍圓點點亮漸層（母本 dotCell 寫死值）：強拍綠系、
    /// 一般藍系、預備拍琥珀系；pit 全部收進紅色譜。
    let beatStrongGradient: [Color]
    let beatNormalGradient: [Color]
    let countInGradient: [Color]
    /// 推子填充漸層（母本 .fader 填充：深色近白三段／淺色近白
    /// 兩段）；pit 改暗紅三段，避免整條亮白成為最亮色面。
    let faderFillColors: [Color]
    /// 推子圖示色：被填充覆蓋時（母本寫死 #0B4FD6）／未覆蓋時
    /// （深色白／淺色 #3A3A3C）；pit 改暗紅白系。
    let faderGlyphCovered: Color
    let faderGlyphUncovered: Color
    /// 收藏星色（母本寫死 #FFD60A，雙主題同）；pit 改暗琥珀。
    let favoriteStar: Color
    /// 自訂背景 payload（裝機返修批）：非 nil 時 background
    /// 改渲染自訂層；kind 沿解析時的淺／深基底（由背景亮度
    /// 判定，見 AppStore.customBackgroundIsLight）。
    var customBackground: CustomBackground? = nil

    enum CustomBackground: Sendable {
        case color(UInt32)
        case image(Data)
    }

    /// 依主題偏好與系統外觀解析（補強段）：.system 沿用母本
    /// 「隨系統」；.light/.dark 強制；.pit 樂池暗紅。
    static func resolve(preference: AppTheme, system: ColorScheme) -> TunerTheme {
        switch preference {
        case .pit: return .pit
        case .dark: return .dark
        case .light: return .light
        case .system: return system == .dark ? .dark : .light
        // 無 payload 的保底（正式路徑走四參數版）：隨系統。
        case .custom: return system == .dark ? .dark : .light
        }
    }

    /// 相容入口（舊呼叫點語義 = 跟隨系統）。
    static func resolve(_ scheme: ColorScheme) -> TunerTheme {
        resolve(preference: .system, system: scheme)
    }

    /// 自訂背景入口（裝機返修批）：preference == .custom 且
    /// 有 payload 時，以亮度判定選淺／深基底並掛上自訂層；
    /// 其餘情形與三參數版同。
    static func resolve(preference: AppTheme, system: ColorScheme,
                        customBackground: CustomBackground?,
                        customIsLight: Bool) -> TunerTheme {
        if preference == .custom, let customBackground {
            var theme = customIsLight ? TunerTheme.light : TunerTheme.dark
            theme.customBackground = customBackground
            return theme
        }
        return resolve(preference: preference, system: system)
    }

    static let dark = TunerTheme(
        kind: .dark,
        accent: Color(hex: 0x77C3FF),
        ok: Color(hex: 0x56E5B2),
        okText: Color(hex: 0x56E5B2),
        needle: Color(hex: 0xEDF5FD),
        textPrimary: Color(hex: 0xEDF5FD),
        textSecondary: Color(red: 196 / 255, green: 214 / 255, blue: 231 / 255, opacity: 1),
        // 【五維審計・排版項6】muted 0.34 在近黑底上對比
        // ≈2.4:1，承載資訊的小字（數據卡標籤/tile 標題）
        // 遠低於 AA。升 0.55（≈4.9:1）；純裝飾元素如需
        // 更弱層級，另以 opacity 疊加處理，不回降令牌。
        textMuted: Color(red: 159 / 255, green: 181 / 255, blue: 201 / 255, opacity: 1),
        sharp: Color(hex: 0xFFB061),
        warn: Color(hex: 0xFFD60A),
        clipWarning: Color(hex: 0xFF453A),
        beatStrongGradient: [Color(hex: 0x3CE068), Color(hex: 0x28B850)],
        beatNormalGradient: [Color(hex: 0x2B95FF), Color(hex: 0x77C3FF)],
        countInGradient: [Color(hex: 0xFFB340), Color(hex: 0xFFB061)],
        faderFillColors: [Color.white, Color.white, Color(hex: 0xEDF1F9)],
        faderGlyphCovered: Color(hex: 0x0B4FD6),
        faderGlyphUncovered: .white,
        favoriteStar: Color(hex: 0xFFD60A)
    )

    static let light = TunerTheme(
        kind: .light,
        accent: Color(hex: 0x095FA8),
        ok: Color(hex: 0x008563),
        okText: Color(hex: 0x00694E),
        needle: Color(hex: 0x13283C),
        textPrimary: Color(hex: 0x13283C),
        textSecondary: Color(hex: 0x344D63),
        textMuted: Color(hex: 0x51657A),
        sharp: Color(hex: 0xB04B08),
        warn: Color(hex: 0xFF9500),
        clipWarning: Color(hex: 0xD70015),
        beatStrongGradient: [Color(hex: 0x3CE068), Color(hex: 0x28B850)],
        beatNormalGradient: [Color(hex: 0x2B95FF), Color(hex: 0x77C3FF)],
        countInGradient: [Color(hex: 0xFFB340), Color(hex: 0xB04B08)],
        faderFillColors: [Color.white, Color(hex: 0xF7FAFF)],
        faderGlyphCovered: Color(hex: 0x0B4FD6),
        faderGlyphUncovered: Color(hex: 0x3A3A3C),
        favoriteStar: Color(hex: 0xFFD60A)
    )

    /// 樂池暗紅調色盤：整體亮度壓低、色相收進紅—橙紅段。
    /// ok 用最亮的朱紅 #FF5A36 與 accent 深紅拉開亮度差，
    /// 在單色環境中仍可一眼分辨準音；sharp 反用深紅（偏高側
    /// 弧段在暗背景上呈暗紅，與 ok 的亮形成對照）。
    static let pit = TunerTheme(
        kind: .pit,
        accent: Color(hex: 0xE47769),
        ok: Color(hex: 0xFF5A36),
        okText: Color(hex: 0xFF5A36),
        needle: Color(hex: 0xE8CFC8),
        textPrimary: Color(hex: 0xD8B4AC),
        // 【五維審計・排版項6】pit 次級文字原對比
        // secondary ≈2.9:1、muted ≈1.9:1（近乎不可讀）：
        // 基色提亮一檔 (216,150,140)→(226,170,160)、
        // alpha 升至 0.72／0.52。
        textSecondary: Color(red: 226 / 255, green: 170 / 255, blue: 160 / 255, opacity: 0.72),
        textMuted: Color(red: 226 / 255, green: 170 / 255, blue: 160 / 255, opacity: 0.77),
        sharp: Color(hex: 0xC25545),
        warn: Color(hex: 0xC98F3D),
        clipWarning: Color(hex: 0xFF7847),
        beatStrongGradient: [Color(hex: 0xFF6A4D), Color(hex: 0xD63A22)],
        beatNormalGradient: [Color(hex: 0xC74B3C), Color(hex: 0x8E2418)],
        countInGradient: [Color(hex: 0xE08A3C), Color(hex: 0xB85C1E)],
        faderFillColors: [Color(hex: 0x8E3B32), Color(hex: 0x6E2A24), Color(hex: 0x4A1D18)],
        faderGlyphCovered: Color(hex: 0xFFD9CF),
        faderGlyphUncovered: Color(hex: 0xD8B4AC),
        favoriteStar: Color(hex: 0xC98F3D)
    )

    var onAccent: Color { isDark ? (isPit ? Color(hex: 0x240706) : Color(hex: 0x071827)) : .white }

    @ViewBuilder
    var background: some View {
        if let customBackground {
            customBackgroundView(customBackground)
        } else {
            themedBackground
        }
    }

    /// 自訂背景層（母本 bgGradientFor／wpLayer 等價，返修批4
    /// 可讀性重做）：
    /// 純色 = 165° 線性漸層（+16 → 原色 → −26，舊 −54 把底
    /// 部壓得過暗、與判定用亮度脫節）＋左上徑向高光（+32
    /// 淡出），再疊可讀性罩層：深底（白字）加黑 0.16、淺底
    /// （深字）加白 0.16——把中灰等死角底色推離對比交叉點，
    /// 任選底色字都不糊。
    /// 圖片 = 等比填滿＋放大 1.08 裁邊（防模糊邊緣透底）＋
    /// 高斯模糊 22＋降飽和 0.82，再按基底壓罩層（深底黑
    /// 0.38／淺底白 0.42）：照片只留氛圍，不再與文字搶
    /// 注意力（Laurent 點名「背景要模糊，不能造成閱讀障礙」）。
    @ViewBuilder
    private func customBackgroundView(_ bg: CustomBackground) -> some View {
        switch bg {
        case .color(let hex):
            ZStack {
                LinearGradient(
                    colors: [Self.shade(hex, 16), Color(hex: hex),
                             Self.shade(hex, -26)],
                    startPoint: UnitPoint(x: 0.08, y: 0),
                    endPoint: UnitPoint(x: 0.62, y: 1))
                RadialGradient(
                    colors: [Self.shade(hex, 32).opacity(0.7),
                             Self.shade(hex, 32).opacity(0)],
                    center: UnitPoint(x: 0.18, y: 0),
                    startRadius: 0, endRadius: 460)
                // 可讀性罩層：把底色整體推向字色相反側。
                (isDark ? Color.black.opacity(0.16)
                        : Color.white.opacity(0.16))
            }
        case .image(let data):
            if let uiImage = UIImage(data: data) {
                ZStack {
                    GeometryReader { geo in
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFill()
                            .scaleEffect(1.08)
                            .saturation(0.82)
                            .blur(radius: 22)
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                    }
                    (isDark ? Color.black.opacity(0.38)
                            : Color.white.opacity(0.42))
                }
            } else {
                Color.black
            }
        }
    }

    /// 母本 shadeHex 同義：三通道同加 amount 並鉗制 0–255。
    static func shade(_ hex: UInt32, _ amount: Int) -> Color {
        let r = Double(min(255, max(0, Int((hex >> 16) & 0xFF) + amount))) / 255
        let g = Double(min(255, max(0, Int((hex >> 8) & 0xFF) + amount))) / 255
        let b = Double(min(255, max(0, Int(hex & 0xFF) + amount))) / 255
        return Color(red: r, green: g, blue: b)
    }

    @ViewBuilder
    private var themedBackground: some View {
        switch kind {
        case .dark:
            LinearGradient(colors: [Color(hex: 0x162F46), Color(hex: 0x0E2032), Color(hex: 0x08111D)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        case .pit:
            ZStack {
                Color.black
                RadialGradient(
                    colors: [Color(hex: 0x140404), Color.clear],
                    center: .top, startRadius: 0, endRadius: 560
                )
                // 【返修批8】同 dark 的環境微光，換樂池暗紅
                // 家族、濃度更收。
                RadialGradient(
                    colors: [Color(hex: 0xC25545).opacity(0.12), Color.clear],
                    center: UnitPoint(x: 0.10, y: 0.04),
                    startRadius: 0, endRadius: 340)
                RadialGradient(
                    colors: [Color(hex: 0xD63A22).opacity(0.05), Color.clear],
                    center: UnitPoint(x: 0.92, y: 0.40),
                    startRadius: 0, endRadius: 380)
            }
        case .light:
            ZStack {
                LinearGradient(colors: [.white, Color(hex: 0xE7EFF5)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
    }
}

extension TunerTheme {
    /// 玻璃 tint 色版：淺＝白、深＝#1C1C1E、樂池＝深紅黑。
    var glassTintBase: Color {
        switch kind {
        case .light: return .white
        case .dark: return Color(hex: 0x1A3045)
        case .pit: return Color(red: 26 / 255, green: 9 / 255, blue: 9 / 255)
        }
    }

    /// 分段切換的選中膠囊：液態玻璃本體（返修批13）。
    /// 批 12 的扁平填充被 Laurent 指「液态感不见了」——
    /// 改回真玻璃（.regular＋深 tint）：折射、邊緣高光、
    /// 虹彩都在；「選中背景變化」（批 12 參考圖要求）由
    /// tint 的深度給出（深色壓黑、淺色提白、樂池壓深
    /// 紅），「顏色變化」由 accent 前景給出，兩者並存。
    var segmentedPillGlass: Glass {
        switch kind {
        case .light: return .regular.tint(.white.opacity(0.5))
        case .dark: return .regular.tint(.black.opacity(0.4))
        case .pit: return .regular.tint(
            Color(red: 16 / 255, green: 4 / 255, blue: 4 / 255).opacity(0.55))
        }
    }

    /// 全 App 統一的玻璃配方（對齊 iOS 27 系統玻璃）：
    /// tint alpha = 0.05 + 0.37t（t = (不透明度−8)/88，
    /// 預設 50 → ≈0.227；【返修批9】曲線，函數頭舊註曾
    /// 停留在批 8 值 0.02+0.16t，邏輯補查同步更正）。
    /// interactive 版供「整體即玻璃」
    /// 的按鍵本體（頂欄圓鈕等），按壓形變由玻璃本體給出。
    /// 【返修批2】alpha 曲線曾上調（0.03+0.24t）：舊版在
    /// 近黑頁面上玻璃與背景幾乎同色，實機看「完全沒有
    /// 玻璃感」；深色 tint 色版提亮至 #26262A 拉開層次。
    /// 【返修批8】曲線回调至 0.02+0.16t：批7 實機整體讀作
    /// 不透明乳灰塑膠（Laurent 點名要「真的液態玻璃、透
    /// 明」）——tint 是把系統玻璃推向塑料的主因；玻璃感改
    /// 由頁面底的微光漸層（themedBackground）提供可折射
    /// 內容承載，不再靠染色硬撐。
    func glass(_ opacity: Int, interactive: Bool = false) -> Glass {
        let t = min(1, max(0, (Double(opacity) - 8) / 88))
        // 【返修批11・折射恢復】批10 的透明優先過頭：本
        // 體改 .clear＋tint 壓至 0.02+0.22t 後，實機玻
        // 璃本體幾乎消失、折射隨之不見（Laurent 點名
        // 「折射也不见了」）。定版：本體回 .regular（系
        // 統玻璃的折射與漫射本體），tint 曲線以批9 他
        // 認可「有一部分」的 0.05+0.37t 為錨、略降至
        // 0.04+0.30t（預設 50 → ≈0.183）；批10 的描邊
        // ／穹光／內影立體層保留。透明與折射的平衡點
        // 在此，不再往 .clear 方向調。
        let base = Glass.regular.tint(glassTintBase.opacity(0.04 + 0.30 * t))
        return interactive ? base.interactive() : base
    }

    /// 選中鏡片的玻璃（返修批3・嚴格 iOS 27 標準；返修批8
    /// 改 .clear）：無 tint 的系統真玻璃——返修批2 的白
    /// tint（深 0.26／淺 0.85）在實機讀作不透明的扁平灰白
    /// 膠囊，Laurent 點名「不是真液態玻璃，不是透明」。
    /// 批3 去 tint 後用 .regular：透明度、邊緣折射、鏡面
    /// 高光全由 glassEffect 本體按背後內容即時算出。批7
    /// 實機 .regular 鏡片在深色軌道上仍呈一層乳灰（regular
    /// 自帶的漫射霧面），Laurent 再點名要透明——批8 改用
    /// .clear 變體：系統為多彩／媒體背景設計的清透玻璃，
    /// 幾乎無霧面、只留折射與邊緣高光，正是他給的液態玻
    /// 璃參考圖（厚玻璃本體、透明、內部折射、邊緣色散）
    /// 在系統玻璃裡的對應物。選中字 textPrimary 粗體在清
    /// 透鏡片上直接可讀（批7 實機選中字被乳灰鏡片吃掉的
    /// 問題隨之消失）。
    var lensGlass: Glass {
        .clear.interactive()
    }

    // MARK: - 返修批9・液態玻璃組件系統（Laurent 的 iOS 27 規範）

    /// 漸變高光內描邊配色（規範一：1px、非對稱——左上亮
    /// 白鏡面反射 → 右下虹彩微光，模擬玻璃邊緣折射高
    /// 光）。系統玻璃自帶邊緣光暈，此描邊補足其在深色
    /// 頁底上的鏡面定義；pressed 提亮＝規範三的激活態
    /// 「增強內部冷光、微凹折射」。
    func glassStrokeColors(pressed: Bool = false) -> [Color] {
        // 【五維審計・設計項6】pit 分支（原只分深/淺，pit
        // 沿用深色藍紫虹彩——違反卷首 pit 紀律「不得有漏
        // 網亮色」）：白光段改暖紅白、虹彩段改朱紅/琥珀。
        if isPit {
            let warmWhite = Color(red: 0.91, green: 0.81, blue: 0.78)
            return [warmWhite.opacity(pressed ? 0.58 : 0.38),
                    warmWhite.opacity(0.10),
                    Color(red: 1.0, green: 0.42, blue: 0.30)
                        .opacity(pressed ? 0.28 : 0.17),
                    Color(red: 0.88, green: 0.54, blue: 0.24).opacity(0.12),
                    warmWhite.opacity(0.05)]
        }
        if isDark {
            // 【返修批10】深色描邊整體提亮（首站 0.40→0.55、
            // 虹彩 0.18→0.22）：批9 實機邊緣定義不足、玻璃
            // 輪廓在近黑底上消失，鏡面邊是透明玻璃在深底
            // 上成立的主因。
            return [Color.white.opacity(pressed ? 0.78 : 0.55),
                    Color.white.opacity(0.12),
                    Color(red: 0.62, green: 0.55, blue: 1.0)
                        .opacity(pressed ? 0.36 : 0.22),
                    Color(red: 0.40, green: 0.85, blue: 1.0).opacity(0.14),
                    Color.white.opacity(0.06)]
        }
        return [Color.white.opacity(pressed ? 0.95 : 0.80),
                Color.white.opacity(0.28),
                Color(red: 0.62, green: 0.55, blue: 1.0).opacity(0.22),
                Color.white.opacity(0.10)]
    }

    var glassStrokeGradient: LinearGradient {
        LinearGradient(colors: glassStrokeColors(),
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// 按壓態描邊（與無參屬性同名易混，獨立命名）。
    func glassPressedStrokeGradient(_ pressed: Bool) -> LinearGradient {
        LinearGradient(colors: glassStrokeColors(pressed: pressed),
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// 虹彩散射（規範二）：玻璃內部的流體色彩——左上藍
    /// →中段紫→右下青，極低 alpha 只給色溫不給形狀，避
    /// 免死板純色毛玻璃。
    var glassIridescentWash: LinearGradient {
        // 【返修批10】散射 alpha 深 0.055→0.08、淺
        // 0.045→0.06：批9 實機幾乎不可見，流動感不出。
        let a = isDark ? 0.08 : 0.06
        // pit 變體（同描邊理由）：紅→朱紅→琥珀。
        if isPit {
            return LinearGradient(
                colors: [Color(red: 1.0, green: 0.35, blue: 0.22).opacity(a),
                         Color(red: 0.85, green: 0.23, blue: 0.13).opacity(a * 0.8),
                         Color(red: 0.88, green: 0.54, blue: 0.24).opacity(a * 0.7),
                         Color.clear],
                startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        return LinearGradient(
            colors: [Color(red: 0.04, green: 0.52, blue: 1.0).opacity(a),
                     Color(red: 0.75, green: 0.35, blue: 0.95).opacity(a * 0.8),
                     Color(red: 0.39, green: 0.82, blue: 1.0).opacity(a * 0.7),
                     Color.clear],
            startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// 左上徑向高光：日光折射的主光斑（淺色模式＝清透
    /// 水波高光、深色模式＝深邃流光，alpha 隨主題）。
    /// pit 用暖紅白（同 textPrimary 色溫），不用純白。
    var glassRadialHighlight: RadialGradient {
        let base: Color = isPit
            ? Color(red: 0.91, green: 0.81, blue: 0.78) : .white
        return RadialGradient(
            // 【返修批10】深色 0.10→0.15（同描邊理由）。
            colors: [base.opacity(isDark ? 0.15 : 0.32), .clear],
            center: .topLeading, startRadius: 0, endRadius: 190)
    }

    /// 不透明度底填充 alpha：與 glass() 的 tint 共同受
    /// 「玻璃不透明度」驅動。【返修批11】0.22t → 0.30t
    /// （隨 glass() 折射恢復同步回升，見 glass() 註）。
    func glassBaseFillAlpha(_ opacity: Int) -> Double {
        let t = min(1, max(0, (Double(opacity) - 8) / 88))
        return 0.30 * t
    }
}

/// 動畫令牌（專屬系統・動效分工）：全 App 動畫曲線的
/// 單一真源——果凍按壓／鏡片歸位／浮動進出／頁面切換／
/// 亮斑呼吸五族，任何新動畫先入此表再使用，禁止散落
/// 字面 spring。開屏彈簧族自成一格（SplashView 內，
/// 批7 定版單一彈簧敘事，不併入本表）。
enum AppMotion {
    /// 果凍按壓：按鍵、晶片、滑桿拇指。
    static let jelly = Animation.spring(response: 0.31, dampingFraction: 0.74)
    /// 鏡片歸位與 morph：分段鏡片、選中態位移。
    static let lens = Animation.spring(response: 0.30, dampingFraction: 0.85)
    /// 浮動元素進出：節拍器膠囊、浮層。
    static let capsule = Animation.spring(response: 0.32, dampingFraction: 0.9)
    /// 頁面模式切換交叉淡化。
    static let pageFade = Animation.easeInOut(duration: 0.19)
    static let settle = Animation.spring(response: 0.36, dampingFraction: 0.78)
    static let glowIn = Animation.easeOut(duration: 0.095)
    static let glowOut = Animation.easeOut(duration: 0.38)
}

// MARK: - 液態玻璃（全量替換・2026-11-26 Laurent 指示）

// A shared pointer in window coordinates. Only the small specular overlays
// observe changes. No second gesture recognizer is installed on a button.
private struct SurfaceLightKey: EnvironmentKey {
    static let defaultValue: GlowSpotModel? = nil
}

extension EnvironmentValues {
    var surfaceLight: GlowSpotModel? {
        get { self[SurfaceLightKey.self] }
        set { self[SurfaceLightKey.self] = newValue }
    }
}

private struct MovingReflection<S: InsettableShape>: View {
    @ObservedObject var source: GlowSpotModel
    let shape: S
    let theme: TunerTheme

    var body: some View {
        if let spot = source.spot {
            GeometryReader { proxy in
                let frame = proxy.frame(in: .global)
                let radius = min(132, max(74, frame.width * 0.42))
                if frame.width > 0, frame.height > 0,
                   frame.insetBy(dx: -radius, dy: -radius).contains(spot.point) {
                    let origin = UnitPoint(x: (spot.point.x - frame.minX) / frame.width,
                                           y: (spot.point.y - frame.minY) / frame.height)
                    let light = theme.isPit ? theme.accent : Color.white
                    let rim = RadialGradient(colors: [light, theme.accent.opacity(0.48), .clear],
                                             center: origin, startRadius: 0, endRadius: radius)
                    ZStack {
                        shape.fill(rim).opacity(theme.isPit ? 0.045 : 0.095)
                        shape.strokeBorder(rim, lineWidth: 1.5).opacity(theme.isPit ? 0.43 : 0.88)
                    }
                    .opacity(spot.fading ? 0 : 1)
                    .animation(spot.fading ? AppMotion.glowOut : nil, value: spot.fading)
                }
            }
        }
    }
}

struct GlassFinish<S: InsettableShape>: View {
    let shape: S
    let theme: TunerTheme
    @Environment(\.surfaceLight) private var light
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        ZStack {
            if !solid {
                shape.fill(LinearGradient(
                    colors: [(theme.isPit ? theme.accent : .white).opacity(theme.isPit ? 0.04 : 0.105),
                             .clear, .black.opacity(0.045)], startPoint: .top, endPoint: .bottom))
                shape.strokeBorder(theme.glassStrokeGradient, lineWidth: 0.85)
                if !reduced, let light {
                    MovingReflection(source: light, shape: shape, theme: theme)
                }
            } else {
                shape.strokeBorder(theme.textSecondary.opacity(0.30), lineWidth: 1)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct GlassSurface<S: InsettableShape>: View {
    let shape: S
    let theme: TunerTheme
    let glassOpacity: Int
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        ZStack {
            if solid {
                shape.fill(theme.glassTintBase)
            } else {
                shape.fill(theme.glassTintBase.opacity(theme.glassBaseFillAlpha(glassOpacity)))
                    .glassEffect(theme.glass(glassOpacity), in: shape)
            }
            GlassFinish(shape: shape, theme: theme)
        }
        .allowsHitTesting(false)
    }
}

extension View {
    /// `.background(.ultraThinMaterial, in:)` 的玻璃不透明度
    /// 等價入口：全 App 玻璃背景一律經此，設定值即時驅動、
    /// 兩頁＋彈窗一致。
    func glassBackground<S: InsettableShape>(in shape: S, theme: TunerTheme,
                                             glassOpacity: Int) -> some View {
        background {
            GlassSurface(shape: shape, theme: theme, glassOpacity: glassOpacity)
        }
    }
}

// MARK: - 統一分段切換（返修批12）

/// Keep the live page stable while exploring the track. GestureState restores
/// the lens automatically if scrolling, a sheet or the OS cancels the drag.
struct SegmentedSwitch<Option: Hashable>: View {
    let options: [(option: Option, title: String, symbol: String?)]
    @Binding var selection: Option
    let theme: TunerTheme
    let glassOpacity: Int
    var fontSize: CGFloat = 13
    var height: CGFloat = 30
    @State private var width: CGFloat = 0
    @GestureState private var scrub: DragGesture.Value?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var solid

    private var segment: CGFloat { max(0, width - 4) / CGFloat(max(1, options.count)) }
    private func isHorizontal(_ drag: DragGesture.Value) -> Bool {
        abs(drag.translation.width) > abs(drag.translation.height) * 1.3 &&
        abs(drag.translation.height) < height && segment > 0 && options.count > 1
    }
    private func index(at x: CGFloat) -> Int {
        min(max(0, Int((x - 2) / max(1, segment))), max(0, options.count - 1))
    }

    var body: some View {
        let selected = options.firstIndex { $0.option == selection } ?? 0
        let preview = scrub.map { index(at: $0.location.x) } ?? selected
        let rest = CGFloat(selected) * segment
        let raw = scrub.map { $0.location.x - 2 - segment / 2 } ?? rest
        let travel = max(0, width - segment - 4)
        let offset = reduced ? CGFloat(preview) * segment : min(travel, max(0, raw))
        let velocity = min(1, abs(scrub?.velocity.width ?? 0) / 1450)
        let stretch = reduced || scrub == nil ? 0 : 0.025 + 0.075 * velocity

        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { idx in
                let item = options[idx]
                Button {
                    if scrub == nil, selection != item.option { selection = item.option }
                } label: {
                    HStack(spacing: 5) {
                        if let symbol = item.symbol {
                            Image(systemName: symbol).font(.system(size: fontSize - 1, weight: .semibold))
                        }
                        Text(item.title)
                            .font(.system(size: fontSize, weight: idx == preview ? .semibold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(idx == preview ? theme.accent : theme.textPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(height: height)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(idx == selected ? [.isSelected] : [])
            }
        }
        .padding(2)
        .background(alignment: .leading) {
            if segment > 2 {
                ZStack {
                    if solid {
                        Capsule().fill(theme.accent.opacity(0.22))
                    } else {
                        Capsule().fill(theme.accent.opacity(scrub == nil ? 0.105 : 0.18))
                            .glassEffect(theme.lensGlass, in: Capsule())
                    }
                    Capsule().strokeBorder(theme.glassPressedStrokeGradient(scrub != nil), lineWidth: 1)
                }
                .frame(width: segment - 2, height: height - 2)
                .shadow(color: .black.opacity(0.13), radius: 3, y: 1)
                .scaleEffect(x: 1 + stretch, y: 1 - stretch * 0.38)
                .offset(x: 3 + offset)
                .animation(scrub == nil && !reduced ? AppMotion.lens : nil, value: offset)
                .animation(scrub == nil && !reduced ? AppMotion.jelly : nil, value: stretch)
                .allowsHitTesting(false)
            }
        }
        .glassBackground(in: Capsule(), theme: theme, glassOpacity: glassOpacity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .simultaneousGesture(
            DragGesture(minimumDistance: 10, coordinateSpace: .local)
                .updating($scrub) { drag, state, transaction in
                    transaction.animation = nil
                    state = isHorizontal(drag) ? drag : nil
                }
                .onEnded { drag in
                    guard isHorizontal(drag) else { return }
                    let next = options[index(at: drag.location.x)].option
                    if selection != next { selection = next }
                }
        )
        .onChange(of: selection) { _, _ in HapticsEngine.shared.tap(milliseconds: 4) }
    }
}

/// 捲動列晶片的玻璃選中態（收藏／目標／速度預置等橫滑列
/// 內的晶片無法跨項拖動，鏡片改以逐片同款亮玻璃呈現，
/// 與分段鏡片同語言；返修批2 起廢 accent 藍 tint 與藍
/// 描邊，理由同分段鏡片的去 tint 裁決）。
struct GlassChipBackground: View {
    let selected: Bool
    let theme: TunerTheme
    let glassOpacity: Int
    /// 已在玻璃軌道內的晶片（樂器庫分類列）：未選中不另
    /// 鋪玻璃（避免玻璃疊玻璃發糊），只留選中鏡片。
    var bareUnselected: Bool = false

    var body: some View {
        if selected {
            Capsule()
                .fill(.clear)
                .glassEffect(theme.lensGlass, in: Capsule())
                // 【返修批9】與分段鏡片同款漸變高光描邊
                // （規範一）；投影減輕（0.28→0.20、半徑
                // 5→4）：批8 起的方向是去灰暈、留鏡面邊。
                .overlay {
                    Capsule().strokeBorder(theme.glassStrokeGradient,
                                           lineWidth: 1)
                }
                .shadow(color: Color.black.opacity(theme.isDark ? 0.20 : 0.12),
                        radius: 4, x: 0, y: 2)
        } else if bareUnselected {
            Color.clear
        } else {
            GlassSurface(shape: Capsule(), theme: theme,
                         glassOpacity: glassOpacity)
        }
    }
}


extension Color {
    /// #RRGGBB（ColorPicker 自選色回寫背景用；取 sRGB 三通道）。
    var hexString: String? {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        else { return nil }
        return String(format: "#%02X%02X%02X",
                      Int((r * 255).rounded()),
                      Int((g * 255).rounded()),
                      Int((b * 255).rounded()))
    }

    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

/// 全域按壓回饋（母本 .glass-press）：按下 brightness
/// 1.12＋saturate 1.12、0.25 s 緩動。原生多數按鍵此前用
/// .plain、無任何按壓回饋，按下如石沉大海——Laurent 實機
/// 「按不到或沒用」的一半是這個。此 style 只改亮度/飽和，
/// 不動版面；逐處以 .plain 換用（玻璃鏡片內部按鍵除外，
/// 其回饋由鏡片動畫本身給出）。
/// 【返修批9・果凍微交互】依 Laurent 組件規範三：按壓
/// 加凝膠彈性縮放（0.94）＋低阻尼 spring（0.52）——放
/// 手時帶一次 overshoot 回彈，如水滴受壓復原；亮度提
/// 升即規範的「按壓折射亮度增強」。
struct GlassPressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduced ? 0.972 : 1)
            .brightness(configuration.isPressed ? 0.065 : 0)
            .animation(reduced ? nil : (configuration.isPressed
                ? .easeOut(duration: 0.085) : AppMotion.jelly), value: configuration.isPressed)
    }
}
