import SwiftUI
import SwiftData
import AVKit
import Charts
import MotionCore

/// Loops one swing of the video in slow motion and publishes the current time.
final class LoopPlayer: ObservableObject {
    let player: AVPlayer
    @Published var currentTime: Double = 0
    private var observer: Any?
    private let start: Double
    private let end: Double
    private var rate: Float

    init(url: URL, start: Double, end: Double, rate: Float) {
        self.player = AVPlayer(url: url)
        self.start = start
        self.end = end
        self.rate = rate
        player.isMuted = true
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 60), queue: .main) { [weak self] time in
            guard let self else { return }
            self.currentTime = time.seconds
            if time.seconds >= self.end { self.restart() }
        }
        restart()
    }

    func restart() {
        player.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            guard let self else { return }
            self.player.playImmediately(atRate: self.rate)
        }
    }

    func setRate(_ newRate: Float) {
        rate = newRate
        player.playImmediately(atRate: newRate)
    }

    deinit {
        if let observer { player.removeTimeObserver(observer) }
        player.pause()
    }
}

/// Skeleton and wrist trail drawn over the video.
struct SkeletonVideoOverlay: View {
    @ObservedObject var loop: LoopPlayer
    let processed: ProcessedTrack
    let side: Side
    let swingStart: Double

    var body: some View {
        Canvas { context, size in
            let iw = processed.imageWidth
            let ih = processed.imageHeight
            guard iw > 0, ih > 0 else { return }
            let s = min(size.width / iw, size.height / ih)
            let ox = (size.width - iw * s) / 2
            let oy = (size.height - ih * s) / 2
            func point(_ v: Vec2) -> CGPoint { CGPoint(x: ox + v.x * s, y: oy + v.y * s) }

            let i = processed.nearestIndex(fileTime: loop.currentTime)
            let i0 = processed.nearestIndex(fileTime: swingStart)

            if i0 < i {
                var trail = Path()
                var started = false
                for k in i0...i {
                    let v = processed.px(.wrist(side), k)
                    guard v.isValid else { continue }
                    if started { trail.addLine(to: point(v)) } else { trail.move(to: point(v)); started = true }
                }
                context.stroke(trail, with: .color(.yellow.opacity(0.85)), lineWidth: 3)
            }

            for (a, b) in Skeleton.bones {
                let pa = processed.px(a, i)
                let pb = processed.px(b, i)
                guard pa.isValid, pb.isValid else { continue }
                var path = Path()
                path.move(to: point(pa))
                path.addLine(to: point(pb))
                let hitting = Skeleton.isHittingArm(a, side: side) && Skeleton.isHittingArm(b, side: side)
                context.stroke(path, with: .color(hitting ? .orange : .white.opacity(0.85)), lineWidth: hitting ? 4 : 2)
            }
            for j in Joint.allCases {
                let v = processed.px(j, i)
                guard v.isValid else { continue }
                let p = point(v)
                context.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)), with: .color(.white))
            }
        }
        .allowsHitTesting(false)
    }
}

struct SwingDetailView: View {
    @Bindable var swing: SwingRecord
    @Environment(\.modelContext) private var context
    @Query(sort: \ReferenceRecord.createdAt, order: .reverse) private var references: [ReferenceRecord]

    @State private var processed: ProcessedTrack?
    @State private var loop: LoopPlayer?
    @State private var rate: Float = 0.25
    @State private var showReferencePicker = false
    @State private var compareWith: ReferenceRecord?
    @State private var showSaveReference = false
    @State private var referenceName = ""
    @State private var savedMessage: String?

