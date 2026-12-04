import AppKit
import Observation
import QuickLookThumbnailing
import UniformTypeIdentifiers
import UserNotifications

/// Bilan affiché à la fin d'un batch.
struct BatchSummary: Equatable {
    var converted: Int
    var skipped: Int
    var failed: Int
    var savedBytes: Int64
    var elapsed: TimeInterval
    var stopped: Bool
}

/// État de l'application : liste des vidéos, réglages, file de conversion.
@Observable
final class AppModel {
    // MARK: Liste
    var items: [VideoItem] = []
    private(set) var isCollecting = false
    private(set) var probesInFlight = 0
    var isScanning: Bool { isCollecting || probesInFlight > 0 }
    var detailItem: VideoItem?

    // MARK: Réglages (conservés entre les lancements)
    var profile: EncodingProfile { didSet { save(profile, key: Keys.profile) } }
    var output: OutputOptions { didSet { save(output, key: Keys.output) } }
    var customProfiles: [NamedProfile] { didSet { save(customProfiles, key: Keys.customProfiles) } }
    /// Gain minimal estimé (en %, 0 à 100) pour qu'une vidéo soit convertie ; en dessous, elle est ignorée.
    var gainThreshold: Double {
        didSet { UserDefaults.standard.set(gainThreshold, forKey: Keys.gainThreshold) }
    }
    var toolsDirectory: String? {
        didSet { UserDefaults.standard.set(toolsDirectory, forKey: Keys.toolsDirectory); locateTools() }
    }

    private(set) var ffmpegURL: URL?
    private(set) var ffprobeURL: URL?
    private(set) var ffmpegVersion: String?

    /// Rapport réel / estimé observé sur les fichiers déjà convertis, par encodeur et qualité.
    private var calibration: [String: (ratioLogSum: Double, count: Int)] = [:]

    // MARK: Batch
    private(set) var isRunning = false
    private(set) var isPaused = false
    private(set) var currentItem: VideoItem?
    private(set) var batchStartedAt: Date?
    private(set) var batchPausedTime: TimeInterval = 0
    private(set) var pauseStartedAt: Date?
    /// Travail achevé dans ce batch, en secondes de vidéo × mégapixels de sortie.
    private(set) var completedWork: Double = 0
    private(set) var batchSavedBytes: Int64 = 0
    private(set) var batchConverted = 0
    private(set) var batchSkipped = 0
    private(set) var batchFailed = 0
    var lastSummary: BatchSummary?

    private var currentJob: FFmpegProcess?
    private var currentTempURL: URL?
    private var stopRequested = false
    private var skipRequested = false
    private var activity: NSObjectProtocol?

    private enum Keys {
        static let profile = "encodingProfile"
        static let output = "outputOptions"
        static let customProfiles = "customProfiles"
        static let toolsDirectory = "toolsDirectory"
        static let gainThreshold = "gainThreshold"
    }

    init() {
        let defaults = UserDefaults.standard
        profile = Self.load(EncodingProfile.self, key: Keys.profile) ?? NamedProfile.builtIns[1].profile
        output = Self.load(OutputOptions.self, key: Keys.output) ?? OutputOptions()
        customProfiles = Self.load([NamedProfile].self, key: Keys.customProfiles) ?? []
        toolsDirectory = defaults.string(forKey: Keys.toolsDirectory)
        gainThreshold = defaults.object(forKey: Keys.gainThreshold) as? Double ?? 20
        locateTools()
    }

    // MARK: - Outils

    func locateTools() {
        ffmpegURL = FFTools.locate("ffmpeg", preferredDirectory: toolsDirectory)
        ffprobeURL = FFTools.locate("ffprobe", preferredDirectory: toolsDirectory)
        ffmpegVersion = nil
        if let ffmpegURL {
            Task { ffmpegVersion = await FFTools.version(of: ffmpegURL) }
        }
    }

    var toolsAvailable: Bool { ffmpegURL != nil && ffprobeURL != nil }

    // MARK: - Ajout de fichiers

    nonisolated static let videoExtensions: Set<String> = [
        "mp4", "m4v", "mov", "mkv", "avi", "wmv", "flv", "webm", "ts", "m2ts", "mts", "mpg", "mpeg", "vob",
        "3gp", "3g2", "ogv", "divx", "xvid", "asf", "rm", "rmvb", "f4v", "mxf", "dv",
    ]

