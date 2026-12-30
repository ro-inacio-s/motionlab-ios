import SwiftUI
import MotionCore

struct SettingsView: View {
    @AppStorage(AppSettings.heightKey) private var height: Double = 1.75
    @AppStorage(AppSettings.handKey) private var hand: String = Handedness.auto.rawValue
    @AppStorage(AppSettings.recordFPSKey) private var recordFPS: Double = 240
    @AppStorage(AppSettings.analysisFPSKey) private var analysisFPS: Double = 240
    @AppStorage(AppSettings.cutoffKey) private var cutoff: Double = 12
    @AppStorage(AppSettings.confidenceKey) private var confidence: Double = 0.3

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper(value: $height, in: 1.2...2.2, step: 0.01) {
                        LabeledContent("Altura", value: "\(Int((height * 100).rounded())) cm")
                    }
                    Picker("Mão dominante", selection: $hand) {
                        ForEach(Handedness.allCases, id: \.self) { Text($0.label).tag($0.rawValue) }
                    }
                } header: {
                    Text("Atleta")
                } footer: {
                    Text("A altura define a escala: o app converte pixels em metros a partir do tamanho do seu corpo no vídeo.")
                }

                Section("Gravação") {
                    Picker("Quadros por segundo", selection: $recordFPS) {
                        Text("240 fps").tag(240.0)
                        Text("120 fps").tag(120.0)
                        Text("60 fps").tag(60.0)
                    }
                }

                Section {
                    Picker("Analisar até", selection: $analysisFPS) {
                        Text("240 fps (mais preciso)").tag(240.0)
                        Text("120 fps (2× mais rápido)").tag(120.0)
                        Text("60 fps (4× mais rápido)").tag(60.0)
                    }
                    Stepper(value: $cutoff, in: 6...20, step: 1) {
                        LabeledContent("Suavização (corte)", value: "\(Int(cutoff)) Hz")
                    }
                    Stepper(value: $confidence, in: 0.1...0.8, step: 0.05) {
                        LabeledContent("Confiança mínima", value: confidence.display(2))
                    }
                } header: {
                    Text("Análise")
                } footer: {
                    Text("Mudou algo aqui? Abra a sessão e toque em ⋯ > Reanalisar: o app refaz as contas sem ler o vídeo de novo.")
                }

                Section {
                    NavigationLink("Como filmar") { FilmingGuideView() }
                    NavigationLink("O que o app mede (e o que não mede)") { LimitationsView() }
                }

                Section("Sobre") {
                    LabeledContent("Versão", value: Bundle.main.appVersion)
                    Text("Detecção de corpo: Apple Vision. Tratamento do sinal inspirado no Sports2D; comparação por DTW.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Ajustes")
        }
    }
}

struct FilmingGuideView: View {
    private let items: [(String, String, String)] = [
        ("camera.on.rectangle", "Tripé na altura do quadril", "A 5–8 m de distância, parado. Celular na mão treme e estraga a medida."),
        ("arrow.left.and.right", "De lado para você", "A câmera perpendicular à direção do golpe. Sempre o mesmo ângulo, para comparar sessões."),
        ("rectangle.landscape.rotate", "Celular na horizontal", "Com o corpo inteiro no quadro, da cabeça aos pés, durante todo o golpe."),
        ("speedometer", "Câmera lenta a 240 fps", "Grave pelo app. Golpes de tênis são rápidos demais para 30 fps: o borrão confunde o detector."),
        ("sun.max", "Boa luz", "Quadra iluminada e roupa que contraste com o fundo."),
        ("person", "Só você no quadro", "Se aparecer mais gente, o app segue a pessoa maior no início do vídeo."),
        ("repeat", "Uma série por sessão", "Por exemplo 10 forehands seguidos. O app separa os golpes sozinho."),
    ]

    var body: some View {
        List {
            Section {
                ForEach(0..<items.count, id: \.self) { i in
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: items[i].0)
                            .font(.title2)
                            .foregroundStyle(.tint)
                            .frame(width: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(items[i].1).font(.headline)
                            Text(items[i].2).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } footer: {
                Text("Para criar referências de profissionais, use vídeos em câmera lenta filmados do mesmo ângulo que os seus.")
            }
        }
        .navigationTitle("Como filmar")
    }
}

struct LimitationsView: View {
    var body: some View {
        List {
            Section("O que o app mede") {
                Text("Velocidade do punho, ângulo do cotovelo, ponto de contato em relação ao quadril, flexão do joelho, ordem da cadeia cinética e consistência entre os golpes.")
            }
            Section("Limites") {
                Text("Uma câmera mede em 2D: só o que acontece no plano da câmera é medido com precisão. Por isso filme sempre de lado.")
                Text("A velocidade é a do punho, não a da raquete. A cabeça da raquete costuma ser 2 a 3 vezes mais rápida.")
                Text("O contato é estimado pelo pico de velocidade do punho, não pela bola.")
                Text("A rotação do tronco é uma estimativa a partir da largura aparente dos ombros.")
                Text("A escala em metros vem da sua altura. Se as pernas saem do quadro, ela fica menos precisa.")
            }
        }
        .navigationTitle("Limitações")
    }
}