    var body: some View {
        let metrics = swing.metrics
        let motion = swing.motion
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                videoSection

                Picker("Tipo de golpe", selection: $swing.strokeTypeRaw) {
                    ForEach(StrokeType.allCases.filter { $0 != .mixed }, id: \.self) { type in
                        Text(type.label).tag(type.rawValue)
                    }
                }
                .pickerStyle(.segmented)

                if let metrics {
                    SwingMetricsGrid(metrics: metrics)
                    TipsView(tips: TennisCoach.tips(for: metrics, stroke: swing.strokeType))
                    KineticChainView(chain: metrics.chain)
                }

                if let motion {
                    chart(title: "Velocidade do punho (m/s)", times: motion.times, values: motion.wristSpeed)
                    chart(title: "Ângulo do cotovelo (°)", times: motion.times, values: motion.elbowAngle)
                }

                VStack(spacing: 10) {
                    Button {
                        showReferencePicker = true
                    } label: {
                        Label("Comparar com uma referência", systemImage: "person.2")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(references.isEmpty)

                    if references.isEmpty {
                        Text("Para comparar, salve antes um golpe de profissional como referência.")
                            .font(.caption).foregroundStyle(.secondary)
                    }

                    Button {
                        referenceName = swing.session.map { "\($0.displayTitle) – golpe \(swing.index)" } ?? "Golpe \(swing.index)"
                        showSaveReference = true
                    } label: {
                        Label("Salvar como referência", systemImage: "star")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding()
        }
        .navigationTitle("Golpe \(swing.index)")
        .navigationBarTitleDisplayMode(.inline)
        .task { load() }
        .onDisappear { loop?.player.pause() }
        .sheet(isPresented: $showReferencePicker) {
            ReferencePicker(references: references, preferred: swing.strokeType) { reference in
                showReferencePicker = false
                compareWith = reference
            }
        }
        .navigationDestination(item: $compareWith) { reference in
            CompareView(swing: swing, reference: reference)
        }
        .alert("Salvar como referência", isPresented: $showSaveReference) {
            TextField("Nome", text: $referenceName)
            Button("Salvar") { saveReference() }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Use golpes de profissionais (ou o seu melhor golpe) como modelo para comparar.")
        }
        .alert(savedMessage ?? "", isPresented: Binding(get: { savedMessage != nil }, set: { if !$0 { savedMessage = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    @ViewBuilder
    private var videoSection: some View {
        if let loop, let processed {
            VideoPlayer(player: loop.player) {
                SkeletonVideoOverlay(loop: loop, processed: processed, side: swing.session?.side ?? .right, swingStart: swing.fileStartTime)
            }
            .aspectRatio(processed.imageWidth / max(processed.imageHeight, 1), contentMode: .fit)
            .frame(maxHeight: 460)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            Picker("Velocidade", selection: $rate) {
                Text("0,1×").tag(Float(0.1))
                Text("0,25×").tag(Float(0.25))
                Text("0,5×").tag(Float(0.5))
                Text("1×").tag(Float(1))
            }
            .pickerStyle(.segmented)
            .onChange(of: rate) { _, newRate in loop.setRate(newRate) }
        } else {
            ProgressView("Carregando o vídeo…")
                .frame(maxWidth: .infinity, minHeight: 200)
        }
    }

    private func chart(title: String, times: [Double], values: [Double]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Chart {
                ForEach(SeriesPoint.make(times, values)) { p in
                    LineMark(x: .value("Tempo (s)", p.t), y: .value(title, p.v))
                }
                RuleMark(x: .value("Contato", 0.0))
                    .foregroundStyle(.orange)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            .chartXAxisLabel("Segundos em relação ao contato")
            .frame(height: 170)
        }
    }

    private func load() {
        guard loop == nil, let session = swing.session else { return }
        let url = Storage.videoURL(session.videoFileName)
        processed = SessionBuilder.processedTrack(for: session)
        loop = LoopPlayer(url: url, start: swing.fileStartTime, end: swing.fileEndTime, rate: rate)
    }

    private func saveReference() {
        let name = referenceName.trimmingCharacters(in: .whitespaces)
        let reference = ReferenceRecord(
            name: name.isEmpty ? "Referência" : name,
            strokeType: swing.strokeType,
            metricsData: swing.metricsData,
            motionData: swing.motionData
        )
        context.insert(reference)
        try? context.save()
        savedMessage = "Referência salva."
    }
}

struct ReferencePicker: View {
    let references: [ReferenceRecord]
    let preferred: StrokeType
    let onPick: (ReferenceRecord) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let same = references.filter { $0.strokeType == preferred }
        let others = references.filter { $0.strokeType != preferred }
        NavigationStack {
            List {
                if !same.isEmpty {
                    Section(preferred.label) {
                        ForEach(same) { r in row(r) }
                    }
                }
                if !others.isEmpty {
                    Section("Outros golpes") {
                        ForEach(others) { r in row(r) }
                    }
                }
            }
            .navigationTitle("Escolha a referência")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
            }
        }
    }

    private func row(_ r: ReferenceRecord) -> some View {
        Button {
            onPick(r)
        } label: {
            VStack(alignment: .leading) {
                Text(r.name).foregroundStyle(.primary)
                Text("\(r.strokeType.label) · \(r.metrics?.peakWristSpeed.display(1, "m/s") ?? "—")")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
