import ActivityKit
import Foundation

/// 調音 Live Activity 的屬性與內容狀態（返修批 16）：與
/// MetronomeActivityAttributes 同構但獨立類型——App 內調音
/// 與節拍器可同時運行（母本語義），兩種活動各自獨立生命
/// 週期、可同時存在於鎖屏／靈動島，互不結束對方。本檔同
/// 時編入 App 與 AcousticWidgets 擴展兩 target：App 側由
/// TunerLiveActivityController 建立／更新／結束，擴展側由
/// ActivityConfiguration 渲染。
///
/// 全部動態量放 ContentState；顯示字串一律由 App 側以
/// L10n 組裝後下發（擴展無查表能力，與節拍器活動同制）。
struct TunerActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// 是否有有效音高（false＝聆聽中：引擎運行但暫無
        /// 有效讀數，渲染側顯示佔位）。
        var hasPitch: Bool = false
        /// 主顯示音名全串（App 側組裝：音名＋八度，如 "A4"、
        /// "E♭3"，跟隨記譜／實音顯示模式，與調音頁主顯示
        /// 同源）。無音高時為佔位 "––"。
        var noteName: String = "––"
        /// 音分偏差整數（四捨五入；顯示與方向判定同源）。
        var cents: Int = 0
        /// 音分文字（App 側組裝："+12¢"／"-3¢"／"0¢"）。
        var centsText: String = ""
        /// 方向：-1 偏低／0 容差內／+1 偏高（以現行容差
        /// 判定，與調音頁 isInTune 同源）。
        var direction: Int = 0
        /// 方向文字（App 側本地化："偏低"／"偏高"／"准音"）。
        var directionText: String = ""
        /// 是否在容差內（渲染側綠色語義）。
        var isInTune: Bool = false
        /// 標題（App 側本地化："调音"）。
        var titleText: String = "调音"
    }

    /// 活動身份資訊（建立後不可變）：目前無需攜帶——樂器
    /// 名運行中可改、不屬身份，放 ContentState 外的考量
    /// 與節拍器 timbreName 相同，此處從簡不設欄位。
}
