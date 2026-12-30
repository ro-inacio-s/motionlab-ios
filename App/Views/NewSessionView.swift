import SwiftUI
import SwiftData
import PhotosUI
import UniformTypeIdentifiers
import CoreTransferable
import MotionCore

/// A video picked from Photos, copied to a temporary file.
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let destination = FileManager.default.temporaryDirectory.appendingPathComponent("pick-\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: destination)
            return PickedMovie(url: destination)
        }
    }
}

struct NewSessionView: View {
    @Environment(\.modelContext) private var context
    @StateObject private var builder = SessionBuilder()

    @State private var stroke: StrokeType = .forehand
    @State private var isReference = false
    @State private var title = ""
    @State private var timeScale: Double = 1
    @State private var pickedItem: PhotosPickerItem?
    @State private var videoURL: URL?
    @State private var info: VideoInfo?
    @State private var loadingVideo = false
    @State private var showRecorder = false
    @State private var showFileImporter = false
    @State private var createdSession: SessionRecord?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Golpe") {
                    Picker("Tipo", selection: $stroke) {
                        ForEach(StrokeType.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Toggle("Vídeo de profissional (referência)", isOn: $isReference)
                    TextField(isReference ? "Nome do jogador" : "Nome da sessão (opcional)", text: $title)
                }

                Section {
                    Button {
                        showRecorder = true
                    } label: {
                        Label("Gravar em câmera lenta", systemImage: "video.badge.plus")
                    }
                    PhotosPicker(selection: $pickedItem, matching: .videos, preferredItemEncoding: .current) {
                        Label("Escolher da galeria", systemImage: "photo.on.rectangle")
                    }
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("Escolher em Arquivos", systemImage: "folder")
                    }
                } header: {
                    Text("Vídeo")
                } footer: {
                    Text("Filme de lado, com o corpo inteiro no quadro, a 240 fps. Veja Ajustes > Como filmar.")
                }

                if loadingVideo {
                    Section { ProgressView("Abrindo o vídeo…") }
                }

                if let info {
                    Section("Vídeo selecionado") {
                        LabeledContent("Duração", value: info.duration.display(1, "s"))
                        LabeledContent("Quadros por segundo", value: info.fps.display(0, "fps"))
                        LabeledContent("Resolução", value: "\(Int(info.width))×\(Int(info.height))")
                        if info.fps < 100 {
                            Picker("É câmera lenta exportada?", selection: $timeScale) {
                                Text("Não, tempo real").tag(1.0)
                                Text("Sim, 4× mais lenta").tag(4.0)
                                Text("Sim, 8× mais lenta").tag(8.0)
                            }
                            Text("Este vídeo tem só \(Int(info.fps.rounded())) fps. Se for uma câmera lenta já exportada (tocando devagar), diga quantas vezes mais lenta para as velocidades ficarem certas. O ideal é gravar pelo app a 240 fps.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section {
                    Button {
                        Task { await analyze() }
                    } label: {
                        HStack {
                            Spacer()
                            statusLabel
                            Spacer()
                        }
                    }
                    .disabled(videoURL == nil || builder.isBusy)
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.red).font(.callout)
                    }
                }
            }
            .navigationTitle("Nova sessão")
            .onChange(of: pickedItem) { _, item in
                guard let item else { return }
                Task { await loadPicked(item) }
            }
            .fullScreenCover(isPresented: $showRecorder) {
                RecorderView { url in
                    Task { await setVideo(url) }
                }
            }
            .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.movie]) { result in
                switch result {
                case .success(let url):
                    Task { await importFile(url) }
                case .failure(let error):
                    errorMessage = error.localizedDescription
                }
            }
            .navigationDestination(item: $createdSession) { session in
                SessionDetailView(session: session)
            }
        }
    }

    @ViewBuilder
    private var statusLabel: some View {
        switch builder.phase {
        case .extracting(let progress):
            VStack {
                ProgressView(value: progress)
                Text("Detectando o corpo… \(Int(progress * 100))%").font(.caption)
            }
        case .analyzing:
            ProgressView("Calculando as métricas…")
        default:
            Label("Analisar", systemImage: "waveform.path.ecg").font(.headline)
        }
    }

    private func loadPicked(_ item: PhotosPickerItem) async {
        loadingVideo = true
        defer { loadingVideo = false }
        do {
            if let movie = try await item.loadTransferable(type: PickedMovie.self) {
                await setVideo(movie.url)
            } else {
                errorMessage = "Não foi possível abrir este vídeo."
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func importFile(_ url: URL) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("file-\(UUID().uuidString).\(url.pathExtension.isEmpty ? "mov" : url.pathExtension)")
        do {
            try FileManager.default.copyItem(at: url, to: destination)
            await setVideo(destination)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func setVideo(_ url: URL) async {
        errorMessage = nil
        videoURL = url
        timeScale = 1
        do {
            let (videoInfo, _, _) = try await PoseExtractor.info(url: url)
            info = videoInfo
        } catch {
            info = nil
            errorMessage = error.localizedDescription
        }
    }

    private func analyze() async {
        guard let url = videoURL else { return }
        errorMessage = nil
        let session = await builder.run(
            videoURL: url,
            title: title.trimmingCharacters(in: .whitespaces),
            stroke: stroke,
            isReference: isReference,
            timeScale: timeScale,
            context: context
        )
        if let session {
            videoURL = nil
            info = nil
            pickedItem = nil
            title = ""
            createdSession = session
        } else if case .failed(let message) = builder.phase {
            errorMessage = message
        }
        builder.phase = .idle
    }
}
