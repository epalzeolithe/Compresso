import Foundation

// MARK: - Réglages d'encodage

nonisolated enum VideoEncoder: String, Codable, CaseIterable, Identifiable, Sendable {
    case hevcVideoToolbox, hevcX265, av1SVT

    var id: String { rawValue }

    var label: String {
        switch self {
        case .hevcVideoToolbox: "HEVC · puce Apple"
        case .hevcX265: "HEVC · x265"
        case .av1SVT: "AV1 · SVT-AV1"
        }
    }

    var shortLabel: String {
        switch self {
        case .hevcVideoToolbox: "HEVC (matériel)"
        case .hevcX265: "HEVC"
        case .av1SVT: "AV1"
        }
    }

    var details: String {
        switch self {
        case .hevcVideoToolbox: "Encodeur matériel : très rapide et silencieux, mais fichiers environ 30 % plus gros qu'avec x265."
        case .hevcX265: "Encodeur logiciel de référence : excellent rapport taille/qualité, lisible partout chez Apple."
        case .av1SVT: "Le plus compact (≈ 25 % de moins que HEVC). Lecture matérielle sur puces M3 / A17 Pro et suivantes."
        }
    }

    var ffmpegName: String {
        switch self {
        case .hevcVideoToolbox: "hevc_videotoolbox"
        case .hevcX265: "libx265"
        case .av1SVT: "libsvtav1"
        }
    }

    /// Débit nécessaire par rapport à x265 pour une qualité visuelle comparable.
    var bitrateFactor: Double {
        switch self {
        case .hevcVideoToolbox: 1.35
        case .hevcX265: 1.0
        case .av1SVT: 0.75
        }
    }

    var hasSpeedSetting: Bool { self != .hevcVideoToolbox }
}

nonisolated enum QualityLevel: String, Codable, CaseIterable, Identifiable, Sendable {
    case veryHigh, high, balanced, compact

    var id: String { rawValue }

    var label: String {
        switch self {
        case .veryHigh: "Très haute"
        case .high: "Haute"
        case .balanced: "Équilibrée"
        case .compact: "Compacte"
        }
    }

    var x265CRF: Int {
        switch self {
        case .veryHigh: 20
        case .high: 22
        case .balanced: 24
        case .compact: 27
        }
    }
    var svtCRF: Int {
        switch self {
        case .veryHigh: 24
        case .high: 28
        case .balanced: 32
        case .compact: 37
        }
    }
    var videoToolboxQuality: Int {
        switch self {
        case .veryHigh: 70
        case .high: 62
        case .balanced: 55
        case .compact: 46
        }
    }

    /// Débit typique x265 en 1080p à 30 i/s pour ce niveau (base de l'estimation).
    var reference1080pBitrate: Double {
        switch self {
        case .veryHigh: 4_500_000
        case .high: 3_400_000
        case .balanced: 2_600_000
        case .compact: 1_700_000
        }
    }
}

nonisolated enum EncodeSpeed: String, Codable, CaseIterable, Identifiable, Sendable {
    case fast, medium, slow

    var id: String { rawValue }
    var label: String {
        switch self {
        case .fast: "Rapide"
        case .medium: "Normale"
        case .slow: "Lente"
        }
    }
    var x265Preset: String {
        switch self {
        case .fast: "fast"
        case .medium: "medium"
        case .slow: "slow"
        }
    }
    var svtPreset: Int {
        switch self {
        case .fast: 8
        case .medium: 6
        case .slow: 4
        }
    }
    /// Un préréglage plus lent compresse un peu mieux à qualité égale.
    var sizeFactor: Double {
        switch self {
        case .fast: 1.06
        case .medium: 1.0
        case .slow: 0.94
        }
    }
}

nonisolated enum MaxResolution: Int, Codable, CaseIterable, Identifiable, Sendable {
    case original = 0, p2160 = 2160, p1440 = 1440, p1080 = 1080, p720 = 720, p480 = 480

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .original: "Identique à la source"
        case .p2160: "4K (2160p) au plus"
        case .p1440: "1440p au plus"
        case .p1080: "1080p au plus"
        case .p720: "720p au plus"
        case .p480: "480p au plus"
        }
    }

    var shortLabel: String { self == .original ? "Source" : "\(rawValue)p" }

    /// Cadre paysage dans lequel l'image doit tenir (1080p → 1920×1080), retourné pour les vidéos portrait.
    var box: (long: Int, short: Int)? {
        guard self != .original else { return nil }
        return (rawValue * 16 / 9, rawValue)
    }
}

