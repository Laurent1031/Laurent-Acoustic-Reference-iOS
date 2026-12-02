import ActivityKit
import Foundation

/// 調音 Live Activity 控制器（返修批 16）：與節拍器控制器
/// 同構（不持有 Activity 引用、start 先清後建、stop 結束全
/// 部同類型活動、失敗靜默不反噬音訊主路徑），生命週期與
/// 調音引擎嚴格同步——TunerViewModel 訂閱 engine.isRunning：
/// 運行即 start（聆聽態）、有效音高幀經節流 update、停止
/// 即 stop。與節拍器活動為不同屬性類型，兩者可同時存在、
/// 互不結束（App 內兩引擎本可同時運行）。
///
/// staleDate：調音無拍點節律，取固定 12 s——App 側心跳
/// 更新（見 TunerViewModel 的節流策略，最長沉默 2 s）恆
/// 在窗內刷新；App 被殺後活動 12 s 內被系統標記過期變
/// 暗，不冒充運行中，ContentView 啟動時再徹底清除殘留。
@MainActor
final class TunerLiveActivityController {
    static let shared = TunerLiveActivityController()

    private var lastState: TunerActivityAttributes.ContentState?
    private var startTask: Task<Void, Never>?
    /// 【返修批17・#5】世代計數（start/stop 競態收尾）：
    /// stop 的結束遍歷可能跑在 start 的 request 落地之
    /// 前，遍歷結束不到這次新建的活動、留殭屍。start
    /// 捕獲當前世代、stop 與新 start 皆推進世代；request
    /// 落地後世代已變者由 start 自己立即結束該活動。
    private var generation = 0

    private init() {}

    private var staleDate: Date { Date().addingTimeInterval(12) }

    func start(state: TunerActivityAttributes.ContentState) {
        lastState = state
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        generation += 1
        let startGeneration = generation
        startTask?.cancel()
        startTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for existing in Activity<TunerActivityAttributes>.activities {
                await existing.end(nil, dismissalPolicy: .immediate)
            }
            guard !Task.isCancelled else { return }
            do {
                let activity = try Activity.request(
                    attributes: TunerActivityAttributes(),
                    content: ActivityContent(state: state, staleDate: self.staleDate),
                    pushType: nil)
                // 【返修批17・#5】request 在途時 stop／新
                // start 已推進世代：這次活動不該存在，自行
                // 結束（stop 的遍歷已跑過、等不到它）。
                if startGeneration != self.generation {
                    await activity.end(nil, dismissalPolicy: .immediate)
                }
            } catch {
                // 權限或系統拒絕：靜默放棄（檔頭原則）。
            }
        }
    }

    func update(state: TunerActivityAttributes.ContentState) {
        guard state != lastState else { return }
        lastState = state
        let content = ActivityContent(state: state, staleDate: staleDate)
        Task { @MainActor in
            for activity in Activity<TunerActivityAttributes>.activities {
                await activity.update(content)
            }
        }
    }

    /// 心跳：以現行狀態重發一次（繞過內容去重），只為刷新
    /// staleDate——調音沉默期／穩定音高期內容不變，但活動
    /// 不該因此被系統標記過期。由 TunerViewModel 的節流時
    /// 鐘以 2 s 間隔呼叫（見該檔 serviceTunerActivityClock）。
    func refreshStaleDate() {
        guard let lastState else { return }
        let content = ActivityContent(state: lastState, staleDate: staleDate)
        Task { @MainActor in
            for activity in Activity<TunerActivityAttributes>.activities {
                await activity.update(content)
            }
        }
    }

    func stop() {
        // 【返修批17・#5】推進世代：在途的 start request
        // 落地後自察世代已變、自行結束（見 start）。
        generation += 1
        lastState = nil
        startTask?.cancel()
        startTask = nil
        Task { @MainActor in
            for activity in Activity<TunerActivityAttributes>.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    /// 啟動清理（ContentView onAppear、調音引擎未運行時）：
    /// 結束系統上全部同類型活動，清上一進程殘留。
    func endAllActivities() {
        stop()
    }
}
