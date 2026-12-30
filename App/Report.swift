import SwiftUI
import Charts
import MotionCore

/// One report per session (PDF) and the raw metrics (CSV).
@MainActor
enum ReportExporter {

    static func pdf(for session: SessionRecord) -> URL? {
        let view = SessionReportView(session: session)
            .frame(width: 595)
            .background(Color.white)
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(width: 595, height: nil)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("MotionLab-\(fileStamp(session.date)).pdf")
        var ok = false
        renderer.render { size, draw in
            var box = CGRect(x: 0, y: 0, width: size.width, height: size.height)
            guard let pdf = CGContext(url as CFURL, mediaBox: &box, nil) else { return }
            pdf.beginPDFPage(nil)
            draw(pdf)
            pdf.endPDFPage()
            pdf.closePDF()
            ok = true
        }
        return ok ? url : nil
    }

    static func csv(for session: SessionRecord) -> URL? {
        var lines = ["golpe;tipo;pico_punho_m_s;tempo_aceleracao_ms;cotovelo_contato_graus;contato_a_frente_cm;altura_contato_cm;terminacao_cm;rotacao_ombros_graus;rotacao_quadril_graus;separacao_graus;flexao_joelho_graus;quadril_ms;ombro_ms;cotovelo_ms;punho_ms;cadeia_em_ordem"]
        func f(_ v: Double, _ digits: Int = 2) -> String {
            v.isFinite ? String(format: "%.\(digits)f", v).replacingOccurrences(of: ".", with: ",") : ""
        }
        for swing in session.sortedSwings {
            guard let m = swing.metrics else { continue }
            lines.append([
                "\(swing.index)", swing.strokeType.label,
                f(m.peakWristSpeed), f(m.accelerationTime * 1000, 0), f(m.elbowAngleAtContact, 0),
                f(m.contactInFront * 100, 0), f(m.contactHeight * 100, 0), f(m.finishHeight * 100, 0),
                f(m.shoulderRotationRange, 0), f(m.hipRotationRange, 0), f(m.separationAngle, 0), f(m.kneeFlexion, 0),
                f(m.chain.hip, 0), f(m.chain.shoulder, 0), f(m.chain.elbow, 0), f(m.chain.wrist, 0),
                "\(m.chain.orderedPairs)/3",
            ].joined(separator: ";"))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("MotionLab-\(fileStamp(session.date)).csv")
        do {
            try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    private static func fileStamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd-HHmm"
        return f.string(from: date)
    }
}

struct SessionReportView: View {
    let session: SessionRecord

    var body: some View {
        let swings = session.sortedSwings
        let metrics = swings.compactMap { $0.metrics }
        let summary = SessionSummary(metrics: metrics)
        let allTips = metrics.flatMap { TennisCoach.tips(for: $0, stroke: session.strokeType) }.filter { $0.severity > 0 }
        let tipCounts = Dictionary(grouping: allTips, by: { $0.title }).map { ($0.key, $0.value.count) }.sorted { $0.1 > $1.1 }

        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Relatório de treino").font(.largeTitle.bold())
                Text("\(session.displayTitle) · \(session.date.formatted(date: .long, time: .shortened))")
                    .foregroundStyle(.secondary)
                Text("\(swings.count) golpes · \(session.fps.display(0, "fps")) · braço \(session.side.label.lowercased())")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                GridRow {
                    stat("Velocidade média do punho", summary.peakSpeed.mean.display(1, "m/s"))
                    stat("Consistência", summary.consistency.display(0, "%"))
                }
                GridRow {
                    stat("Contato à frente", (summary.contactInFront.mean * 100).display(0, "cm"))
                    stat("Cadeia cinética em ordem", summary.chainScore.display(0, "%"))
                }
                GridRow {
                    stat("Cotovelo no contato", summary.elbowAngle.mean.display(0, "°"))
                    stat("Flexão do joelho", summary.kneeFlexion.mean.display(0, "°"))
                }
            }

            if !metrics.isEmpty {
                Chart(SeriesPoint.make(swings.map { Double($0.index) }, swings.map { $0.metrics?.peakWristSpeed ?? .nan })) { p in
                    BarMark(x: .value("Golpe", "\(Int(p.t))"), y: .value("m/s", p.v))
                        .foregroundStyle(Color.orange)
                }
                .chartYAxisLabel("Pico do punho (m/s)")
                .frame(height: 160)
            }

            if !tipCounts.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Pontos a trabalhar").font(.headline)
                    ForEach(0..<tipCounts.count, id: \.self) { i in
                        Text("• \(tipCounts[i].0) (em \(tipCounts[i].1) de \(metrics.count) golpes)")
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Golpe a golpe").font(.headline)
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                    GridRow {
                        Text("#"); Text("Tipo"); Text("Punho"); Text("Cotovelo"); Text("Contato"); Text("Joelho"); Text("Cadeia")
                    }
                    .font(.caption.bold())
                    ForEach(swings) { swing in
                        if let m = swing.metrics {
                            GridRow {
                                Text("\(swing.index)")
                                Text(swing.strokeType.label)
                                Text(m.peakWristSpeed.display(1, "m/s"))
                                Text(m.elbowAngleAtContact.display(0, "°"))
                                Text((m.contactInFront * 100).display(0, "cm"))
                                Text(m.kneeFlexion.display(0, "°"))
                                Text("\(m.chain.orderedPairs)/3")
                            }
                            .font(.caption)
                        }
                    }
                }
            }

            if !session.notes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Anotações").font(.headline)
                    Text(session.notes)
                }
            }

            Text("Gerado pelo MotionLab. Medidas em 2D a partir de um vídeo filmado de lado; a velocidade é a do punho, não a da raquete.")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(32)
        .foregroundStyle(.black)
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.bold())
        }
    }
}
