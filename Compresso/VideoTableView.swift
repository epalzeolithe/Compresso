import SwiftUI

struct VideoTableView: View {
    @Environment(AppModel.self) private var model
    let search: String
    @State private var selection = Set<VideoItem.ID>()
    @State private var sortOrder = [KeyPathComparator(\VideoItem.sortFolder), KeyPathComparator(\VideoItem.sortName)]

    private var rows: [VideoItem] {
        guard !search.isEmpty else { return model.items }
        return model.items.filter { $0.name.localizedCaseInsensitiveContains(search) || $0.folderLabel.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("") { (item: VideoItem) in
                CheckCell(item: item)
            }
            .width(22)

            TableColumn("Vidéo", value: \.sortName) { item in
                NameCell(model: model, item: item)
            }
            .width(min: 200, ideal: 260)

            TableColumn("Taille", value: \.sortSize) { item in
                Text(item.sourceSize > 0 ? Fmt.bytes(item.sourceSize) : "—")
                    .monospacedDigit()
            }
            .width(min: 60, ideal: 66)

            TableColumn("Durée", value: \.sortDuration) { item in
                Text(item.info.map { Fmt.duration($0.duration) } ?? "—")
                    .monospacedDigit()
            }
            .width(min: 50, ideal: 56)

            TableColumn("Résolution", value: \.sortPixels) { item in
                ResolutionCell(item: item)
            }
            .width(min: 72, ideal: 84)

            TableColumn("Codec · débit", value: \.sortBitrate) { item in
                CodecCell(item: item)
            }
            .width(min: 80, ideal: 96)

            TableColumn("Audio") { item in
                AudioCell(item: item)
            }
            .width(min: 70, ideal: 84)

            TableColumn("Après compression") { item in
                EstimateCell(model: model, item: item)
            }
            .width(min: 120, ideal: 140)

            TableColumn("État", value: \.sortStatus) { item in
                StatusCell(model: model, item: item)
            }
            .width(min: 96, ideal: 118)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: true))
        .onChange(of: sortOrder) { _, order in
            // La liste du modèle suit le tri affiché : le batch traite les vidéos dans cet ordre.
            model.items.sort(using: order)
        }
        .contextMenu(forSelectionType: VideoItem.ID.self) { ids in
            ItemContextMenu(model: model, items: model.items.filter { ids.contains($0.id) })
        } primaryAction: { ids in
            model.open(model.items.filter { ids.contains($0.id) }.map(\.url))
        }
        .onKeyPress(.space) {
            // Espace coche ou décoche la sélection, comme dans le Finder pour les cases à cocher.
            let targets = model.items.filter { selection.contains($0.id) && $0.canConvert && !$0.status.isFinished }
            guard !targets.isEmpty else { return .ignored }
            let newValue = !targets.allSatisfy(\.isChecked)
            model.setChecked(newValue, for: targets)
            return .handled
        }
        .onDeleteCommand {
            model.remove(model.items.filter { selection.contains($0.id) })
        }
    }
}

// MARK: - Cellules

private struct CheckCell: View {
    @Bindable var item: VideoItem

    var body: some View {
        Toggle("", isOn: $item.isChecked)
            .labelsHidden()
            .toggleStyle(.checkbox)
            .disabled(!item.canConvert || item.status.isFinished)
            .help("Inclure dans la compression")
    }
}

/// Les cellules qui lisent le modèle le reçoivent explicitement : celles d'un Table n'héritent pas
/// toujours de l'environnement (crash « No Observable object of type AppModel found »).
private struct NameCell: View {
    let model: AppModel
    let item: VideoItem

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                if let image = item.thumbnail {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "film")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 54, height: 32)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .onAppear { model.loadThumbnail(for: item) }

            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .fontWeight(.medium)
                HStack(spacing: 4) {
                    if let error = item.probeError {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    } else if let note = item.note {
                        Label(note, systemImage: "info.circle")
                            .foregroundStyle(.tint)
                    } else {
                        Text(item.folderLabel)
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.head)
            }
        }
        .padding(.vertical, 2)
        .help(item.url.path)
    }
}

