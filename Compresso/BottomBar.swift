import SwiftUI

/// Barre du bas : synthèse du gain attendu, bouton de lancement, puis suivi du batch.
struct BottomBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.isRunning {
                BatchProgressPanel(model: model)
            } else {
                SummaryPanel()
            }
        }
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
        .padding(.horizontal, 14)
        .padding(.bottom, 2)
        .animation(.smooth, value: model.isRunning)
    }
}

private struct SummaryPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let totals = model.pendingTotals
        HStack(spacing: 18) {
            if let summary = model.lastSummary {
                LastBatchBadge(summary: summary)
                Divider().frame(height: 36)
            }
            Stat(title: "Sélection", value: "\(totals.count) vidéo\(totals.count > 1 ? "s" : "")",
                 detail: totals.duration > 0 ? Fmt.duration(totals.duration) : nil)
            Stat(title: "Taille actuelle", value: Fmt.bytes(totals.originalSize))
            Image(systemName: "arrow.right").foregroundStyle(.secondary)
            Stat(title: "Après compression", value: "~ " + Fmt.bytes(totals.estimatedSize),
                 detail: model.calibrationSampleCount > 0 ? "affinée sur \(model.calibrationSampleCount) fichier(s)" : "estimation")
            GainGauge(ratio: totals.gainRatio, gain: totals.gain)
            Spacer(minLength: 12)
            Button {
                model.startBatch()
            } label: {
                Label("Compresser", systemImage: "wand.and.sparkles")
                    .font(.headline)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(!model.canStart)
            .keyboardShortcut(.return, modifiers: .command)
            .help("Lancer la compression des vidéos cochées (⌘↩)")
        }
    }
}

private struct GainGauge: View {
    let ratio: Double
    let gain: Int64

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Gain attendu").font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Fmt.bytes(max(gain, 0)))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.green)
                    .monospacedDigit()
                Text(Fmt.percent(max(ratio, 0)))
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule()
                        .fill(LinearGradient(colors: [.green, .mint], startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * min(max(ratio, 0), 1))
                }
            }
            .frame(width: 150, height: 6)
        }
    }
}

private struct LastBatchBadge: View {
    let summary: BatchSummary

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: summary.stopped ? "stop.circle.fill" : "checkmark.seal.fill")
                .font(.title2)
                .foregroundStyle(summary.stopped ? .orange : .green)
            VStack(alignment: .leading, spacing: 1) {
                Text(summary.stopped ? "Batch interrompu" : "Batch terminé").font(.caption).foregroundStyle(.secondary)
                Text("\(Fmt.bytes(max(summary.savedBytes, 0))) gagnés")
                    .font(.headline)
                Text("\(summary.converted) ok · \(summary.skipped) conservée(s) · \(summary.failed) échec(s) · \(Fmt.duration(summary.elapsed))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct Stat: View {
    let title: String
    let value: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline).monospacedDigit()
            if let detail {
                Text(detail).font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }
}

