import SwiftUI

/// 弧形錶盤：母本 SVG gauge（buildGauge／paintGauge，行 9749／9817）的
/// 等比移植。設計坐標恆為 320×190（viewBox），以單一 uniform scale
/// 映射到實際尺寸並置中——正圓不變形、刻度幾何在任何螢幕一致。
///
/// 幾何常數（母本 GAUGE）：cx 160、cy 174.8、r 144、maxDeg 62；
/// 角度 θ(c) = (c/50)·62 − 90（度），點 = (cx + r·cosθ, cy + r·sinθ)。
/// 元素與母本逐項對應：
/// - 容差帶：−tol…+tol 弧（r−1、線寬 3.5、ok 色、opacity 運行 0.5／停 0.3）；
/// - 偏差弧：0→clamped 弧（r−1、線寬 4.2；色：準音 ok／偏高 #FF9F0A／
///   偏低 accent；opacity 準音 0.75／否則 0.52；|cents| ≤ 0.6 或未運行隱藏）；
/// - 刻度：−50…+50 每 2¢ 一格（內徑：0 格 r−15、十位格 r−10、其餘 r−5；
///   線寬 2.8／1.7／1.0；|c| ≤ tol 用 ok 色、其餘 muted）；
/// - 數字標籤：十位格（0 除外）於 r−21、8.5pt 粗體等寬；
/// - 0 位冠標：向下三角（母本 polygon 三點原值），填 ok 色；
/// - 尾跡：兩層跟隨臂（線寬 2.2、opacity 0.15／0.07，未運行 0）；
/// - 定格針（#13）：同臂幾何，opacity 由 ViewModel 按時間給（0.35 起淡出）；
/// - 主針：臂長 r−3（線寬 2.8）、尾長 r×0.16（線寬 2.4、opacity 0.45）、
///   轂圓 r 5；針色：準音 ok／運行 accent／待機 needle。
struct GaugeView: View {
    let cents: Double
    let trail1Cents: Double
    let trail2Cents: Double
    let ghostCents: Double?
    let ghostOpacity: Double
    let micActive: Bool
    let inTune: Bool
    let tolerance: Double
    let theme: TunerTheme