private struct ResolutionCell: View {
    let item: VideoItem

    var body: some View {
        if let v = item.info?.video {
            VStack(alignment: .leading, spacing: 2) {
                Badge(text: v.resolutionLabel, color: badgeColor(v.resolutionLabel))
                Text("\(v.width)×\(v.height)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
        } else if item.isProbing {
            ProgressView().controlSize(.mini)
        } else {
            Text("—")
        }
    }

    private func badgeColor(_ label: String) -> Color {
        switch label {
        case "4K": .purple
        case "1440p": .indigo
        case "1080p": .blue
        case "720p": .teal
        default: .gray
        }
    }
}

private struct CodecCell: View {
    let item: VideoItem

    var body: some View {
        if let v = item.info?.video {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(v.codecLabel)
                    if v.isHDR {
                        Badge(text: v.hasDolbyVision ? "DV" : "HDR", color: .orange)
                    }
                }
                Text([v.bitRate.map(Fmt.bitrate), v.bitDepth > 8 ? "\(v.bitDepth) bits" : nil].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        } else {
            Text("—")
        }
    }
}

private struct AudioCell: View {
    let item: VideoItem

    var body: some View {
        if let audio = item.info?.audio, let first = audio.first {
            HStack(spacing: 4) {
                Text("\(CodecNames.label(first.codec)) \(first.channelsLabel)")
                if audio.count > 1 {
                    Text("+\(audio.count - 1)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .help(audio.map { "\(CodecNames.label($0.codec)) \($0.channelsLabel)\($0.language.map { " · \($0)" } ?? "")" }
                .joined(separator: "\n"))
        } else if item.info != nil {
            Text("Muet").foregroundStyle(.secondary)
        } else {
            Text("—")
        }
    }
}

/// Taille estimée (ou réelle une fois converti) et gain correspondant.
private struct EstimateCell: View {
    let model: AppModel
    let item: VideoItem

    var body: some View {
        let original = item.sourceSize
        if let result = item.resultSize, item.status.isFinished {
            sizeLine(size: result, original: original, prefix: "", isFinal: true)
        } else if item.status == .converting, item.progress > 0.03 {
            // Projection d'après la taille déjà écrite par ffmpeg.
            let projected = Int64(Double(item.currentSize) / item.progress)
            sizeLine(size: projected, original: original, prefix: "≈ ", isFinal: false)
        } else if let estimate = model.estimatedSize(for: item) {
            sizeLine(size: estimate, original: original, prefix: "~ ", isFinal: false)
                .opacity(item.isChecked && !model.isBelowThreshold(item) ? 1 : 0.5)
        } else {
            Text("—")
        }
    }

    @ViewBuilder
    private func sizeLine(size: Int64, original: Int64, prefix: String, isFinal: Bool) -> some View {
        let ratio = original > 0 ? 1 - Double(size) / Double(original) : 0
        let plan = model.plan(for: item)
        HStack(spacing: 6) {
            Text(prefix + Fmt.bytes(size))
                .monospacedDigit()
                .fontWeight(isFinal ? .semibold : .regular)
            if ratio > 0.03 {
                Text("−" + Fmt.percent(ratio))
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.green)
            } else {
                Text("aucun gain")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if let plan, plan.isDownscaled, !isFinal {
                Image(systemName: "arrow.down.right.and.arrow.up.left")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help("Réduite en \(plan.outputWidth)×\(plan.outputHeight)")
            }
            if let plan, !plan.warnings.isEmpty, !isFinal {
                Image(systemName: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .help(plan.warnings.joined(separator: "\n"))
            }
        }
    }
}

private struct StatusCell: View {
    let model: AppModel
    let item: VideoItem

    var body: some View {
        switch item.status {
        case .pending:
            if item.probeError != nil {
                Label("Illisible", systemImage: "xmark.octagon").foregroundStyle(.secondary)
            } else if item.isDownloading {
                Label("Téléchargement iCloud…", systemImage: "icloud.and.arrow.down").foregroundStyle(.secondary)
            } else if item.isProbing {
                Text("Analyse…").foregroundStyle(.secondary)
            } else if item.isChecked, model.isBelowThreshold(item) {
                Label("Ignorée", systemImage: "minus.circle").foregroundStyle(.tertiary)
                    .help("Gain estimé inférieur au seuil de \(Int(model.gainThreshold)) %")
            } else if item.isChecked {
                Label("En attente", systemImage: "clock").foregroundStyle(.secondary)
            } else {
                Label("Ignorée", systemImage: "minus.circle").foregroundStyle(.tertiary)
            }
        case .converting:
            HStack(spacing: 6) {
                ProgressView(value: item.progress)
                    .progressViewStyle(.linear)
                    .tint(model.isPaused ? .orange : .accentColor)
                Text(Fmt.percent(item.progress))
                    .font(.caption)
                    .monospacedDigit()
                    .frame(width: 34, alignment: .trailing)
            }
        case .done:
            Label("Terminée", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .skipped(let reason):
            Label("Conservée", systemImage: "arrow.uturn.backward.circle").foregroundStyle(.orange)
                .help(reason)
        case .failed(let message):
            Label("Échec", systemImage: "xmark.circle.fill").foregroundStyle(.red)
                .help(message)
        case .cancelled:
            Label("Annulée", systemImage: "stop.circle").foregroundStyle(.secondary)
        }
    }
}

struct Badge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .foregroundStyle(color)
            .background(color.opacity(0.15), in: Capsule())
    }
}

// MARK: - Menu contextuel

/// Le modèle est passé explicitement : le menu est hébergé hors de la hiérarchie de la fenêtre
/// et n'hérite pas toujours de l'environnement (crash « No Observable object of type AppModel found »).
private struct ItemContextMenu: View {
    let model: AppModel
    let items: [VideoItem]

    var body: some View {
        let urls = items.map(\.url)
        let outputs = items.compactMap { $0.status == .done ? $0.outputURL : nil }
        let checkable = items.filter { $0.canConvert && !$0.status.isFinished }
        let resettable = items.filter { $0.status != .pending && $0.status != .converting }
        let suffixDone = items.filter { $0.status == .done && $0.outputURL != $0.url }

        if !urls.isEmpty {
            Button("Lire", systemImage: "play.fill") { model.open(urls) }
            Button("Ouvrir avec QuickTime Player", systemImage: "play.rectangle") { model.openWithQuickTime(urls) }
            Button("Afficher dans le Finder", systemImage: "folder") { model.reveal(urls) }
        }
        if !outputs.isEmpty, outputs != urls {
            Divider()
            Button("Lire la version compressée", systemImage: "play.circle") { model.open(outputs) }
            Button("Afficher la version compressée", systemImage: "folder.badge.gearshape") { model.reveal(outputs) }
            if items.count == 1, let item = items.first, let output = item.outputURL {
                Button("Comparer l'original et la version compressée", systemImage: "rectangle.split.2x1") {
                    model.openWithQuickTime([item.url, output])
                }
            }
        }
        Divider()
        if items.count == 1, let item = items.first, item.info != nil {
            Button("Informations détaillées…", systemImage: "info.circle") { model.detailItem = item }
        }
        Button("Copier le chemin", systemImage: "doc.on.doc") { model.copyPaths(urls) }
        if !checkable.isEmpty {
            Divider()
            if checkable.contains(where: { !$0.isChecked }) {
                Button("Cocher", systemImage: "checkmark.square") { model.setChecked(true, for: checkable) }
            }
            if checkable.contains(where: \.isChecked) {
                Button("Décocher", systemImage: "square") { model.setChecked(false, for: checkable) }
            }
        }
        if !resettable.isEmpty {
            Button("Remettre en attente", systemImage: "arrow.counterclockwise") { model.reset(resettable) }
        }
        if !suffixDone.isEmpty {
            Divider()
            Button("Mettre l'original à la corbeille", systemImage: "trash") { model.trashOriginals(suffixDone) }
        }
        Divider()
        Button("Retirer de la liste", systemImage: "minus.circle", role: .destructive) { model.remove(items) }
            .disabled(items.allSatisfy { $0.status == .converting })
    }
}
