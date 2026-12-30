import SwiftUI
import UIKit
import MotionCore

struct MetricTile: View {
    let title: String
    let value: String
    var detail: String? = nil
    var systemImage: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                if let systemImage { Image(systemName: systemImage).foregroundStyle(.tint) }
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
            if let detail {
                Text(detail).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct SwingMetricsGrid: View {
    let metrics: SwingMetrics

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            MetricTile(title: "Pico do punho", value: metrics.peakWristSpeed.display(1, "m/s"),
                       detail: "A raquete chega a 2–3× isso", systemImage: "speedometer")
            MetricTile(title: "Contato à frente", value: (metrics.contactInFront * 100).display(0, "cm"),
                       detail: "Do quadril até o punho", systemImage: "arrow.right.to.line")
            MetricTile(title: "Cotovelo no contato", value: metrics.elbowAngleAtContact.display(0, "°"),
                       detail: "180° = braço esticado", systemImage: "angle")
            MetricTile(title: "Altura do contato", value: (metrics.contactHeight * 100).display(0, "cm"),
                       detail: "Acima do quadril", systemImage: "arrow.up.and.down")
            MetricTile(title: "Flexão do joelho", value: metrics.kneeFlexion.display(0, "°"),
                       detail: "Na preparação", systemImage: "figure.strengthtraining.functional")
            MetricTile(title: "Rotação dos ombros", value: metrics.shoulderRotationRange.display(0, "°"),
                       detail: "Estimativa 2D", systemImage: "arrow.triangle.2.circlepath")
            MetricTile(title: "Tempo de aceleração", value: (metrics.accelerationTime * 1000).display(0, "ms"),
                       detail: "De 20% ao pico", systemImage: "timer")
            MetricTile(title: "Cadeia cinética", value: "\(metrics.chain.orderedPairs)/3",
                       detail: "Segmentos em ordem", systemImage: "link")
        }
    }
}

/// Timeline of when each segment reached its peak speed.
struct KineticChainView: View {
    let chain: KineticChain

    var body: some View {
        let items: [(String, Double)] = [("Quadril", chain.hip), ("Ombro", chain.shoulder), ("Cotovelo", chain.elbow), ("Punho", chain.wrist)]
        VStack(alignment: .leading, spacing: 6) {
            Text("Sequência do corpo").font(.headline)
            Text("Quando cada parte atingiu a velocidade máxima, em relação ao contato. O ideal é de cima para baixo nesta lista.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(0..<items.count, id: \.self) { i in
                let item = items[i]
                HStack {
                    Text(item.0).frame(width: 80, alignment: .leading)
                    Text(item.1.isFinite ? "\(Int(item.1.rounded())) ms" : "—")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline)
            }
            Text("Ordem no seu golpe: \(chain.orderDescription)")
                .font(.caption)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct TipsView: View {
    let tips: [CoachTip]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Dicas").font(.headline)
            ForEach(tips) { tip in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: tip.severity == 0 ? "checkmark.seal.fill" : (tip.severity >= 3 ? "exclamationmark.triangle.fill" : "lightbulb.fill"))
                        .foregroundStyle(tip.severity == 0 ? .green : (tip.severity >= 3 ? .orange : .yellow))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tip.title).font(.subheadline.weight(.semibold))
                        Text(tip.detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Text("As dicas valem para vídeos filmados de lado.")
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Draws a body-normalised pose (SwingMotion frame).
struct PoseCanvas: View {
    var user: [Vec2]?
    var reference: [Vec2]?

    var body: some View {
        Canvas { context, size in
            // Canonical frame: x in [-3, 3], y in [-3.6, 2.2] trunk lengths, y up.
            let scale = min(size.width / 6, size.height / 5.8)
            let origin = CGPoint(x: size.width / 2, y: size.height * 2.2 / 5.8)
            func point(_ v: Vec2) -> CGPoint {
                CGPoint(x: origin.x + v.x * scale, y: origin.y - v.y * scale)
            }
            func draw(_ pose: [Vec2], color: Color, width: CGFloat) {
                for (a, b) in Skeleton.bones {
                    let pa = a.index < pose.count ? pose[a.index] : Vec2.nan
                    let pb = b.index < pose.count ? pose[b.index] : Vec2.nan
                    guard pa.isValid, pb.isValid else { continue }
                    var path = Path()
                    path.move(to: point(pa))
                    path.addLine(to: point(pb))
                    let hitting = Skeleton.isHittingArm(a, side: .right) && Skeleton.isHittingArm(b, side: .right)
                    context.stroke(path, with: .color(color), lineWidth: hitting ? width * 1.8 : width)
                }
                let head = Joint.nose.index < pose.count ? pose[Joint.nose.index] : Vec2.nan
                if head.isValid {
                    let p = point(head)
                    context.stroke(Path(ellipseIn: CGRect(x: p.x - 8, y: p.y - 8, width: 16, height: 16)), with: .color(color), lineWidth: width)
                }
            }
            if let reference { draw(reference, color: .gray.opacity(0.7), width: 3) }
            if let user { draw(user, color: .accentColor, width: 3) }
        }
    }
}

struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct SeriesPoint: Identifiable {
    let id: Int
    let t: Double
    let v: Double

    static func make(_ times: [Double], _ values: [Double]) -> [SeriesPoint] {
        var out: [SeriesPoint] = []
        for i in 0..<min(times.count, values.count) where times[i].isFinite && values[i].isFinite {
            out.append(SeriesPoint(id: i, t: times[i], v: values[i]))
        }
        return out
    }
}
