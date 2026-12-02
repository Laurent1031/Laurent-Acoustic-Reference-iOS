# 返修批 16 iCloud 同步——摘除暫存（2026-12-02）

Laurent 2026-12-02 08:21 裁決「icloud 部分先不要」，批 16 的 iCloud 同步已從本地源碼乾淨摘出，本目錄完整保存摘除內容，日後要加回照下列步驟復原即可（其餘三項——靈動島音高、觸覺調音、App Intents——未受影響）。

## 內容清單

| 檔案 | 內容 |
|---|---|
| `CloudSync.swift` | 新檔原檔全文（原路徑 `AcousticReference/Models/CloudSync.swift`，5108 B） |
| `AppStore-icloud-access.diff` | unified diff（批 16 改前 → 批 16 含 iCloud 版），涵蓋 AppStore 三處接入：①init 賦值前 bootstrap（含 `let snapshot`→`var snapshot`）②persist 寫盤成功分支推送＋`lastSnapshotUpdatedAt`／`isApplyingRemoteSnapshot` 兩屬性 ③運行期外部變更觀察者註冊＋`applyRemoteSnapshot` 方法整段 |
| `entitlements-icloud.diff` | unified diff：`AcousticReference.entitlements` 新增註解 3 行＋`com.apple.developer.ubiquity-kvstore-identifier` 鍵值 2 行 |
| `pbxproj-icloud-lines.txt` | pbxproj 中 CloudSync 的 4 行原文（含摘除前行號）：PBXBuildFile `A10000000000000000000056`、PBXFileReference `B10000000000000000000056`、Models 群組 children 一行、App target Sources 一行 |

## 復原步驟

1. 把 `CloudSync.swift` 放回 `AcousticReference/Models/CloudSync.swift`。
2. 在專案根目錄執行 `patch -p1 < docs/parked-batch16-icloud/AppStore-icloud-access.diff`（或照 diff 手工貼回三處）。
3. 同法套用 `entitlements-icloud.diff`。
4. pbxproj：照 `pbxproj-icloud-lines.txt` 把 4 行加回——BuildFile／FileReference 兩行分別接在 AppIntents 對應行之後（ID 序 …55→…56）、children 行加進 Models 群組、Sources 行加進 App target 的 Sources 段（與 FileReference 同群組歸屬：Models）。
5. i18n 無需處理：批 16 未為 iCloud 新增任何鍵（已以 diff 實證，第五節 5 鍵全屬靈動島／觸覺）。
6. 復原後按批 16 變更報告第四節「必驗風險／實機必驗項」驗收（免費個人團隊簽名與 AltServer 重簽後 entitlement 存活為首驗）。