    /// Ajoute des fichiers et dossiers (parcourus récursivement), puis les analyse avec ffprobe.
    func add(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        isCollecting = true
        Task {
            let found = await Self.collectVideos(in: urls)
            isCollecting = false
            let known = Set(items.map { $0.url.standardizedFileURL.path })
            var newItems: [VideoItem] = []
            var seen = known
            for (url, root) in found where seen.insert(url.standardizedFileURL.path).inserted {
                let item = VideoItem(url: url, root: root)
                flagAlreadyCompressed(item)
                newItems.append(item)
            }
            items.append(contentsOf: newItems)
            await probe(newItems)
        }
    }

    /// Les sorties « _c » et les originaux qui en ont déjà une ne sont pas cochés par défaut.
    private func flagAlreadyCompressed(_ item: VideoItem) {
        let base = item.url.deletingPathExtension().lastPathComponent
        if base.hasSuffix("_c") {
            item.isChecked = false
            item.note = "Déjà compressée par Compresso"
            return
        }
        let dir = item.url.deletingLastPathComponent()
        for ext in ContainerFormat.allCases.map(\.fileExtension) {
            if FileManager.default.fileExists(atPath: dir.appending(path: "\(base)_c.\(ext)").path) {
                item.isChecked = false
                item.note = "Une version _c existe déjà"
                return
            }
        }
    }

