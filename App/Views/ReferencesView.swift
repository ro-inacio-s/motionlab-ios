import SwiftUI
import SwiftData
import MotionCore

struct ReferencesView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \ReferenceRecord.createdAt, order: .reverse) private var references: [ReferenceRecord]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Como criar uma referência").font(.headline)
                        Text("1. Na aba Nova, marque \"Vídeo de profissional\" e importe um vídeo em câmera lenta, filmado de lado como os seus.")
                        Text("2. Abra a sessão, escolha o golpe e toque em \"Salvar como referência\".")
                        Text("3. Em qualquer golpe seu, toque em \"Comparar com uma referência\".")
                    }
                    .font(.callout)
                }

                ForEach(StrokeType.allCases, id: \.self) { type in
                    let items = references.filter { $0.strokeType == type }
                    if !items.isEmpty {
                        Section(type.label) {
                            ForEach(items) { reference in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(reference.name)
                                    Text("\(reference.metrics?.peakWristSpeed.display(1, "m/s") ?? "—") · salva em \(reference.createdAt.formatted(date: .abbreviated, time: .omitted))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .onDelete { offsets in
                                for i in offsets { context.delete(items[i]) }
                                try? context.save()
                            }
                        }
                    }
                }

                if references.isEmpty {
                    ContentUnavailableView("Nenhuma referência", systemImage: "star", description: Text("Salve golpes de profissionais para comparar com os seus."))
                }
            }
            .navigationTitle("Referências")
        }
    }
}
