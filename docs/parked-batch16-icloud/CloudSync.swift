import Foundation

/// iCloud 同步（返修批 16）：以 NSUbiquitousKeyValueStore
/// 同步整份 AppStateFile 快照（收藏、自訂樂器、全部設定——
/// 即現行落盤 JSON 本體，一個鍵整份存取）。
///
/// 選型（KVS vs CloudKit）：快照體積實測——預設狀態約
/// 1.2–1.8 KB；自訂樂器約 350–450 B／件（名稱＋移調＋音
/// 域＋分類），100 件約 45 KB；背景圖 Data 不入快照（批 5
/// 分檔存 Documents），故整份快照現實上限 <100 KB。KVS
/// 上限：單鍵 1 MB、總量 1 MB、最多 1024 鍵——本方案用
/// 2 鍵（數據＋時間戳）、體積不足上限一成。CloudKit 的容
/// 器／記錄／衝突合併能力對「單用戶單快照 last-write-
/// wins」屬過度設計，且需容器配置與更多 entitlement，
/// 故選 KVS。推送側另設 512 KB 硬守衛，異常膨脹時跳過
/// 推送、純本地不受影響。
///
/// 策略（任務書裁決）：
/// - 衝突：last-write-wins（以 updatedAt 時間戳判定）；
///   本地檔案永遠保留一份（雲端只作鏡像，套用遠端也先
///   寫本地檔，見 AppStore.applyRemoteSnapshot）。
/// - 首次啟用不得覆蓋本地：本機從未同步過（everSynced
///   旗標）或雲端為空時，一律本地推送上雲、不套用遠端。
/// - iCloud 未登入／不可用：ubiquityIdentityToken 為 nil
///   時全部雲端操作直接跳過；KVS 讀寫本身不拋錯，失敗
///   靜默——零報錯、零打擾，純本地行為與批 16 前一致。
/// - 背景圖不隨同步：快照僅含 bgKind／bgColor 字串；新
///   設備套用後自訂背景圖缺失，payload 解析回 nil 自然
///   降級為純色／預設（Theme.swift 既有行為），不崩潰。
@MainActor
enum CloudSync {
    private static let dataKey = "laurent.state.v1.data"
    private static let updatedAtKey = "laurent.state.v1.updatedAt"
    private static let everSyncedKey = "laurent.cloudSync.everSynced"
    /// 推送體積硬守衛（KVS 單鍵上限 1 MB 的一半）。
    private static let maxPushBytes = 512 * 1024

    private static var store: NSUbiquitousKeyValueStore { .default }

    /// iCloud 身份可用（已登入）。nil 時全部操作跳過。
    static var isAvailable: Bool {
        FileManager.default.ubiquityIdentityToken != nil
    }

    private static var everSynced: Bool {
        get { UserDefaults.standard.bool(forKey: everSyncedKey) }
        set { UserDefaults.standard.set(newValue, forKey: everSyncedKey) }
    }

    /// 本地每次成功落盤後呼叫（AppStore.persist 寫入成功
    /// 分支）：整份快照＋時間戳推上 KVS。不可用／超限靜
    /// 默跳過。
    static func push(data: Data, updatedAt: Date) {
        guard isAvailable, data.count <= maxPushBytes else { return }
        store.set(data, forKey: dataKey)
        store.set(updatedAt.timeIntervalSince1970, forKey: updatedAtKey)
        _ = store.synchronize()
        everSynced = true
    }

    /// 啟動 bootstrap（AppStore.init 賦值前）：只在「本機
    /// 已同步過且雲端時間戳比本地新」時回傳遠端快照（數
    /// 據＋其時間戳）供套用；首次啟用（未同步過）或雲端
    /// 為空 → 推本地上雲、回傳 nil（本地數據絕不被首次
    /// 同步覆蓋）。
    static func bootstrap(localData: Data, localUpdatedAt: Date)
        -> (data: Data, updatedAt: Date)? {
        guard isAvailable else { return nil }
        _ = store.synchronize()
        let remoteData = store.data(forKey: dataKey)
        let remoteTs = store.double(forKey: updatedAtKey)
        guard everSynced, let remoteData, remoteTs > 0 else {
            push(data: localData, updatedAt: localUpdatedAt)
            return nil
        }
        if remoteTs > localUpdatedAt.timeIntervalSince1970 {
            return (remoteData, Date(timeIntervalSince1970: remoteTs))
        }
        // 本地較新：補推上雲，保持鏡像新鮮。
        if localData != remoteData {
            push(data: localData, updatedAt: localUpdatedAt)
        }
        return nil
    }

    /// 註冊外部變更通知（其他設備寫入）：時間戳比本地新
    /// 才回調套用（附遠端時間戳）。回調在任意線程觸發，
    /// 轉交 MainActor。
    static func observeExternalChanges(
        localUpdatedAt: @escaping @MainActor () -> Date,
        onRemote: @escaping @MainActor (Data, Date) -> Void
    ) {
        NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: store, queue: nil) { _ in
            Task { @MainActor in
                guard isAvailable else { return }
                let remoteTs = store.double(forKey: updatedAtKey)
                guard remoteTs > localUpdatedAt().timeIntervalSince1970,
                      let data = store.data(forKey: dataKey) else { return }
                onRemote(data, Date(timeIntervalSince1970: remoteTs))
            }
        }
    }
}
