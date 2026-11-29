#if DEBUG
import SwiftUI

/// Données fictives pour les aperçus SwiftUI.
extension AppModel {
    static var preview: AppModel {
        let model = AppModel()
        let root = URL(fileURLWithPath: "/Users/demo/Films")
        let samples: [(String, String, Int64, Double, Int, Int, Double, String)] = [
            ("Vacances Italie 2027.mov", "", 18_400_000_000, 1_820, 3840, 2160, 80_000_000, "h264"),
            ("episode 01.mkv", "Série/Saison 1", 2_300_000_000, 2_640, 1920, 1080, 6_500_000, "h264"),
            ("episode 02.mkv", "Série/Saison 1", 2_250_000_000, 2_610, 1920, 1080, 6_400_000, "h264"),
            ("Concert.avi", "Divers", 1_400_000_000, 3_900, 720, 576, 2_600_000, "mpeg4"),
            ("Drone_4K_HDR.mp4", "Divers", 9_800_000_000, 640, 3840, 2160, 120_000_000, "hevc"),
        ]
        for (i, s) in samples.enumerated() {
            let url = root.appending(path: s.1).appending(path: s.0)
            let item = VideoItem(url: url, root: root)
            item.isProbing = false
            item.info = VideoInfo(
                duration: s.3, size: s.2, containerName: "mov,mp4", overallBitRate: s.6 + 256_000,
                video: VideoStreamInfo(index: 0, codec: s.7, profile: "High", codedWidth: s.4, codedHeight: s.5, rotation: 0,
                                       fps: i == 4 ? 59.94 : 25, pixelFormat: i == 4 ? "yuv420p10le" : "yuv420p",
                                       bitDepth: i == 4 ? 10 : 8, bitRate: s.6, colorTransfer: i == 4 ? "smpte2084" : nil,
                                       colorPrimaries: nil, hasDolbyVision: false),
                audio: [AudioStreamInfo(index: 1, codec: i == 1 ? "dts" : "aac", channels: i == 1 ? 6 : 2, channelLayout: nil,
                                        language: "fre", title: nil, bitRate: 256_000)],
                subtitles: i == 1 ? [SubtitleStreamInfo(index: 2, codec: "hdmv_pgs_subtitle", language: "fre", title: nil)] : [],
                hasAttachments: false, chapterCount: 0)
            if i == 3 { item.isChecked = false; item.note = "Une version _c existe déjà" }
            model.items.append(item)
        }
        return model
    }
}

#Preview("Liste") {
    ContentView()
        .environment(AppModel.preview)
        .frame(width: 1_300, height: 640)
}

#Preview("Batch en cours") {
    let model = AppModel.preview
    model.simulateRunning(model.items[1])
    return ContentView()
        .environment(model)
        .frame(width: 1_300, height: 640)
}

#Preview("Vide") {
    ContentView()
        .environment(AppModel())
        .frame(width: 1_000, height: 600)
}
#endif
