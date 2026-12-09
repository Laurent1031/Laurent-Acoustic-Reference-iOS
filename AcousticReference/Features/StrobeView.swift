import SwiftUI

/// 頻閃主顯示（頻閃主模式段，Laurent 2026-11-26 定版：頻閃為
/// 預設主模式、錶盤指針退為輔助）。與 GaugeView 共用 320×190
/// 設計坐標與等比映射（正圓不變形），佔用同一顯示區高度預算。
///
/// 圖案：同心三環分段盤（外 36 段／中 24 段／內 12 段，佔空比
/// 0.52），三環同角旋轉——比照機械頻閃盤（一只盤面上多圈刻紋
/// 同步轉動）；多環不對應不同泛音，只提供盤面質感與不同半徑
/// 的運動參照（單一基頻相位驅動，避免多泛音相位互相打架）。
/// 頂部固定冠標（同 GaugeView 0 位冠標）作靜止參照，中心轂點。
///
/// 旋轉：相位錨點（phase／time）由 StrobePhaseTracker 以分析
/// 幀率（≈94 Hz）給出。舊法（批 21 前）每顯示幀以錨點相位＋
/// angularRate 外推直接作圖——顯示位置即量測相位的原始累加，
/// 每個新錨點把逐 hop 量測殘差整筆以位置階梯灌入（≈94 Hz），
/// 慢轉（小音分偏差）時階梯與真實位移同量級，呈細碎抖動而
/// 不絲滑（指針路徑已於返修批 4 以顯示時鐘插值治過同病，
/// 頻閃位置鏈當時未跟進）。【返修批 22】改顯示側連續積分：
/// 本 View 自持 displayPhase／displayRate，每顯示幀以
/// displayRate 連續積分位置，displayRate 以 τ=50 ms 趨近
/// 追蹤器 angularRate（斜率連續；穩態兩者相等，偏差→轉速
/// 映射 2π·Δf 不變），再以 τ=90 ms 比例回收與錨點外推
/// 目標的最短弧殘差——錨點階梯攤平為連續拉回，長期位置仍
/// 鎖定量測相位。追蹤器與錨點語義零變更，只改顯示時間平
/// 滑。無訊號或已靜止時 paused（凍結圖案、不耗電）。
///
/// 方向約定：patternPhase 遞增（偏高）→ 旋轉角為正 → 本坐標系
/// （y 向下）正角為視覺順時針，即偏高順時針、偏低逆時針。
/// rotationSign 是唯一符號開關：裝機實測若方向相反，只改此
/// 常數（追蹤器與數據鏈不動）。
///
/// 可信度渲染：亮段不透明度 = 0.30＋0.70×confidence、底帶
/// 0.10＋0.06×confidence（麥克風未開再 ×0.7）；無持續音時
/// 追蹤器凍結相位並衰減可信度，圖案自然靜止淡化，不亂轉。
/// 準音時亮段轉 ok 色（與錶盤針色邏輯一致），其餘 accent。
struct StrobeView: View {
    /// 相位錨點（弧度，於 anchorDate 時刻）。
    let phase: Double
    /// 角速度（弧度／秒，帶符號）。
    let rate: Double
    /// 相位錨點的牆鐘時刻（ViewModel 自分析 uptime 換算）。
    let anchorDate: Date
    /// 可信度 0…1。
    let confidence: Double
    let micActive: Bool
    let inTune: Bool
    let theme: TunerTheme

    /// 旋轉符號開關（見類註解）：+1 = 偏高順時針。
    private static let rotationSign: Double = 1

    /// 顯示側相位驅動狀態（返修批 22，見類註解）：參考型別
    /// 盒，僅由 Canvas 繪製閉包在主線程存取；不經 @Published
    /// 發布（TimelineView 本就逐幀重繪，位置無需再觸發視圖
    /// 更新）。displayPhase 恆歸一至 [0, 2π)。
    private final class PhaseDriver {
        var displayPhase: Double?
        var displayRate: Double = 0
        var lastDate: Date?
    }

    @State private var driver = PhaseDriver()

    // 盤面幾何（設計坐標 320×190）：中心 (160, 100)、外環
    // 中心半徑 84、厚 14（外緣 91、頂 y=9，底 184）。冠標
    // 佔 y 7–13、繪於環之後——頂段與外環帶域重疊 ≈4pt
    // 為有意的覆蓋式靜止參照（亮段轉至頂部時被冠標局
    // 部遮蓋，即其標記功能；舊註「不重疊」與實現不符，
    // 全邏輯複查更正）。
    private static let cx: Double = 160
    private static let cy: Double = 100
    private static let rings: [(radius: Double, thickness: Double, segments: Int)] = [
        (84, 14, 36),
        (62, 12, 24),
        (40, 10, 12),
    ]
    private static let duty: Double = 0.52

