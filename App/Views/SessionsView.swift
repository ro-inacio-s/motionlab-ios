import SwiftUI
import SwiftData
import Charts
import MotionCore

struct SessionsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \SessionRecord.date, order: .reverse) private var sessions: [SessionRecord]

    var body: some View {
        NavigationStack {
            List {
                if sessions.isEmpty {
                    ContentUnavailableView(
                        "Nenhuma sessão ainda",
                        systemImage: "figure.tennis",
                        description: Text("Grave ou importe um vídeo na aba Nova.")
                    )
                }
                ForEach(sessions) { session in
                    NavigationLink(value: session) {
                        SessionRow(session: session)
                    }
                }
                .onDelete { offsets in
                    for i in offsets { SessionBuilder.delete(sessions[i], context: context) }
                }
            }
            .navigationTitle("Sessões")
            .navigationDestination(for: SessionRecord.self) { session in
                SessionDetailView(session: session)
            }
        }
    }
}

struct SessionRow: View {
    let session: SessionRecord

    var body: some View {
        let metrics = session.swings.compactMap { $0.metrics }
        let summary = SessionSummary(metrics: metrics)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(session.displayTitle).font(.headline)
                if session.isReference {
                    Image(systemName: "star.fill").foregroundStyle(.yellow).font(.caption)
                }
            }
            HStack(spacing: 12) {
                Label("\(session.swings.count) golpes", systemImage: "figure.tennis")
                if summary.peakSpeed.count > 0 {
                    Label(summary.peakSpeed.mean.display(1, "m/s"), systemImage: "speedometer")
                }
                if summary.consistency.isFinite {
                    Label(summary.consistency.display(0, "%"), systemImage: "scope")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

struct SessionDetailView: View {
    @Bindable var session: SessionRecord
    @Environment(\.modelContext) private var context
    @State private var share: ShareItem?
    @State private var message: String?

    var body: some View {
        let swings = session.sortedSwings
        let metrics = swings.compactMap { $0.metrics }
        let summary = SessionSummary(metrics: metrics)

        List {
            Section {
                LabeledContent("Data", value: session.date.formatted(date: .long, time: .shortened))
                LabeledContent("Golpe", value: session.strokeType.label)
                LabeledContent("Quadros analisados", value: session.fps.display(0, "fps"))
                LabeledContent("Braço que bate", value: session.side.label)
                if !session.scaleFromBody {
                    Label("Não deu para medir o corpo inteiro: as velocidades em m/s são aproximadas.", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if session.fps > 0 && session.fps < 100 {
                    Label("Vídeo com poucos quadros por segundo. Grave a 240 fps para medir golpes rápidos.", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            if !metrics.isEmpty {
                Section("Resumo da sessão") {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        MetricTile(title: "Velocidade média", value: summary.peakSpeed.mean.display(1, "m/s"),
                                   detail: "± " + summary.peakSpeed.sd.display(1), systemImage: "speedometer")
                        MetricTile(title: "Consistência", value: summary.consistency.display(0, "%"),
                                   detail: "Repetição dos golpes", systemImage: "scope")
                        MetricTile(title: "Contato à frente", value: (summary.contactInFront.mean * 100).display(0, "cm"),
                                   detail: "± " + (summary.contactInFront.sd * 100).display(0, "cm"), systemImage: "arrow.right.to.line")
                        MetricTile(title: "Cadeia cinética", value: summary.chainScore.display(0, "%"),
                                   detail: "Golpes em ordem", systemImage: "link")
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))

                    Chart(SeriesPoint.make(swings.map { Double($0.index) }, swings.map { $0.metrics?.peakWristSpeed ?? .nan })) { point in
                        BarMark(x: .value("Golpe", "\(Int(point.t))"), y: .value("m/s", point.v))
                    }
                    .chartYAxisLabel("Pico do punho (m/s)")
                    .frame(height: 160)
                }
            }

            Section("Golpes (\(swings.count))") {
                if swings.isEmpty {
                    Text("Nenhum golpe detectado. Confira se o corpo inteiro aparece no vídeo e se ele está em câmera lenta.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                ForEach(swings) { swing in
                    NavigationLink {
                        SwingDetailView(swing: swing)
                    } label: {
                        SwingRow(swing: swing)
                    }
                }
            }

            Section("Anotações") {
                TextField("Como foi o treino?", text: $session.notes, axis: .vertical)
            }
        }
        .navigationTitle(session.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu {
                Button {
                    message = SessionBuilder.reanalyze(session, context: context)
                        ? "Sessão reanalisada com os ajustes atuais."
                        : "Não encontrei os dados brutos desta sessão."
                } label: {
                    Label("Reanalisar com os ajustes atuais", systemImage: "arrow.clockwise")
                }
                Button {
                    if let url = ReportExporter.pdf(for: session) { share = ShareItem(url: url) }
                } label: {
                    Label("Exportar relatório (PDF)", systemImage: "doc.richtext")
                }
                Button {
                    if let url = ReportExporter.csv(for: session) { share = ShareItem(url: url) }
                } label: {
                    Label("Exportar dados (CSV)", systemImage: "tablecells")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
        .sheet(item: $share) { item in
            ShareSheet(items: [item.url])
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }
}

struct SwingRow: View {
    let swing: SwingRecord

    var body: some View {
        let m = swing.metrics
        HStack {
            Text("\(swing.index)")
                .font(.headline.monospacedDigit())
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(swing.strokeType.label).font(.subheadline.weight(.semibold))
                if let m {
                    Text("\(m.peakWristSpeed.display(1, "m/s")) · cotovelo \(m.elbowAngleAtContact.display(0, "°")) · contato \((m.contactInFront * 100).display(0, "cm"))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