nonisolated enum AudioMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case copy, aacStandard, aacCompact

    var id: String { rawValue }

    var label: String {
        switch self {
        case .copy: "Conserver (AAC si incompatible)"
        case .aacStandard: "AAC 96 kb/s par canal"
        case .aacCompact: "AAC 64 kb/s par canal"
        }
    }

    var aacBitratePerChannel: Double { self == .aacCompact ? 64_000 : 96_000 }
}

nonisolated enum ContainerFormat: String, Codable, CaseIterable, Identifiable, Sendable {
    case mp4, mkv

    var id: String { rawValue }
    var label: String { self == .mp4 ? "MP4" : "MKV" }
    var fileExtension: String { rawValue }
    var ffmpegFormat: String { self == .mp4 ? "mp4" : "matroska" }

    var details: String {
        switch self {
        case .mp4: "Lisible partout (QuickTime, iPhone, Apple TV). Sous-titres texte convertis, sous-titres image (PGS, VobSub) abandonnés."
        case .mkv: "Conserve toutes les pistes, sous-titres et polices. Nécessite VLC ou IINA sur Mac."
        }
    }

    /// Codecs audio que le conteneur accepte tels quels.
    func accepts(audioCodec codec: String) -> Bool {
        switch self {
        case .mp4: ["aac", "mp3", "ac3", "eac3", "alac", "opus", "flac", "mp2"].contains(codec)
        case .mkv: !["wmav1", "wmav2", "wmapro", "cook", "ra_144", "ra_288"].contains(codec)
        }
    }
}

nonisolated struct EncodingProfile: Codable, Hashable, Sendable {
    var encoder: VideoEncoder = .hevcX265
    var quality: QualityLevel = .balanced
    var speed: EncodeSpeed = .medium
    var maxResolution: MaxResolution = .original
    var audio: AudioMode = .copy
    var container: ContainerFormat = .mp4
    var keepSubtitles = true

    /// Clé de calibration de l'estimation : les fichiers encodés avec les mêmes réglages se ressemblent.
    var calibrationKey: String { "\(encoder.rawValue)-\(quality.rawValue)" }

    var summary: String {
        var parts = [encoder.shortLabel, quality.label.lowercased()]
        if maxResolution != .original { parts.append("≤ \(maxResolution.shortLabel)") }
        parts.append(container.label)
        return parts.joined(separator: " · ")
    }
}

nonisolated struct NamedProfile: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    var symbol: String
    var profile: EncodingProfile
    var isBuiltIn: Bool

    static let builtIns: [NamedProfile] = [
        NamedProfile(id: "fast", name: "Rapide · puce Apple", symbol: "bolt.fill",
                     profile: EncodingProfile(encoder: .hevcVideoToolbox, quality: .high), isBuiltIn: true),
        NamedProfile(id: "hevc", name: "HEVC · même résolution", symbol: "sparkles",
                     profile: EncodingProfile(encoder: .hevcX265, quality: .balanced), isBuiltIn: true),
        NamedProfile(id: "hevc1080", name: "HEVC · 4K → 1080p", symbol: "arrow.down.right.and.arrow.up.left",
                     profile: EncodingProfile(encoder: .hevcX265, quality: .balanced, maxResolution: .p1080), isBuiltIn: true),
        NamedProfile(id: "av1", name: "AV1 · même résolution", symbol: "leaf.fill",
                     profile: EncodingProfile(encoder: .av1SVT, quality: .balanced), isBuiltIn: true),
        NamedProfile(id: "av1-1080", name: "AV1 · 1080p max", symbol: "leaf.arrow.triangle.circlepath",
                     profile: EncodingProfile(encoder: .av1SVT, quality: .balanced, maxResolution: .p1080), isBuiltIn: true),
        NamedProfile(id: "light720", name: "Léger · 720p", symbol: "feather",
                     profile: EncodingProfile(encoder: .hevcX265, quality: .compact, maxResolution: .p720, audio: .aacCompact),
                     isBuiltIn: true),
    ]
}

nonisolated enum OutputMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case suffix, replace

    var id: String { rawValue }

    var label: String {
        switch self {
        case .suffix: "À côté de l'original (suffixe _c)"
        case .replace: "Remplacer l'original"
        }
    }
}