    // 【返修批18・A2】盤面幾何預建：底帶（三環雙 ellipse）
    // 與亮段（phase = 0 的點列）只依賴設計常數，舊版在
    // 120 Hz TimelineView 每幀重建全部 Path（亮段 36 段
    // 逐點三角函數 ≈288 點）。改為型別級預建一次：底帶
    // 直接 fill；亮段每幀以繞盤心的剛體旋轉矩陣套用預
    // 建 Path（旋轉為等距變換，點列相對幾何不變，與逐
    // 點加 phase 數學等價、浮點差異在 1e-13 設計單位
    // 級）；冠標與轂同預建。繪製順序與 z 序完全不變。
    private static let bandPaths: [Path] = rings.map { ring in
        var band = Path()
        let rOut = ring.radius + ring.thickness / 2
        let rIn = ring.radius - ring.thickness / 2
        band.addEllipse(in: CGRect(
            x: cx - rOut, y: cy - rOut, width: 2 * rOut, height: 2 * rOut))
        band.addEllipse(in: CGRect(
            x: cx - rIn, y: cy - rIn, width: 2 * rIn, height: 2 * rIn))
        return band
    }

    private static let litPaths: [Path] = rings.map { ring in
        litSectorsPath(center: CGPoint(x: cx, y: cy), ring: ring, phase: 0)
    }

    private static let crownPath: Path = {
        var crown = Path()
        crown.move(to: CGPoint(x: cx, y: 13))
        crown.addLine(to: CGPoint(x: cx - 3.6, y: 7))
        crown.addLine(to: CGPoint(x: cx + 3.6, y: 7))
        crown.closeSubpath()
        return crown
    }()

    private static let hubPath = Path(
        ellipseIn: CGRect(x: cx - 5, y: cy - 5, width: 10, height: 10))

