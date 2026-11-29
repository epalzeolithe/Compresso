import Foundation

/// Description d'un fichier vidéo, issue de ffprobe.
nonisolated struct VideoInfo: Sendable, Hashable {
    var duration: Double
    var size: Int64
    var containerName: String
    var overallBitRate: Double
    var video: VideoStreamInfo
    var audio: [AudioStreamInfo]
    var subtitles: [SubtitleStreamInfo]
    var hasAttachments: Bool
    var chapterCount: Int
}

nonisolated struct VideoStreamInfo: Sendable, Hashable {
    var index: Int
    var codec: String
    var profile: String?
    var codedWidth: Int
    var codedHeight: Int
    /// Rotation demandée par les métadonnées (vidéos de téléphone) : 0, 90, 180 ou 270.
    var rotation: Int
    var fps: Double
    var pixelFormat: String?
    var bitDepth: Int
    /// Débit vidéo seul ; estimé à partir du débit global si le conteneur ne le donne pas.
    var bitRate: Double?
    var colorTransfer: String?
    var colorPrimaries: String?
    var hasDolbyVision: Bool

    /// Dimensions affichées (rotation appliquée).
    var width: Int { rotation % 180 == 0 ? codedWidth : codedHeight }
    var height: Int { rotation % 180 == 0 ? codedHeight : codedWidth }
    var pixels: Int { codedWidth * codedHeight }
    var isHDR: Bool { ["smpte2084", "arib-std-b67"].contains(colorTransfer ?? "") || hasDolbyVision }

    /// « 4K », « 1080p »… d'après le plus grand côté, pour tolérer les formats cinémascope.
    var resolutionLabel: String { Self.label(width: width, height: height) }

    static func label(width: Int, height: Int) -> String {
        let long = max(width, height), short = min(width, height)
        switch (long, short) {
        case (3800..., _), (_, 2000...): return "4K"
        case (2500..., _), (_, 1400...): return "1440p"
        case (1900..., _), (_, 1000...): return "1080p"
        case (1250..., _), (_, 700...): return "720p"
        default: return "SD"
        }
    }

    var codecLabel: String { CodecNames.label(codec) }
}

nonisolated struct AudioStreamInfo: Sendable, Hashable {
    var index: Int
    var codec: String
    var channels: Int
    var channelLayout: String?
    var language: String?
    var title: String?
    var bitRate: Double?

    var channelsLabel: String {
        switch channels {
        case 1: "mono"
        case 2: "stéréo"
        case 6: "5.1"
        case 8: "7.1"
        default: "\(channels) can."
        }
    }
}

nonisolated struct SubtitleStreamInfo: Sendable, Hashable {
    var index: Int
    var codec: String
    var language: String?
    var title: String?

    /// Sous-titres texte : convertibles en mov_text pour le MP4. Les sous-titres image (PGS, VobSub) ne le sont pas.
    var isText: Bool { ["subrip", "srt", "ass", "ssa", "mov_text", "webvtt", "text"].contains(codec) }
}

nonisolated enum CodecNames {
    static func label(_ codec: String) -> String {
        switch codec {
        case "hevc": "HEVC"
        case "h264": "H.264"
        case "av1": "AV1"
        case "vp9": "VP9"
        case "vp8": "VP8"
        case "mpeg4": "MPEG-4"
        case "msmpeg4v3", "msmpeg4v2": "DivX 3"
        case "mpeg2video": "MPEG-2"
        case "mpeg1video": "MPEG-1"
        case "wmv1", "wmv2", "wmv3": "WMV"
        case "vc1": "VC-1"
        case "prores": "ProRes"
        case "mjpeg": "MJPEG"
        case "aac": "AAC"
        case "ac3": "AC-3"
        case "eac3": "E-AC-3"
        case "dts": "DTS"
        case "truehd": "TrueHD"
        case "mp3": "MP3"
        case "opus": "Opus"
        case "flac": "FLAC"
        case "vorbis": "Vorbis"
        case let c where c.hasPrefix("pcm_"): "PCM"
        default: codec.uppercased()
        }
    }
}

// MARK: - Lecture de la sortie JSON de ffprobe

nonisolated enum ProbeError: LocalizedError {
    case toolMissing
    case unreadable(String)
    case noVideoStream

    var errorDescription: String? {
        switch self {
        case .toolMissing: "ffprobe introuvable"
        case .unreadable(let message): message.isEmpty ? "Fichier illisible" : message
        case .noVideoStream: "Aucune piste vidéo"
        }
    }
}