    @concurrent
    private static func collectVideos(in urls: [URL]) async -> [(URL, URL?)] {
        var result: [(URL, URL?)] = []
        let fm = FileManager.default
        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if !isDir.boolValue {
                if isVideo(url) { result.append((url, nil)) }
                continue
            }
            var inFolder = videos(inFolder: url)
            inFolder.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            result += inFolder.map { ($0, url) }
        }
        return result
    }

    /// Parcours récursif d'un dossier (fichiers cachés et paquets ignorés).
    nonisolated private static func videos(inFolder folder: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var found: [URL] = []
        for case let file as URL in enumerator {
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true, isVideo(file) else { continue }
            found.append(file)
        }
        return found
    }

    nonisolated private static func isVideo(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if videoExtensions.contains(ext) { return true }
        if let type = UTType(filenameExtension: ext) { return type.conforms(to: .movie) && !type.conforms(to: .audio) }
        return false
    }

    /// Analyse ffprobe, six fichiers à la fois.
    private func probe(_ newItems: [VideoItem]) async {
        guard let ffprobe = ffprobeURL else {
            for item in newItems {
                item.isProbing = false
                item.probeError = "ffprobe introuvable"
                item.isChecked = false
            }
            return
        }
        probesInFlight += newItems.count
        let urls = newItems.map(\.url)
        await withTaskGroup(of: (Int, Result<VideoInfo, Error>).self) { group in
            var next = 0
            func addNext() {
                guard next < urls.count else { return }
                let index = next, url = urls[index], item = newItems[index]
                next += 1
                group.addTask {
                    do {
                        try await FFTools.ensureLocal(url) { await MainActor.run { item.isDownloading = true } }
                        await MainActor.run { item.isDownloading = false }
                        return (index, .success(try await FFTools.probe(url, ffprobe: ffprobe)))
                    } catch {
                        await MainActor.run { item.isDownloading = false }
                        return (index, .failure(error))
                    }
                }
            }
            for _ in 0..<6 { addNext() }
            while let (index, result) = await group.next() {
                let item = newItems[index]
                item.isProbing = false
                probesInFlight -= 1
                switch result {
                case .success(let info):
                    item.info = info
                    item.originalSize = nil
                case .failure(let error):
                    item.probeError = error.localizedDescription
                    item.isChecked = false
                }
                addNext()
            }
        }
    }

    func loadThumbnail(for item: VideoItem) {
        guard !item.thumbnailRequested else { return }
        item.thumbnailRequested = true
        let url = item.url
        Task {
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 96, height: 54), scale: 2,
                                                       representationTypes: .thumbnail)
            if let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) {
                item.thumbnail = rep.nsImage
                return
            }
            // Quick Look ne sait pas illustrer MKV, AVI… : ffmpeg extrait une image.
            while item.isProbing { try? await Task.sleep(for: .milliseconds(300)) }
            guard let ffmpeg = ffmpegURL, let info = item.info else { return }
            item.thumbnail = await FFTools.thumbnail(of: url, duration: info.duration, ffmpeg: ffmpeg)
        }
    }

    // MARK: - Sélection et liste

    var checkableItems: [VideoItem] { items.filter { $0.info != nil && !$0.status.isFinished && $0.status != .converting } }

    func setChecked(_ checked: Bool, for targets: [VideoItem]? = nil) {
        for item in targets ?? items where item.info != nil && item.status != .converting {
            item.isChecked = checked
        }
    }

    func remove(_ targets: [VideoItem]) {
        let ids = Set(targets.filter { $0.status != .converting }.map(\.id))
        items.removeAll { ids.contains($0.id) }
    }

    func removeFinished() {
        items.removeAll { $0.status.isFinished }
    }

    func clear() {
        items.removeAll { $0.status != .converting }
    }

    /// Remet en attente des vidéos terminées, échouées ou annulées pour pouvoir les reconvertir.
    func reset(_ targets: [VideoItem]) {
        for item in targets where item.status != .converting {
            if case .done = item.status, output.mode == .replace {
                // L'original a été remplacé : la source devient le fichier produit.
                item.originalSize = nil
                if let url = item.outputURL { item.url = url }
                reprobe(item)
            }
            item.status = .pending
            item.progress = 0
            item.resultSize = nil
            item.outputURL = nil
            item.isChecked = item.info != nil
        }
    }

    private func reprobe(_ item: VideoItem) {
        item.isProbing = true
        item.info = nil
        Task { await probe([item]) }
    }

    // MARK: - Estimation

    func plan(for item: VideoItem) -> ConversionPlan? {
        item.info.map { ConversionPlan(info: $0, profile: profile) }
    }

    /// Taille estimée après conversion, corrigée par les résultats déjà obtenus avec les mêmes réglages.
    func estimatedSize(for item: VideoItem) -> Int64? {
        guard let plan = plan(for: item) else { return nil }
        return Int64(Double(plan.estimatedSize) * calibrationFactor)
    }

    /// Vrai si le gain estimé (nul ou négatif compris) est inférieur au seuil : la vidéo n'est pas convertie.
    /// Calculé à la volée, donc le slider met la liste à jour en direct sans toucher aux cases cochées.
    func isBelowThreshold(_ item: VideoItem) -> Bool {
        guard item.status == .pending, let info = item.info, info.size > 0,
              let estimate = estimatedSize(for: item) else { return false }
        let gainPercent = (1 - Double(estimate) / Double(info.size)) * 100
        // « Aucun gain » (≤ 3 %, comme dans la colonne d'estimation) est toujours ignoré, même à 0 %.
        return gainPercent <= 3 || gainPercent < gainThreshold
    }

    /// Vidéo cochée, en attente et dont le gain atteint le seuil.
    func isQueued(_ item: VideoItem) -> Bool {
        item.isChecked && item.status == .pending && item.info != nil && !isBelowThreshold(item)
    }

    var calibrationFactor: Double {
        guard let entry = calibration[profile.calibrationKey], entry.count > 0 else { return 1 }
        return min(max(exp(entry.ratioLogSum / Double(entry.count)), 0.3), 3)
    }

    var calibrationSampleCount: Int { calibration[profile.calibrationKey]?.count ?? 0 }

    private func calibrate(plan: ConversionPlan, actual: Int64) {
        guard plan.estimatedSize > 0, actual > 0, plan.info.duration > 10 else { return }
        var entry = calibration[plan.profile.calibrationKey] ?? (0, 0)
        entry.ratioLogSum += log(Double(actual) / Double(plan.estimatedSize))
        entry.count += 1
        calibration[plan.profile.calibrationKey] = entry
    }

    struct Totals {
        var count = 0
        var originalSize: Int64 = 0
        var estimatedSize: Int64 = 0
        var duration: Double = 0
        var gain: Int64 { originalSize - estimatedSize }
        var gainRatio: Double { originalSize > 0 ? Double(gain) / Double(originalSize) : 0 }
    }

    /// Vidéos cochées restant à convertir. Une vidéo sans gain probable compte pour sa taille d'origine
    /// quand l'original est conservé dans ce cas.
    var pendingTotals: Totals {
        var totals = Totals()
        for item in items where isQueued(item) {
            guard let info = item.info, let estimate = estimatedSize(for: item) else { continue }
            totals.count += 1
            totals.originalSize += info.size
            totals.estimatedSize += output.keepOriginalIfLarger ? min(estimate, info.size) : estimate
            totals.duration += info.duration
        }
        return totals
    }

    // MARK: - Profils

    var allProfiles: [NamedProfile] { NamedProfile.builtIns + customProfiles }

    var matchingProfile: NamedProfile? { allProfiles.first { $0.profile == profile } }

    func saveCurrentProfile(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        if let index = customProfiles.firstIndex(where: { $0.name == trimmed }) {
            customProfiles[index].profile = profile
        } else {
            customProfiles.append(NamedProfile(id: UUID().uuidString, name: trimmed, symbol: "slider.horizontal.3",
                                               profile: profile, isBuiltIn: false))
        }
    }

    func deleteProfile(_ named: NamedProfile) {
        customProfiles.removeAll { $0.id == named.id }
    }

    // MARK: - Batch

    var canStart: Bool { !isRunning && toolsAvailable && pendingTotals.count > 0 }

    func startBatch() {
        guard canStart else { return }
        isRunning = true
        isPaused = false
        stopRequested = false
        lastSummary = nil
        batchStartedAt = .now
        batchPausedTime = 0
        completedWork = 0
        batchSavedBytes = 0
        batchConverted = 0
        batchSkipped = 0
        batchFailed = 0
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                         reason: "Compression vidéo")
        if Bundle.main.bundleIdentifier != nil {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }

        Task {
            // La file est relue à chaque fichier : on peut cocher, décocher ou ajouter des vidéos en cours de route.
            while !stopRequested {
                while isPaused && !stopRequested { try? await Task.sleep(for: .milliseconds(250)) }
                guard !stopRequested, let next = items.first(where: { isQueued($0) })
                else { break }
                await convert(next)
            }
            finishBatch()
        }
    }

    func togglePause() {
        guard isRunning else { return }
        if isPaused {
            if let start = pauseStartedAt {
                let paused = Date.now.timeIntervalSince(start)
                batchPausedTime += paused
                currentItem?.pausedTime += paused
            }
            pauseStartedAt = nil
            isPaused = false
            currentJob?.resume()
        } else {
            currentJob?.suspend()
            pauseStartedAt = .now
            isPaused = true
        }
        updateDockBadge()
    }

    /// Abandonne le fichier en cours et passe au suivant.
    func skipCurrent() {
        guard isRunning, currentJob != nil else { return }
        skipRequested = true
        currentJob?.terminate()
    }

    func stopBatch() {
        guard isRunning else { return }
        stopRequested = true
        if isPaused { togglePause() }
        currentJob?.terminate()
    }

    /// Appelé quand l'app quitte : arrête ffmpeg et supprime le fichier temporaire.
    func abortForQuit() {
        stopRequested = true
        currentJob?.terminateAndWait()
        if let temp = currentTempURL { try? FileManager.default.removeItem(at: temp) }
    }

    /// Temps actif (hors pauses) depuis le début du batch.
    func batchElapsed(at now: Date) -> TimeInterval {
        guard let start = batchStartedAt else { return 0 }
        let pausedNow = pauseStartedAt.map { now.timeIntervalSince($0) } ?? 0
        return max(0, now.timeIntervalSince(start) - batchPausedTime - pausedNow)
    }

    func itemElapsed(_ item: VideoItem, at now: Date) -> TimeInterval {
        guard let start = item.startedAt else { return 0 }
        let end = item.finishedAt ?? now
        let pausedNow = (item === currentItem ? pauseStartedAt.map { now.timeIntervalSince($0) } : nil) ?? 0
        return max(0, end.timeIntervalSince(start) - item.pausedTime - pausedNow)
    }

    /// Temps restant du fichier en cours, d'après la vitesse instantanée de ffmpeg.
    func currentRemaining() -> TimeInterval? {
        guard let item = currentItem, let info = item.info, item.speed > 0.01 else { return nil }
        return info.duration * (1 - item.progress) / item.speed
    }

    /// Le travail d'un fichier est sa durée × ses mégapixels de sortie : une vidéo 4K pèse quatre fois une 1080p.
    private func work(of item: VideoItem) -> Double {
        guard let plan = plan(for: item) else { return 0 }
        return plan.info.duration * Double(plan.outputPixels) / 1_000_000
    }

    var remainingWork: Double {
        var total = items.filter { $0.isChecked && $0.status == .pending && $0.info != nil }.reduce(0) { $0 + work(of: $1) }
        if let current = currentItem { total += work(of: current) * (1 - current.progress) }
        return total
    }

    var currentDoneWork: Double {
        currentItem.map { work(of: $0) * $0.progress } ?? 0
    }

    /// Avancement global du batch (0…1).
    var batchProgress: Double {
        let done = completedWork + currentDoneWork
        let total = done + remainingWork
        return total > 0 ? done / total : 0
    }

    /// Temps restant estimé pour tout le batch.
    func batchRemaining(at now: Date) -> TimeInterval? {
        let elapsed = batchElapsed(at: now)
        let done = completedWork + currentDoneWork
        var rate: Double?
        if done > 0, elapsed > 15 {
            rate = done / elapsed
        } else if let current = currentItem, current.speed > 0.01, let plan = plan(for: current) {
            // Début du batch : vitesse instantanée du premier fichier.
            rate = current.speed * Double(plan.outputPixels) / 1_000_000
        }
        guard let rate, rate > 0 else { return nil }
        return remainingWork / rate
    }

    private func convert(_ item: VideoItem) async {
        guard let info = item.info, let ffmpeg = ffmpegURL else { return }
        let plan = ConversionPlan(info: info, profile: profile)
        let options = output
        let source = item.url
        let fm = FileManager.default

        guard fm.fileExists(atPath: source.path) else {
            item.status = .failed("Fichier introuvable")
            batchFailed += 1
            return
        }

        let dir = source.deletingLastPathComponent()
        let base = source.deletingPathExtension().lastPathComponent
        let ext = profile.container.fileExtension
        let suffixed = dir.appending(path: "\(base)_c.\(ext)")
        var destination = suffixed
        if options.mode == .replace {
            destination = dir.appending(path: "\(base).\(ext)")
            // pipo.m4v → pipo.mp4 alors qu'un autre pipo.mp4 existe : on ne l'écrase pas.
            if destination.standardizedFileURL != source.standardizedFileURL, fm.fileExists(atPath: destination.path) {
                destination = suffixed
            }
        }
        let temp = dir.appending(path: ".\(base).compresso-\(UUID().uuidString.prefix(8)).\(ext)")

        item.status = .converting
        item.progress = 0
        item.fps = 0
        item.speed = 0
        item.cpuUsage = 0
        item.currentSize = 0
        item.startedAt = .now
        item.finishedAt = nil
        item.pausedTime = 0
        item.originalSize = info.size
        currentItem = item
        skipRequested = false

        let job = FFmpegProcess()
        currentJob = job
        currentTempURL = temp
        let progressTask = Task {
            for await p in job.progress {
                // ffmpeg peut publier un temps légèrement en recul (tampons du multiplexeur) : la barre ne recule pas.
                let fraction = info.duration > 0 ? min(max(p.outTime / info.duration, 0), 1) : 0
                item.progress = max(item.progress, fraction)
                item.fps = p.fps
                item.speed = p.speed
                item.currentSize = p.totalSize
                updateDockBadge()
            }
        }

        // Charge CPU : temps CPU consommé par ffmpeg entre deux relevés, divisé par le temps écoulé.
        let cpuTask = Task {
            var last: (cpu: TimeInterval, date: Date)?
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let cpu = job.cpuTime else { continue }
                let now = Date.now
                if let last, now > last.date {
                    item.cpuUsage = max(0, (cpu - last.cpu) / now.timeIntervalSince(last.date))
                }
                last = (cpu, now)
            }
        }

        var status: Int32 = -1
        var launchError: String?
        do {
            status = try await job.run(executable: ffmpeg, arguments: plan.arguments(input: source, output: temp))
        } catch {
            launchError = error.localizedDescription
        }
        cpuTask.cancel()
        await progressTask.value
        item.cpuUsage = 0
        currentJob = nil
        currentTempURL = nil
        item.finishedAt = .now
        defer {
            currentItem = nil
            completedWork += work(of: item)
        }

        if stopRequested || skipRequested {
            try? fm.removeItem(at: temp)
            item.status = .cancelled
            item.progress = 0
            return
        }
        guard launchError == nil, status == 0 else {
            try? fm.removeItem(at: temp)
            let tail = job.errorTail
            item.status = .failed(launchError ?? (tail.isEmpty ? "ffmpeg a échoué (code \(status))" : tail))
            batchFailed += 1
            return
        }

        let newSize = (try? fm.attributesOfItem(atPath: temp.path)[.size] as? Int64) ?? 0
        calibrate(plan: plan, actual: newSize)
        item.progress = 1
        if options.keepOriginalIfLarger, newSize >= info.size {
            try? fm.removeItem(at: temp)
            item.status = .skipped("Pas de gain (\(Fmt.bytes(newSize))) : original conservé")
            item.resultSize = newSize
            batchSkipped += 1
            return
        }

        do {
            if options.preserveDates, let attrs = try? fm.attributesOfItem(atPath: source.path) {
                var dates: [FileAttributeKey: Any] = [:]
                dates[.creationDate] = attrs[.creationDate]
                dates[.modificationDate] = attrs[.modificationDate]
                try? fm.setAttributes(dates, ofItemAtPath: temp.path)
            }
            if options.mode == .replace {
                try fm.trashItem(at: source, resultingItemURL: nil)
            }
            if fm.fileExists(atPath: destination.path) {
                // Seule une ancienne sortie « _c » peut se trouver là : elle est remplacée.
                try fm.removeItem(at: destination)
            }
            try fm.moveItem(at: temp, to: destination)
            // Le fichier temporaire « .nom… » reçoit le drapeau caché (UF_HIDDEN), qui survit au renommage :
            // sans ce nettoyage, la vidéo apparaît grisée dans le Finder et n'est pas synchronisée par iCloud Drive.
            var visible = URLResourceValues()
            visible.isHidden = false
            var finalURL = destination
            try? finalURL.setResourceValues(visible)
        } catch {
            try? fm.removeItem(at: temp)
            item.status = .failed("Écriture impossible : \(error.localizedDescription)")
            batchFailed += 1
            return
        }

        item.outputURL = destination
        item.resultSize = newSize
        if options.mode == .replace { item.url = destination }
        item.status = .done
        batchConverted += 1
        batchSavedBytes += info.size - newSize
    }

    private func finishBatch() {
        let summary = BatchSummary(converted: batchConverted, skipped: batchSkipped, failed: batchFailed,
                                   savedBytes: batchSavedBytes, elapsed: batchElapsed(at: .now), stopped: stopRequested)
        isRunning = false
        isPaused = false
        pauseStartedAt = nil
        currentItem = nil
        lastSummary = summary
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        NSApp.dockTile.badgeLabel = nil
        notify(summary)
    }

    private func notify(_ summary: BatchSummary) {
        NSApp.requestUserAttention(.informationalRequest)
        guard !NSApp.isActive, Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = summary.stopped ? "Compression interrompue" : "Compression terminée"
        var body = "\(summary.converted) vidéo(s) compressée(s), \(Fmt.bytes(max(summary.savedBytes, 0))) gagnés"
        if summary.failed > 0 { body += ", \(summary.failed) échec(s)" }
        content.body = body + "."
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    private func updateDockBadge() {
        guard isRunning else { return }
        NSApp.dockTile.badgeLabel = isPaused ? "❚❚" : "\(Int(batchProgress * 100)) %"
    }

    #if DEBUG
    /// Aperçus SwiftUI : simule un batch en cours sur une vidéo.
    func simulateRunning(_ item: VideoItem) {
        isRunning = true
        batchStartedAt = .now.addingTimeInterval(-754)
        batchConverted = 2
        batchSavedBytes = 3_200_000_000
        completedWork = 2_000
        item.status = .converting
        item.startedAt = .now.addingTimeInterval(-312)
        item.progress = 0.42
        item.speed = 1.84
        item.fps = 46
        item.cpuUsage = 7.6
        item.currentSize = 268_000_000
        currentItem = item
    }
    #endif

    // MARK: - Actions Finder

    func open(_ urls: [URL]) {
        for url in urls { NSWorkspace.shared.open(url) }
    }

    func openWithQuickTime(_ urls: [URL]) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.QuickTimePlayerX") else { return }
        NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    func reveal(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    func copyPaths(_ urls: [URL]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urls.map(\.path).joined(separator: "\n"), forType: .string)
    }

    /// Mode suffixe : après vérification du résultat, l'original peut être mis à la corbeille.
    func trashOriginals(_ targets: [VideoItem]) {
        for item in targets where item.status == .done {
            guard let output = item.outputURL, output != item.url,
                  FileManager.default.fileExists(atPath: item.url.path) else { continue }
            if (try? FileManager.default.trashItem(at: item.url, resultingItemURL: nil)) != nil {
                item.note = "Original mis à la corbeille"
                item.url = output
            }
        }
    }

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Ajouter"
        panel.message = "Choisissez des vidéos ou des dossiers (parcourus avec leurs sous-dossiers)."
        if panel.runModal() == .OK { add(panel.urls) }
    }

    func chooseToolsDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "Utiliser"
        panel.message = "Choisissez le dossier qui contient ffmpeg et ffprobe."
        if panel.runModal() == .OK { toolsDirectory = panel.url?.path }
    }

    // MARK: - Persistance

    private func save(_ value: some Encodable, key: String) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }

    private static func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}
