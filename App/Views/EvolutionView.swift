import SwiftUI
import SwiftData
import Charts
import MotionCore

struct EvolutionView: View {
    @Query(sort: \SessionRecord.date) private var allSessions: [SessionRecord]
    @State private var stroke: StrokeType = .forehand
    @State private var metric: EvolutionMetric = .speed

    enum EvolutionMetric: String, CaseIterable, Identifiable {
        case speed, consistency, contact, chain, knee, rotation
        var id: String { rawValue }

        var label: String {
            switch self {
            case .speed: return "Velocidade do punho (m/s)"
            case .consistency: return "Consistência (%)"
            case .contact: return "Contato à frente (cm)"
            case .chain: return "Cadeia cinética (%)"
            case .knee: return "Flexão do joelho (°)"
            case .rotation: return "Rotação dos ombros (°)"
            }
        }

        func value(_ s: SessionSummary) -> Double {
            switch self {
            case .speed: return s.peakSpeed.mean
            case .consistency: return s.consistency
            case .contact: return s.contactInFront.mean * 100
            case .chain: return s.chainScore
            case .knee: return s.kneeFlexion.mean
            case .rotation: return s.shoulderRotation.mean
            }
        }
    }

    struct Point: Identifiable {
        let id: UUID
        let date: Date
        let value: Double
        let swings: Int
    }

    var body: some View {
        let points = makePoints()
        NavigationStack {
            List {
                Section {
                    Picker("Golpe", selection: $stroke) {
                        ForEach(StrokeType.allCases.filter { $0 != .mixed }, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Picker("Métrica", selection: $metric) {
                        ForEach(EvolutionMetric.allCases) { Text($0.label).tag($0) }
                    }
                }

                Section(metric.label) {
                    if points.count < 2 {
                        Text("Faça pelo menos duas sessões deste golpe para ver a evolução.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    if !points.isEmpty {
                        Chart(points) { p in
                            LineMark(x: .value("Data", p.date), y: .value("Valor", p.value))
                            PointMark(x: .value("Data", p.date), y: .value("Valor", p.value))
                        }
                        .frame(height: 220)
                    }
                }

                if !points.isEmpty {
                    Section("Sessões") {
                        ForEach(points.reversed()) { p in
                            HStack {
                                Text(p.date.formatted(date: .abbreviated, time: .shortened))
                                Spacer()
                                Text(p.value.display(1)).monospacedDigit()
                                Text("(\(p.swings) golpes)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Evolução")
        }
    }

    private func makePoints() -> [Point] {
        var out: [Point] = []
        for session in allSessions where !session.isReference {
            let metrics = session.swings.filter { $0.strokeType == stroke }.compactMap { $0.metrics }
            guard !metrics.isEmpty else { continue }
            let value = metric.value(SessionSummary(metrics: metrics))
            guard value.isFinite else { continue }
            out.append(Point(id: session.id, date: session.date, value: value, swings: metrics.count))
        }
        return out
    }
}