nonisolated struct OutputOptions: Codable, Hashable, Sendable {
    var mode: OutputMode = .suffix
    /// Si la vidéo compressée n'est pas plus petite, elle est supprimée et l'original reste en place.
    var keepOriginalIfLarger = true
    /// Le fichier produit reprend les dates de création et de modification de l'original.
    var preserveDates = true
}

// MARK: - Plan de conversion d'un fichier

nonisolated struct ConversionPlan: Sendable {
    let info: VideoInfo
    let profile: EncodingProfile
    /// Dimensions de sortie (affichées, rotation appliquée).
    let outputWidth: Int
    let outputHeight: Int
    let estimatedVideoBitrate: Double
    let estimatedAudioBitrate: Double
    /// Pistes de sous-titres conservées, et motif d'abandon des autres.
    let keptSubtitles: [SubtitleStreamInfo]
    let warnings: [String]

    var isDownscaled: Bool { outputWidth < info.video.width || outputHeight < info.video.height }
    var outputPixels: Int { outputWidth * outputHeight }

    var estimatedSize: Int64 {
        let bytes = (estimatedVideoBitrate + estimatedAudioBitrate) * info.duration / 8
        return Int64(bytes * 1.01) // en-têtes et index du conteneur
    }

    init(info: VideoInfo, profile: EncodingProfile) {
        self.info = info
        self.profile = profile
        let v = info.video

        // Réduction éventuelle : l'image doit tenir dans le cadre choisi, orienté comme la vidéo.
        var w = v.width, h = v.height
        if let box = profile.maxResolution.box {
            let (boxW, boxH) = w >= h ? (box.long, box.short) : (box.short, box.long)
            let scale = min(1, Double(boxW) / Double(w), Double(boxH) / Double(h))
            if scale < 1 {
                w = Int((Double(w) * scale / 2).rounded()) * 2
                h = Int((Double(h) * scale / 2).rounded()) * 2
            }
        }
        outputWidth = w
        outputHeight = h

        // Débit vidéo visé : référence 1080p30 ajustée à la surface (exposant 0,75 : les grandes images
        // se compressent mieux par pixel) et à la cadence, puis à l'efficacité de l'encodeur.
        let pixelRatio = Double(w * h) / (1920 * 1080)
        let fps = min(max(v.fps > 0 ? v.fps : 30, 10), 120)
        let target = profile.quality.reference1080pBitrate * pow(pixelRatio, 0.75) * pow(fps / 30, 0.6)
            * profile.speed.sizeFactor * profile.encoder.bitrateFactor

        // Une source déjà très compressée ne regagne pas de détails : le débit de sortie reste plafonné
        // par l'information réellement présente (débit source ramené en « équivalent HEVC »).
        var videoBitrate = target
        if let source = v.bitRate, source > 0 {
            let hevcEquivalent = source / Self.codecCost(v.codec)
            let scaled = hevcEquivalent * pow(Double(w * h) / Double(max(v.width * v.height, 1)), 0.75)
            videoBitrate = min(target, scaled * profile.encoder.bitrateFactor * 0.92)
        }
        estimatedVideoBitrate = videoBitrate

        var audioBitrate = 0.0
        for track in info.audio {
            switch Self.audioAction(for: track, profile: profile) {
            case .copy: audioBitrate += track.bitRate ?? Double(track.channels) * 96_000
            case .aac(let bitrate): audioBitrate += bitrate
            }
        }
        estimatedAudioBitrate = audioBitrate

        var warnings: [String] = []
        var kept: [SubtitleStreamInfo] = []
        if profile.keepSubtitles {
            if profile.container == .mp4 {
                kept = info.subtitles.filter(\.isText)
                let dropped = info.subtitles.count - kept.count
                if dropped > 0 {
                    warnings.append("\(dropped) piste(s) de sous-titres image non conservée(s) en MP4 (choisir MKV pour les garder).")
                }
            } else {
                kept = info.subtitles
            }
        } else if !info.subtitles.isEmpty {
            warnings.append("Sous-titres non conservés (réglage).")
        }
        if v.hasDolbyVision {
            warnings.append("Dolby Vision non conservé : la couche HDR10 de base est gardée.")
        }
        if profile.container == .mp4, info.hasAttachments {
            warnings.append("Pièces jointes MKV (polices) non conservées en MP4.")
        }
        keptSubtitles = kept
        self.warnings = warnings
    }

    /// Bits nécessaires par rapport à HEVC pour une qualité comparable.
    static func codecCost(_ codec: String) -> Double {
        switch codec {
        case "hevc": 1.0
        case "av1": 0.8
        case "vp9": 1.05
        case "h264": 1.6
        case "vp8": 1.7
        case "vc1", "wmv3": 1.9
        case "mpeg4", "msmpeg4v3", "msmpeg4v2", "wmv1", "wmv2", "flv1", "h263": 2.2
        case "mpeg2video": 2.8
        case "mpeg1video": 3.2
        case "prores", "dnxhd", "mjpeg", "rawvideo", "ffv1", "huffyuv", "cfhd": 8
        default: 1.6
        }
    }

    enum AudioAction: Equatable {
        case copy
        case aac(Double)
    }

    static func audioAction(for track: AudioStreamInfo, profile: EncodingProfile) -> AudioAction {
        let channels = max(track.channels, 1)
        let aac = AudioAction.aac(min(Double(channels) * profile.audio.aacBitratePerChannel, 640_000))
        switch profile.audio {
        case .copy:
            return profile.container.accepts(audioCodec: track.codec) ? .copy
                : .aac(min(Double(channels) * 96_000, 640_000))
        case .aacStandard, .aacCompact:
            // Une piste AAC déjà plus légère que la cible est recopiée : la réencoder la dégraderait sans gain.
            if track.codec == "aac", let bitrate = track.bitRate, case .aac(let target) = aac, bitrate <= target * 1.1 {
                return .copy
            }
            return aac
        }
    }

    /// Ligne de commande ffmpeg complète.
    func arguments(input: URL, output: URL) -> [String] {
        let v = info.video
        var args = ["-nostdin", "-hide_banner", "-loglevel", "error", "-y",
                    "-progress", "pipe:1", "-nostats", "-i", input.path]

        args += ["-map", "0:\(v.index)"]
        for track in info.audio { args += ["-map", "0:\(track.index)"] }
        for track in keptSubtitles { args += ["-map", "0:\(track.index)"] }
        if profile.container == .mkv, info.hasAttachments { args += ["-map", "0:t?"] }
        args += ["-map_metadata", "0", "-map_chapters", "0"]

        // Vidéo
        if isDownscaled {
            args += ["-vf", "scale=\(outputWidth):\(outputHeight):flags=lanczos"]
        }
        let tenBit = v.bitDepth > 8
        switch profile.encoder {
        case .hevcVideoToolbox:
            args += ["-c:v", "hevc_videotoolbox", "-q:v", "\(profile.quality.videoToolboxQuality)"]
            args += tenBit ? ["-profile:v", "main10", "-pix_fmt", "p010le"] : ["-profile:v", "main", "-pix_fmt", "nv12"]
        case .hevcX265:
            args += ["-c:v", "libx265", "-preset", profile.speed.x265Preset, "-crf", "\(profile.quality.x265CRF)",
                     "-pix_fmt", tenBit ? "yuv420p10le" : "yuv420p", "-x265-params", "log-level=error"]
        case .av1SVT:
            // AV1 toujours en 10 bits : meilleure compression des dégradés, coût négligeable.
            args += ["-c:v", "libsvtav1", "-preset", "\(profile.speed.svtPreset)", "-crf", "\(profile.quality.svtCRF)",
                     "-pix_fmt", "yuv420p10le", "-svtav1-params", "tune=0"]
        }
        if profile.container == .mp4, profile.encoder != .av1SVT {
            args += ["-tag:v", "hvc1"] // indispensable pour que QuickTime et iOS lisent le HEVC
        }

        // Audio, piste par piste
        for (i, track) in info.audio.enumerated() {
            switch Self.audioAction(for: track, profile: profile) {
            case .copy:
                args += ["-c:a:\(i)", "copy"]
            case .aac(let bitrate):
                args += ["-c:a:\(i)", "aac", "-b:a:\(i)", "\(Int(bitrate / 1000))k"]
            }
        }

        // Sous-titres
        for (i, track) in keptSubtitles.enumerated() {
            if profile.container == .mp4 {
                args += ["-c:s:\(i)", "mov_text"]
            } else {
                args += ["-c:s:\(i)", track.codec == "mov_text" ? "srt" : "copy"]
            }
        }

        args += ["-max_muxing_queue_size", "4096"]
        if profile.container == .mp4 { args += ["-movflags", "+faststart"] }
        args += ["-f", profile.container.ffmpegFormat, output.path]
        return args
    }
}
