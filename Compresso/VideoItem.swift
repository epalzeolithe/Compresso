import AppKit
import Observation

enum ItemStatus: Equatable {
    case pending
    case converting
    case done
    /// Conversion menée à terme mais résultat écarté (pas de gain), ou fichier ignoré.
    case skipped(String)
    case failed(String)
    case cancelled

    var isFinished: Bool {
        switch self {
        case .done, .skipped: true
        default: false
        }
    }
}

/// Une vidéo de la liste : fichier, description ffprobe, état et avancement de sa conversion.
@Observable
final class VideoItem: Identifiable {
    let id = UUID()
    var url: URL
    /// Dossier déposé dont la vidéo provient (pour afficher un chemin relatif).
    let root: URL?
    var isChecked = true
    var info: VideoInfo?
    var probeError: String?
    var isProbing = true
    /// Fichier iCloud en cours de téléchargement avant son analyse.
    var isDownloading = false
    /// Remarque affichée sous le nom (ex. « Déjà compressée »).
    var note: String?
    var thumbnail: NSImage?
    var thumbnailRequested = false

    var status: ItemStatus = .pending
    var progress: Double = 0
    var fps: Double = 0
    var speed: Double = 0
    /// Charge CPU de ffmpeg, en cœurs occupés (2,5 = 250 % dans le Moniteur d'activité).
    var cpuUsage: Double = 0
    var currentSize: Int64 = 0
    var startedAt: Date?
    var finishedAt: Date?
    /// Temps passé en pause pendant la conversion de ce fichier.
    var pausedTime: TimeInterval = 0
    var outputURL: URL?
    var resultSize: Int64?
    /// Taille du fichier source au moment de sa conversion (l'original peut être remplacé ensuite).
    var originalSize: Int64?

    init(url: URL, root: URL?) {
        self.url = url
        self.root = root
    }

    var name: String { url.lastPathComponent }

    /// Dossier relatif au dossier déposé (« Saison 1/Bonus »), ou dossier parent pour un fichier isolé.
    var folderLabel: String {
        let parent = url.deletingLastPathComponent()
        if let root {
            let rootPath = root.standardizedFileURL.path
            let parentPath = parent.standardizedFileURL.path
            if parentPath == rootPath { return root.lastPathComponent }
            if parentPath.hasPrefix(rootPath + "/") {
                return root.lastPathComponent + "/" + parentPath.dropFirst(rootPath.count + 1)
            }
        }
        return parent.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    var canConvert: Bool { info != nil && status != .converting }

    var sourceSize: Int64 { originalSize ?? info?.size ?? 0 }

    // Clés de tri du tableau.
    var sortName: String { name.lowercased() }
    var sortFolder: String { folderLabel.lowercased() }
    var sortSize: Int64 { sourceSize }
    var sortDuration: Double { info?.duration ?? 0 }
    var sortPixels: Int { info?.video.pixels ?? 0 }
    var sortBitrate: Double { info?.video.bitRate ?? 0 }
    var sortChecked: Int { isChecked ? 0 : 1 }
    var sortStatus: Int {
        switch status {
        case .converting: 0
        case .pending: 1
        case .done: 2
        case .skipped: 3
        case .cancelled: 4
        case .failed: 5
        }
    }
}