    /// 圖案已靜止 → 暫停 TimelineView；麥克風未開恆暫停。
    /// 【返修批7・F4】舊條件要求 confidence 落底才暫停：準音
    /// 持續音時相位恆定（rate ≈ 0）但 confidence 恆高，盤面
    /// 以 120fps 全量重繪同一圖案（~500 次三角函數/幀白耗）。
    /// 改以 rate 為唯一判準（不論 confidence）：|rate| ≤ 0.02
    /// 時外推相位在 0.5 s 鉗制內位移 ≤ 0.01 rad，視覺靜止，
    /// 停繪無差異。
    private var isSettled: Bool {
        !micActive || abs(rate) <= 0.02
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: isSettled)) { context in
            Canvas { ctx, size in
                var ctx = ctx
                let displayPhase = advance(to: context.date)
                draw(in: &ctx, size: size, phase: displayPhase * Self.rotationSign)
            }
        }
        .aspectRatio(320.0 / 190.0, contentMode: .fit)
    }

    // MARK: - 顯示側相位積分（返修批 22）

    /// 每一顯示幀推進顯示相位，回傳本幀應繪相位（追蹤器相
    /// 位空間，未乘 rotationSign）。
    /// - 錨點外推目標 target 與舊法同式（elapsed 鉗 0.5 s），
    ///   僅作回收基準，不再直接作圖。
    /// - displayRate 以 τ=50 ms 一階趨近 `rate`：斜率連續，
    ///   穩態 displayRate ≡ rate（映射不變）。
    /// - 位置以 displayRate 連續積分，再以 τ=90 ms 比例回收
    ///   與 target 的最短弧殘差：錨點階梯攤平，長期位置鎖
    ///   定量測相位。同 date 重複繪製 dt=0，推進量為 0（冪等）。
    /// - 首幀或 dt > 0.25 s（TimelineView 暫停／背景回歸後
    ///   首幀）：直接重同步至 target——圖案其間凍結，跳變
    ///   不可見，與舊法 elapsed 鉗制的凍結行為一致。
    private func advance(to date: Date) -> Double {
        let elapsed = min(0.5, max(0, date.timeIntervalSince(anchorDate)))
        let target = phase + rate * elapsed
        guard let last = driver.lastDate, let current = driver.displayPhase else {
            driver.displayPhase = Self.wrapPhase(target)
            driver.displayRate = rate
            driver.lastDate = date
            return driver.displayPhase!
        }
        let dt = date.timeIntervalSince(last)
        driver.lastDate = date
        if dt > 0.25 {
            driver.displayPhase = Self.wrapPhase(target)
            driver.displayRate = rate
            return driver.displayPhase!
        }
        let step = max(0, dt)
        let rateBlend = 1 - exp(-step / 0.050)
        driver.displayRate += (rate - driver.displayRate) * rateBlend
        var next = current + driver.displayRate * step
        let residual = Self.wrapPi(target - next)
        next += residual * (1 - exp(-step / 0.090))
        driver.displayPhase = Self.wrapPhase(next)
        return driver.displayPhase!
    }

    /// 弧度歸一至 (−π, π]（與 StrobePhaseTracker.wrapPi 同式）。
    private static func wrapPi(_ x: Double) -> Double {
        var r = x.truncatingRemainder(dividingBy: 2 * Double.pi)
        if r > Double.pi { r -= 2 * Double.pi }
        if r < -Double.pi { r += 2 * Double.pi }
        return r
    }

    /// 弧度歸一至 [0, 2π)（與 StrobePhaseTracker.snapshot 同式）。
    private static func wrapPhase(_ x: Double) -> Double {
        var r = x.truncatingRemainder(dividingBy: 2 * Double.pi)
        if r < 0 { r += 2 * Double.pi }
        return r
    }

    // MARK: - 繪製

    private func draw(in ctx: inout GraphicsContext, size: CGSize, phase: Double) {
        let s = min(size.width / 320, size.height / 190)
        let ox = (size.width - 320 * s) / 2
        let oy = (size.height - 190 * s) / 2
        var ctx = ctx
        ctx.translateBy(x: ox, y: oy)
        ctx.scaleBy(x: s, y: s)

        let dim = micActive ? 1.0 : 0.7
        let bandOpacity = dim * (0.10 + 0.06 * confidence)
        let litOpacity = dim * (0.30 + 0.70 * confidence)
        let litColor = inTune ? theme.ok : theme.accent

        // 亮段旋轉矩陣（三環共用，繞盤心旋轉 phase）。
        let rotation = CGAffineTransform(translationX: -Self.cx, y: -Self.cy)
            .concatenating(CGAffineTransform(rotationAngle: CGFloat(phase)))
            .concatenating(CGAffineTransform(translationX: Self.cx, y: Self.cy))

        for index in Self.rings.indices {
            // 底帶（整環，muted 低透明）——未亮段的盤面質地
            // （預建 bandPaths）。
            ctx.fill(Self.bandPaths[index],
                     with: .color(theme.textMuted.opacity(bandOpacity)),
                     style: FillStyle(eoFill: true))

            // 亮段（偶數段，隨相位旋轉；預建 litPaths 套
            // 旋轉矩陣，見型別級預建註解）。
            ctx.fill(
                Self.litPaths[index].applying(rotation),
                with: .color(litColor.opacity(litOpacity)))
        }

        // 頂部冠標（靜止參照，形制同 GaugeView 0 位冠標，
        // 預建 crownPath；仍繪於亮段之後，遮蓋關係不變）。
        ctx.fill(Self.crownPath, with: .color(theme.ok))

        // 中心轂（同 GaugeView 轂色邏輯，預建 hubPath）。
        ctx.fill(
            Self.hubPath,
            with: .color(inTune ? theme.ok : theme.needle))
    }

    /// 一環的全部亮段（偶數索引段）合成單一路徑：每段以 ≤3°
    /// 步進取樣外弧→內弧折線（與 GaugeView arcPath 同法，
    /// 避免 addArc 方向語義歧義）。
    private static func litSectorsPath(
        center: CGPoint,
        ring: (radius: Double, thickness: Double, segments: Int),
        phase: Double
    ) -> Path {
        var path = Path()
        let step = 2 * Double.pi / Double(ring.segments)
        let rOut = ring.radius + ring.thickness / 2
        let rIn = ring.radius - ring.thickness / 2
        for i in stride(from: 0, to: ring.segments, by: 2) {
            let a0 = phase + Double(i) * step
            let a1 = a0 + step * duty
            let samples = max(2, Int(ceil((a1 - a0) / (Double.pi / 60))))
            for j in 0...samples {
                let a = a0 + (a1 - a0) * Double(j) / Double(samples)
                let p = CGPoint(
                    x: center.x + rOut * cos(a), y: center.y + rOut * sin(a))
                if j == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            for j in stride(from: samples, through: 0, by: -1) {
                let a = a0 + (a1 - a0) * Double(j) / Double(samples)
                path.addLine(to: CGPoint(
                    x: center.x + rIn * cos(a), y: center.y + rIn * sin(a)))
            }
            path.closeSubpath()
        }
        return path
    }
}
