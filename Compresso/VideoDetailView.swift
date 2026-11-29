import SwiftUI

/// Fiche détaillée d'une vidéo : pistes, plan de conversion et commande ffmpeg.
struct VideoDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: VideoItem

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                if let image = item.thumbnail {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 112, height: 63)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name).font(.title3.weight(.semibold)).lineLimit(2)
                    Text(item.url.deletingLastPathComponent().path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(2)
                }
                Spacer()
            }
            .padding(20)

            Form {
                if let info = item.info {
                    Section("Fichier") {
                        LabeledContent("Conteneur", value: info.containerName)
                        LabeledContent("Taille", value: Fmt.bytes(item.sourceSize))
                        LabeledContent("Durée", value: Fmt.duration(info.duration))
                        LabeledContent("Débit global", value: Fmt.bitrate(info.overallBitRate))
                        if info.chapterCount > 0 {
                            LabeledContent("Chapitres", value: "\(info.chapterCount)")
                        }
                    }
                    let v = info.video
                    Section("Vidéo") {
                        LabeledContent("Codec", value: [v.codecLabel, v.profile].compactMap { $0 }.joined(separator: " · "))
                        LabeledContent("Résolution", value: "\(v.width)×\(v.height) (\(v.resolutionLabel))"
                            + (v.rotation != 0 ? " · rotation \(v.rotation)°" : ""))
                        LabeledContent("Cadence", value: v.fps > 0 ? Fmt.fps(v.fps) : "—")
                        LabeledContent("Échantillonnage", value: "\(v.pixelFormat ?? "?") · \(v.bitDepth) bits")
                        LabeledContent("Débit vidéo", value: v.bitRate.map(Fmt.bitrate) ?? "—")
                        if v.isHDR {
                            LabeledContent("HDR", value: v.hasDolbyVision ? "Dolby Vision" : (v.colorTransfer == "arib-std-b67" ? "HLG" : "HDR10"))
                        }
                    }
                    if !info.audio.isEmpty {
                        Section("Audio") {
                            ForEach(info.audio, id: \.index) { a in
                                LabeledContent("Piste \(a.index)") {
                                    Text([CodecNames.label(a.codec), a.channelsLabel, a.language, a.title, a.bitRate.map(Fmt.bitrate)]
                                        .compactMap { $0 }.joined(separator: " · "))
                                }
                            }
                        }
                    }
                    if !info.subtitles.isEmpty {
                        Section("Sous-titres") {
                            ForEach(info.subtitles, id: \.index) { s in
                                LabeledContent("Piste \(s.index)") {
                                    Text([s.codec, s.language, s.title, s.isText ? nil : "image"].compactMap { $0 }.joined(separator: " · "))
                                }
                            }
                        }
                    }
                    if let plan = model.plan(for: item) {
                        Section("Après compression (\(model.matchingProfile?.name ?? "réglages personnalisés"))") {
                            LabeledContent("Vidéo", value: "\(plan.profile.encoder.label) · \(plan.outputWidth)×\(plan.outputHeight)")
                            LabeledContent("Débit vidéo estimé", value: Fmt.bitrate(plan.estimatedVideoBitrate))
                            LabeledContent("Débit audio estimé", value: Fmt.bitrate(plan.estimatedAudioBitrate))
                            LabeledContent("Taille estimée", value: model.estimatedSize(for: item).map(Fmt.bytes) ?? "—")
                            if let result = item.resultSize {
                                LabeledContent("Taille obtenue", value: Fmt.bytes(result))
                            }
                            ForEach(plan.warnings, id: \.self) { warning in
                                Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                            }
                        }
                        Section("Commande ffmpeg") {
                            let output = item.url.deletingLastPathComponent()
                                .appending(path: item.url.deletingPathExtension().lastPathComponent + "_c." + plan.profile.container.fileExtension)
                            Text(commandLine(plan.arguments(input: item.url, output: output)))
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                }
                if case .failed(let message) = item.status {
                    Section("Erreur") {
                        Text(message).font(.caption.monospaced()).foregroundStyle(.red).textSelection(.enabled)
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Button("Afficher dans le Finder") { model.reveal([item.url]) }
                Spacer()
                Button("Fermer") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 620, height: 680)
    }

    private func commandLine(_ args: [String]) -> String {
        (["ffmpeg"] + args).map { arg in
            arg.contains(where: { " '\"()&;".contains($0) }) ? "'" + arg.replacingOccurrences(of: "'", with: "'\\''") + "'" : arg
        }.joined(separator: " ")
    }
}