/// Suivi d'un batch en cours : fichier courant et ensemble.
/// Le modèle est passé explicitement : le contenu du TimelineView est évalué hors du corps de la vue
/// et ne retrouve pas toujours l'environnement (crash « No Observable object of type AppModel found »).
private struct BatchProgressPanel: View {
    let model: AppModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date
            VStack(spacing: 12) {
                if let item = model.currentItem {
                    currentFile(item, now: now)
                }
                overall(now: now)
            }
        }
    }

    private func currentFile(_ item: VideoItem, now: Date) -> some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().stroke(.quaternary, lineWidth: 5)
                Circle()
                    .trim(from: 0, to: item.progress)
                    .stroke(model.isPaused ? Color.orange : Color.accentColor, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.4), value: item.progress)
                Text(Fmt.percent(item.progress))
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
            }
            .frame(width: 48, height: 48)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(model.isPaused ? "En pause" : "Compression en cours")
                        .font(.caption)
                        .foregroundStyle(model.isPaused ? .orange : .secondary)
                    if let plan = model.plan(for: item) {
                        Text(transformLabel(plan))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(item.name)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 12)
            Stat(title: "Écoulé", value: Fmt.duration(model.itemElapsed(item, at: now)))
            Stat(title: "Restant", value: model.currentRemaining().map(Fmt.remaining) ?? "calcul…")
            Stat(title: "Vitesse", value: item.speed > 0 ? String(format: "×%.2f", item.speed) : "—",
                 detail: item.fps > 0 ? String(format: "%.0f i/s", item.fps) : nil)
            Stat(title: "CPU", value: item.cpuUsage > 0 ? "\(Int((item.cpuUsage * 100).rounded())) %" : "—",
                 detail: item.cpuUsage > 0 ? "\(Fmt.percent(item.cpuUsage / Double(Self.cores))) de \(Self.cores) cœurs" : nil)
                .help("Charge de ffmpeg, comme dans le Moniteur d'activité (100 % = un cœur)")
            Stat(title: "Taille actuelle", value: Fmt.bytes(item.sourceSize))
            Stat(title: "Taille projetée",
                 value: item.progress > 0.03 ? Fmt.bytes(Int64(Double(item.currentSize) / item.progress)) : "—",
                 detail: "écrit : \(Fmt.bytes(item.currentSize))")
            controls
        }
    }

    private static let cores = ProcessInfo.processInfo.activeProcessorCount

    private func transformLabel(_ plan: ConversionPlan) -> String {
        let v = plan.info.video
        var text = "· \(v.codecLabel) \(v.resolutionLabel) → \(plan.profile.encoder.shortLabel)"
        if plan.isDownscaled {
            text += " " + VideoStreamInfo.label(width: plan.outputWidth, height: plan.outputHeight)
        }
        return text
    }

    private var controls: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                Button(model.isPaused ? "Reprendre" : "Pause", systemImage: model.isPaused ? "play.fill" : "pause.fill") {
                    model.togglePause()
                }
                .help(model.isPaused ? "Reprendre" : "Mettre en pause (ffmpeg est suspendu)")
                Button("Passer", systemImage: "forward.end.fill") { model.skipCurrent() }
                    .help("Abandonner cette vidéo et passer à la suivante")
                Button("Arrêter", systemImage: "stop.fill", role: .destructive) { model.stopBatch() }
                    .help("Arrêter le batch (la vidéo en cours est abandonnée)")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.glass)
            .controlSize(.large)
        }
    }

    private func overall(now: Date) -> some View {
        let progress = model.batchProgress
        let remaining = model.batchRemaining(at: now)
        let pending = model.items.filter { $0.isChecked && $0.status == .pending && $0.info != nil }.count
        let done = model.batchConverted + model.batchSkipped + model.batchFailed
        return VStack(spacing: 6) {
            ProgressView(value: progress)
                .progressViewStyle(.linear)
                .tint(model.isPaused ? .orange : .accentColor)
            HStack(spacing: 16) {
                Text("Ensemble : \(Fmt.percent(progress))").fontWeight(.semibold)
                Text("\(done) traitée(s) · \(pending + (model.currentItem == nil ? 0 : 1)) restante(s)")
                Text("Écoulé \(Fmt.duration(model.batchElapsed(at: now)))")
                if let remaining {
                    Text("Restant ≈ \(Fmt.remaining(remaining))")
                    Text("Fin vers \((now + remaining).formatted(date: .omitted, time: .shortened))")
                } else {
                    Text("Restant : calcul…")
                }
                Spacer()
                if model.batchSavedBytes > 0 {
                    Label("\(Fmt.bytes(model.batchSavedBytes)) déjà gagnés", systemImage: "arrow.down.circle.fill")
                        .foregroundStyle(.green)
                }
            }
            .font(.callout)
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
    }
}