nonisolated enum FFProbeParser {
    private struct Output: Decodable {
        var streams: [Stream]?
        var format: Format?
        var chapters: [Chapter]?
    }

    private struct Chapter: Decodable {}

    private struct Stream: Decodable {
        var index: Int
        var codecType: String?
        var codecName: String?
        var profile: String?
        var width: Int?
        var height: Int?
        var avgFrameRate: String?
        var rFrameRate: String?
        var pixFmt: String?
        var bitsPerRawSample: String?
        var bitRate: String?
        var channels: Int?
        var channelLayout: String?
        var colorTransfer: String?
        var colorPrimaries: String?
        var tags: [String: String]?
        var disposition: [String: Int]?
        var sideDataList: [SideData]?
    }

    private struct SideData: Decodable {
        var sideDataType: String?
        var rotation: Double?
    }

    private struct Format: Decodable {
        var formatName: String?
        var duration: String?
        var size: String?
        var bitRate: String?
        var tags: [String: String]?
    }

    static func parse(_ data: Data, fileSize: Int64) throws -> VideoInfo {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let output = try decoder.decode(Output.self, from: data)
        let streams = output.streams ?? []

        // Piste vidéo principale : la plus grande, hors pochettes (attached_pic).
        let videoStreams = streams.filter { $0.codecType == "video" && ($0.disposition?["attached_pic"] ?? 0) == 0 }
        guard let v = videoStreams.max(by: { ($0.width ?? 0) * ($0.height ?? 0) < ($1.width ?? 0) * ($1.height ?? 0) }),
              let width = v.width, let height = v.height, width > 0, height > 0 else {
            throw ProbeError.noVideoStream
        }

        let duration = Double(output.format?.duration ?? "") ?? 0
        let size = Int64(output.format?.size ?? "") ?? fileSize
        let overall = Double(output.format?.bitRate ?? "") ?? (duration > 0 ? Double(size) * 8 / duration : 0)

        let audio = streams.filter { $0.codecType == "audio" }.map { s in
            AudioStreamInfo(index: s.index, codec: s.codecName ?? "?", channels: s.channels ?? 2,
                            channelLayout: s.channelLayout, language: s.tags?["language"], title: s.tags?["title"],
                            bitRate: bitRate(of: s))
        }
        let subtitles = streams.filter { $0.codecType == "subtitle" }.map { s in
            SubtitleStreamInfo(index: s.index, codec: s.codecName ?? "?", language: s.tags?["language"], title: s.tags?["title"])
        }

        var videoBitRate = bitRate(of: v)
        if videoBitRate == nil, overall > 0 {
            // MKV sans statistiques : débit global moins l'audio (192 kb/s par piste si inconnu).
            let audioTotal = audio.reduce(0) { $0 + ($1.bitRate ?? 192_000) }
            videoBitRate = max(overall - audioTotal, overall * 0.5)
        }

        var rotation = 0
        if let r = v.sideDataList?.compactMap(\.rotation).first {
            rotation = Int(r)
        } else if let r = v.tags?["rotate"].flatMap(Double.init) {
            rotation = Int(r)
        }
        rotation = ((rotation % 360) + 360) % 360

        let pixFmt = v.pixFmt
        var depth = Int(v.bitsPerRawSample ?? "") ?? 8
        if let pixFmt {
            if pixFmt.contains("12") { depth = 12 } else if pixFmt.contains("10") { depth = 10 }
        }

        let video = VideoStreamInfo(
            index: v.index, codec: v.codecName ?? "?", profile: v.profile,
            codedWidth: width, codedHeight: height, rotation: rotation,
            fps: frameRate(v.avgFrameRate) ?? frameRate(v.rFrameRate) ?? 0,
            pixelFormat: pixFmt, bitDepth: depth, bitRate: videoBitRate,
            colorTransfer: v.colorTransfer, colorPrimaries: v.colorPrimaries,
            hasDolbyVision: v.sideDataList?.contains { ($0.sideDataType ?? "").contains("DOVI") } ?? false)

        return VideoInfo(
            duration: duration, size: size, containerName: output.format?.formatName ?? "?",
            overallBitRate: overall, video: video, audio: audio, subtitles: subtitles,
            hasAttachments: streams.contains { $0.codecType == "attachment" },
            chapterCount: output.chapters?.count ?? 0)
    }

    private static func bitRate(of s: Stream) -> Double? {
        if let b = Double(s.bitRate ?? ""), b > 0 { return b }
        // mkvmerge écrit les statistiques dans les tags « BPS » ou « BPS-eng ».
        let tag = s.tags?["BPS"] ?? s.tags?["BPS-eng"]
        if let b = Double(tag ?? ""), b > 0 { return b }
        return nil
    }

    private static func frameRate(_ text: String?) -> Double? {
        guard let text else { return nil }
        let parts = text.split(separator: "/").compactMap { Double($0) }
        guard parts.count == 2, parts[1] > 0, parts[0] > 0 else { return nil }
        let fps = parts[0] / parts[1]
        return fps < 1000 ? fps : nil
    }
}