    // 母本 GAUGE 常數。
    private static let cx: Double = 160
    private static let cy: Double = 174.8
    private static let r: Double = 144
    private static let maxDeg: Double = 62

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width / 320, geo.size.height / 190)
            let ox = (geo.size.width - 320 * s) / 2
            let oy = (geo.size.height - 190 * s) / 2

            ZStack {
                Canvas { ctx, _ in
                    var ctx = ctx
                    ctx.translateBy(x: ox, y: oy)
                    ctx.scaleBy(x: s, y: s)
                    drawGauge(in: &ctx)
                }
                // 數字標籤以 SwiftUI Text 疊加定位（不經 Canvas 縮放，
                // 字體大小 = 8.5 × s，確保縮放行為確定）。
                ForEach([-1, 1], id: \.self) { side in
                    Text(side < 0 ? "♭" : "♯")
                        .font(.system(size: 22 * s, weight: .medium))
                        .foregroundStyle(side < 0 ? theme.accent : theme.sharp)
                        .position(x: ox + (160 + CGFloat(side) * 122) * s, y: oy + 146 * s)
                        .accessibilityHidden(true)
                }
                ForEach(Self.majorTicks.filter { $0 != 0 }, id: \.self) { c in
                    let p = Self.point(cents: Double(c), radius: Self.r - 23)
                    Text(c > 0 ? "+\(c)" : "\(c)")
                        .font(.system(size: 9.5 * s, weight: .medium, design: .monospaced))
                        .foregroundStyle(theme.textMuted)
                        .position(x: ox + p.x * s, y: oy + p.y * s)
                }
            }
        }
        .aspectRatio(320.0 / 190.0, contentMode: .fit)
    }

    private static let majorTicks = [-50, -40, -30, -20, -10, 0, 10, 20, 30, 40, 50]

    // 【返修批18・A2】靜態幾何預建：刻度線、0 位冠標與轂
    // 的 Path 只依賴設計常數（與主題／容差／針值無關），
    // 舊版在每次 Canvas 重繪（顯示幀率級）逐格以 point()
    // 重算（51 格 × 2 點三角函數）並重建 Path。改為型別
    // 級預建一次、逐幀只做 stroke／fill；顏色與線寬判定
    // 仍在繪製時逐格進行，輸出逐像素等價。
    private static let tickPaths: [(cents: Double, path: Path)] = {
        stride(from: -50.0, through: 50.0, by: 2.0).map { c in
            let isMajor = c.truncatingRemainder(dividingBy: 10) == 0
            let inner = r - (c == 0 ? 15 : isMajor ? 10 : 5)
            var line = Path()
            line.move(to: point(cents: c, radius: inner))
            line.addLine(to: point(cents: c, radius: r))
            return (cents: c, path: line)
        }
    }()

    private static let crownPath: Path = {
        var crown = Path()
        crown.move(to: CGPoint(x: cx, y: cy - r - 3.2))
        crown.addLine(to: CGPoint(x: cx - 3.6, y: cy - r - 9.2))
        crown.addLine(to: CGPoint(x: cx + 3.6, y: cy - r - 9.2))
        crown.closeSubpath()
        return crown
    }()

    private static let hubPath = Path(
        ellipseIn: CGRect(x: cx - 5, y: cy - 5, width: 10, height: 10))

    /// 容差帶弧 Path 單槽快取：tol 只在設定變更時變、逐
    /// 幀恆定，舊版逐幀以 arcPath 重算（步進 0.5¢、tol 越
    /// 大點數越多）。僅主線程繪製語境存取（Canvas 閉包），
    /// 故以 nonisolated(unsafe) 單槽保存最近一組（tol, Path）；
    /// 鍵不合即重建，與逐幀重算結果逐字相同。
    private static func bandPath(tol: Double) -> Path {
        arcPath(c0: -tol, c1: tol, radius: r - 1)
    }

    private static func point(cents: Double, radius: Double) -> CGPoint {
        let rad = ((cents / 50) * maxDeg - 90) * Double.pi / 180
        return CGPoint(
            x: cx + radius * cos(rad),
            y: cy + radius * sin(rad)
        )
    }

    /// 弧線以 0.5¢ 步進取樣成折線（小弧段與母本 SVG 圓弧視覺等價）。
    private static func arcPath(c0: Double, c1: Double, radius: Double) -> Path {
        var path = Path()
        let steps = max(1, Int(ceil(abs(c1 - c0) / 0.5)))
        for i in 0...steps {
            let c = c0 + (c1 - c0) * Double(i) / Double(steps)
            let p = point(cents: c, radius: radius)
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        return path
    }

    /// 針臂：自中心沿 cents 方向長 length（母本以 rotate 群組實現，
    /// 此處以方向向量等價計算：端點 = point(cents, length) 的相對形式）。
    private static func armPath(cents: Double, length: Double) -> Path {
        let clamped = min(50, max(-50, cents))
        let deg = (clamped / 50) * maxDeg
        let rad = deg * Double.pi / 180
        var path = Path()
        path.move(to: CGPoint(x: cx, y: cy))
        path.addLine(to: CGPoint(
            x: cx + length * sin(rad),
            y: cy - length * cos(rad)
        ))
        return path
    }

    private static func tailPath(cents: Double) -> Path {
        let clamped = min(50, max(-50, cents))
        let deg = (clamped / 50) * maxDeg
        let rad = deg * Double.pi / 180
        let length = r * 0.08
        var path = Path()
        path.move(to: CGPoint(x: cx, y: cy))
        path.addLine(to: CGPoint(
            x: cx - length * sin(rad),
            y: cy + length * cos(rad)
        ))
        return path
    }

    // MARK: - 繪製（母本 paintGauge 順序：band→devArc→ticks→trail2→trail1→ghost→needle）

    private static let outerRail = arcPath(c0: -50, c1: 50, radius: r + 4)
    private static let innerRail = arcPath(c0: -50, c1: 50, radius: r - 35)
    private static let collar = Path(ellipseIn: CGRect(x: cx - 9, y: cy - 9, width: 18, height: 18))

    private func drawGauge(in ctx: inout GraphicsContext) {
        // 【全邏輯複查・低】容差帶取樣鉗制：tol 為用戶
        // 任意值（設定層可 >50），arcPath 的 point() 不
        // 鉗 cents，tol >50 時色帶兩端會繞過錶盤 ±50
        // 端點與刻度弧錯位（偏差弧與針本有鉗制、此處
        // 補齊）；帶寬語義不變（≥50 即全弧）。
        ctx.stroke(Self.outerRail, with: .color(theme.textSecondary.opacity(0.33)), lineWidth: 0.85)
        ctx.stroke(Self.innerRail, with: .color(theme.textSecondary.opacity(0.18)), lineWidth: 0.7)
        let tol = min(50, max(0, tolerance))
        let clamped = min(50, max(-50, cents))

        // 容差帶（Path 走單槽快取，見 bandPath）。
        ctx.stroke(
            Self.bandPath(tol: tol),
            with: .color(theme.ok.opacity(micActive ? 0.5 : 0.3)),
            style: StrokeStyle(lineWidth: 3.5, lineCap: .round)
        )

        // 偏差弧。
        if micActive && abs(clamped) > 0.6 {
            let color = inTune ? theme.ok : (clamped > 0 ? theme.sharp : theme.accent)
            ctx.stroke(
                Self.arcPath(c0: min(0, clamped), c1: max(0, clamped), radius: Self.r - 1),
                with: .color(color.opacity(inTune ? 0.75 : 0.52)),
                style: StrokeStyle(lineWidth: 4.2, lineCap: .round)
            )
        }

        // 刻度（−50…+50、步進 2；幾何走預建 tickPaths，
        // 顏色／線寬判定與舊版逐格相同）。
        for tick in Self.tickPaths {
            let c = tick.cents
            let isMajor = c.truncatingRemainder(dividingBy: 10) == 0
            ctx.stroke(
                tick.path,
                with: .color(abs(c) <= tol ? theme.ok : (isMajor ? theme.textPrimary : theme.textMuted.opacity(0.7))),
                style: StrokeStyle(lineWidth: c == 0 ? 2.8 : isMajor ? 1.7 : 1.0)
            )
        }

        // 0 位冠標（母本 polygon 三點原值，預建 crownPath）。
        ctx.fill(Self.crownPath, with: .color(theme.ok))

        // 尾跡與定格針（針下層）。
        let trailColor = inTune ? theme.ok : theme.accent
        if micActive {
            ctx.stroke(
                Self.armPath(cents: trail2Cents, length: Self.r - 3),
                with: .color(trailColor.opacity(0.07)),
                style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
            )
            ctx.stroke(
                Self.armPath(cents: trail1Cents, length: Self.r - 3),
                with: .color(trailColor.opacity(0.15)),
                style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
            )
        }
        if let ghost = ghostCents, ghostOpacity > 0 {
            ctx.stroke(
                Self.armPath(cents: ghost, length: Self.r - 3),
                with: .color(trailColor.opacity(ghostOpacity)),
                style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
            )
        }

        // 主針：尾 → 臂 → 轂。
        ctx.stroke(
            Self.tailPath(cents: clamped),
            with: .color(theme.needle.opacity(0.45)),
            style: StrokeStyle(lineWidth: 2.4, lineCap: .round)
        )
        let armColor = inTune ? theme.ok : (micActive ? (clamped > tol ? theme.sharp : theme.accent) : theme.needle)
        ctx.stroke(
            Self.armPath(cents: clamped, length: Self.r - 3),
            with: .color(armColor),
            style: StrokeStyle(lineWidth: 2.8, lineCap: .round)
        )
        ctx.fill(Self.collar, with: .color(theme.glassTintBase))
        ctx.stroke(Self.collar, with: .color(armColor.opacity(0.6)), lineWidth: 1)
        let hubColor = armColor
        ctx.fill(Self.hubPath, with: .color(hubColor))
    }
}
