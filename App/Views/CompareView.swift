import SwiftUI
import Charts
import MotionCore

struct CompareView: View {
    let swing: SwingRecord
    let reference: ReferenceRecord

    @State private var result: ComparisonResult?
    @State private var playing = true
    @State private var startDate = Date()
    @State private var manualStep: Double = 0

    var body: some View {
        ScrollView {
            if let result, let user = swing.motion, let ref = reference.motion, !result.path.isEmpty {
                VStack(alignment: .leading, spacing: 16) {
                    scoreCard(result)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Movimento sincronizado").font(.headline)
                        Text("Laranja: você · Cinza: \(reference.name). As fases estão alinhadas (DTW), então os dois chegam juntos ao contato.")
                            .font(.caption).foregroundStyle(.secondary)
                        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !playing)) { timeline in
                            let step = currentStep(at: timeline.date, count: result.path.count)
                            let pair = result.path[step]
                            PoseCanvas(user: user.poses[pair.a], reference: ref.poses[pair.b])
                                .frame(height: 320)
                                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                                .overlay(alignment: .topLeading) {
                                    Text(phaseLabel(user.times[pair.a]))
                                        .font(.caption.weight(.semibold))
                                        .padding(6)
                                        .background(.ultraThinMaterial, in: Capsule())
                                        .padding(8)
                                }
                        }
                        HStack {
                            Button {
                                if playing { manualStep = Double(currentStep(at: Date(), count: result.path.count)) }
                                else { startDate = Date().addingTimeInterval(-manualStep / 30) }
                                playing.toggle()
                            } label: {
                                Image(systemName: playing ? "pause.fill" : "play.fill")
                            }
                            .buttonStyle(.bordered)
                            Slider(value: $manualStep, in: 0...Double(max(result.path.count - 1, 1)), step: 1)
                                .disabled(playing)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Velocidade do punho (m/s)").font(.headline)
                        Chart {
                            ForEach(SeriesPoint.make(user.times, user.wristSpeed)) { p in
                                LineMark(x: .value("Tempo", p.t), y: .value("m/s", p.v), series: .value("Quem", "Você"))
                                    .foregroundStyle(.orange)
                            }
                            ForEach(SeriesPoint.make(ref.times, ref.wristSpeed)) { p in
                                LineMark(x: .value("Tempo", p.t), y: .value("m/s", p.v), series: .value("Quem", "Referência"))
                                    .foregroundStyle(.gray)
                            }
                            RuleMark(x: .value("Contato", 0.0))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        }
                        .chartXAxisLabel("Segundos em relação ao contato")
                        .frame(height: 180)
                    }

                    metricsComparison(user: swing.metrics, ref: reference.metrics)
                }
                .padding()
            } else {
                ProgressView("Comparando…").padding(.top, 80)
            }
        }
        .navigationTitle("Comparação")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard result == nil, let a = swing.motion, let b = reference.motion else { return }
            result = await Task.detached { SwingComparator.compare(a, to: b) }.value
            startDate = Date()
        }
    }

    private func currentStep(at date: Date, count: Int) -> Int {
        guard count > 0 else { return 0 }
        if !playing { return min(count - 1, max(0, Int(manualStep))) }
        let elapsed = date.timeIntervalSince(startDate)
        // 30 steps per second, with a short pause at the end of each loop.
        let total = count + 20
        let step = Int(elapsed * 30) % total
        return min(step, count - 1)
    }

    private func phaseLabel(_ t: Double) -> String {
        if t < -0.05 { return "Preparação" }
        if t <= 0.05 { return "Contato" }
        return "Terminação"
    }

    private func scoreCard(_ r: ComparisonResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(Int(r.score.rounded()))")
                    .font(.system(size: 56, weight: .bold, design: .rounded))
                Text("/ 100 de semelhança").foregroundStyle(.secondary)
            }
            HStack {
                MetricTile(title: "Preparação", value: "\(Int(r.prepScore.rounded()))", systemImage: "arrow.uturn.backward")
                MetricTile(title: "Terminação", value: "\(Int(r.followScore.rounded()))", systemImage: "arrow.forward")
            }
            if let worst = r.worstJoint {
                Label("A maior diferença está no \(worst.canonicalLabel), principalmente na \(r.worstPhaseIsPrep ? "preparação" : "terminação").",
                      systemImage: "scope")
                    .font(.callout)
            }
            Text("A nota compara a forma do movimento (posições do corpo), não a velocidade. Funciona melhor quando os dois vídeos foram filmados do mesmo ângulo.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func metricsComparison(user: SwingMetrics?, ref: SwingMetrics?) -> some View {
        if let user, let ref {
            VStack(alignment: .leading, spacing: 8) {
                Text("Métricas lado a lado").font(.headline)
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                    GridRow {
                        Text("").gridColumnAlignment(.leading)
                        Text("Você").font(.caption.weight(.semibold))
                        Text("Referência").font(.caption.weight(.semibold))
                    }
                    row("Pico do punho", user.peakWristSpeed.display(1, "m/s"), ref.peakWristSpeed.display(1, "m/s"))
                    row("Contato à frente", (user.contactInFront * 100).display(0, "cm"), (ref.contactInFront * 100).display(0, "cm"))
                    row("Cotovelo no contato", user.elbowAngleAtContact.display(0, "°"), ref.elbowAngleAtContact.display(0, "°"))
                    row("Flexão do joelho", user.kneeFlexion.display(0, "°"), ref.kneeFlexion.display(0, "°"))
                    row("Rotação dos ombros", user.shoulderRotationRange.display(0, "°"), ref.shoulderRotationRange.display(0, "°"))
                    row("Cadeia cinética", "\(user.chain.orderedPairs)/3", "\(ref.chain.orderedPairs)/3")
                }
                .font(.subheadline)
            }
        }
    }

    private func row(_ title: String, _ a: String, _ b: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(a).monospacedDigit()
            Text(b).monospacedDigit()
        }
    }
}
