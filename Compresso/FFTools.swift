import Foundation
import AppKit

/// Localisation et appel des exécutables ffmpeg / ffprobe installés sur le Mac (Homebrew, MacPorts…).
nonisolated enum FFTools {
    static let searchDirectories = ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin", "/usr/bin"]

    static func locate(_ name: String, preferredDirectory: String?) -> URL? {
        let dirs = [preferredDirectory].compactMap { $0 } + searchDirectories
            + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        for dir in dirs {
            let url = URL(fileURLWithPath: dir).appending(path: name)
            if FileManager.default.isExecutableFile(atPath: url.path) { return url }
        }
        return nil
    }

    /// Exécute un outil et renvoie sa sortie standard (pour les appels courts : version, ffprobe, vignette).
    /// La fin du processus est attendue par `terminationHandler` : `waitUntilExit()` peut ne jamais revenir
    /// sur un thread du pool de Swift Concurrency.
    static func output(of executable: URL, arguments: [String]) async throws -> (status: Int32, stdout: Data, stderr: Data) {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let collected = CollectedOutput()

        return try await withCheckedThrowingContinuation { continuation in
            let group = DispatchGroup()
            // Les deux pipes sont vidés en parallèle pour qu'un tampon plein ne bloque pas le processus.
            // `readabilityHandler` plutôt qu'une lecture bloquante : avec de nombreuses vignettes en parallèle,
            // les lectures bloquantes épuisaient le pool de threads de Dispatch (limite de 64).
            for (pipe, isError) in [(out, false), (err, true)] {
                group.enter()
                pipe.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    if data.isEmpty {
                        handle.readabilityHandler = nil
                        group.leave()
                    } else {
                        collected.append(data, isError: isError)
                    }
                }
            }
            process.terminationHandler = { p in
                let status = p.terminationStatus
                group.notify(queue: .global()) {
                    continuation.resume(returning: (status, collected.stdout, collected.stderr))
                }
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                for pipe in [out, err] {
                    pipe.fileHandleForReading.readabilityHandler = nil
                    try? pipe.fileHandleForWriting.close()
                }
                continuation.resume(throwing: error)
            }
        }
    }

    static func version(of ffmpeg: URL) async -> String? {
        guard let result = try? await output(of: ffmpeg, arguments: ["-hide_banner", "-version"]),
              let line = String(data: result.stdout, encoding: .utf8)?.split(separator: "\n").first else { return nil }
        // « ffmpeg version 9.0.2 Copyright… » → « 9.0.2 »
        let parts = line.split(separator: " ")
        return parts.count > 2 ? String(parts[2]) : String(line)
    }

    /// Fichier iCloud Drive pas encore (entièrement) téléchargé ? Déclenche le téléchargement et attend qu'il soit
    /// terminé : lire un fichier partiel avec ffprobe bloquait l'analyse même une fois le téléchargement fini.
    /// `onWait` est appelé une fois, si une attente est nécessaire.
    static func ensureLocal(_ url: URL, onWait: @Sendable () async -> Void) async throws {
        func status() -> URLUbiquitousItemDownloadingStatus? {
            (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus
        }
        guard let first = status(), first != .current else { return }
        await onWait()
        // Deux déclencheurs : la demande explicite (qui échoue parfois sans rien dire) et une lecture coordonnée,
        // qui force le fournisseur de fichiers à rapatrier le contenu et ne rend la main qu'une fois le fichier local.
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        Task.detached {
            var error: NSError?
            NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &error) { _ in }
        }
        var lastRequest = ContinuousClock.now
        while let current = status(), current != .current {
            try Task.checkCancellation()
            if ContinuousClock.now - lastRequest > .seconds(10), current == .notDownloaded {
                lastRequest = .now
                try? FileManager.default.startDownloadingUbiquitousItem(at: url)
            }
            guard FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileNoSuchFile) }
            try await Task.sleep(for: .milliseconds(500))
        }
    }

    static func probe(_ url: URL, ffprobe: URL) async throws -> VideoInfo {
        let result = try await output(of: ffprobe, arguments: [
            "-v", "error", "-print_format", "json", "-show_format", "-show_streams", "-show_chapters", url.path,
        ])
        guard result.status == 0 else {
            let message = String(data: result.stderr, encoding: .utf8)?
                .split(separator: "\n").last.map(String.init) ?? ""
            // « /chemin/du/fichier: Invalid data… » → « Invalid data… »
            throw ProbeError.unreadable(message.replacingOccurrences(of: url.path + ": ", with: ""))
        }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        return try FFProbeParser.parse(result.stdout, fileSize: size)
    }

    /// Image extraite à 10 % de la vidéo (au plus à 60 s), pour les formats que Quick Look ne sait pas illustrer.
    static func thumbnail(of url: URL, duration: Double, ffmpeg: URL) async -> NSImage? {
        let time = max(0, min(duration * 0.1, 60))
        guard let result = try? await output(of: ffmpeg, arguments: [
            "-nostdin", "-hide_banner", "-loglevel", "error", "-ss", String(format: "%.2f", time), "-i", url.path,
            "-frames:v", "1", "-vf", "scale=192:-2", "-f", "image2pipe", "-c:v", "png", "-",
        ]), result.status == 0, !result.stdout.isEmpty else { return nil }
        return NSImage(data: result.stdout)
    }
}

private nonisolated final class CollectedOutput: @unchecked Sendable {
    private let lock = NSLock()
    private var out = Data()
    private var err = Data()

    var stdout: Data { lock.withLock { out } }
    var stderr: Data { lock.withLock { err } }

    func append(_ data: Data, isError: Bool) {
        lock.withLock { if isError { err.append(data) } else { out.append(data) } }
    }
}

/// Avancement publié par ffmpeg via `-progress pipe:1`.
nonisolated struct FFProgress: Sendable {
    var outTime: Double = 0
    var totalSize: Int64 = 0
    var fps: Double = 0
    var speed: Double = 0
}

/// Un encodage ffmpeg en cours : lancement, avancement, pause (SIGSTOP/SIGCONT) et arrêt.
nonisolated final class FFmpegProcess: @unchecked Sendable {
    private let process = Process()
    private let lock = NSLock()
    private var buffer = Data()
    private var snapshot = FFProgress()
    private var errorLines: [String] = []
    private var suspended = false
    private let continuation: AsyncStream<FFProgress>.Continuation
    let progress: AsyncStream<FFProgress>

    init() {
        (progress, continuation) = AsyncStream.makeStream(of: FFProgress.self, bufferingPolicy: .bufferingNewest(1))
    }

    /// Temps CPU cumulé (utilisateur + système) consommé par ffmpeg, en secondes ; nil avant le lancement.
    var cpuTime: TimeInterval? {
        let pid = process.processIdentifier
        guard pid > 0 else { return nil }
        var usage = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
        }
        guard result == 0 else { return nil }
        return Double(usage.ri_user_time + usage.ri_system_time) * Self.machTimeToSeconds
    }

    /// Les temps de rusage sont en unités mach (≠ nanosecondes sur Apple Silicon).
    private static let machTimeToSeconds: Double = {
        var timebase = mach_timebase_info()
        mach_timebase_info(&timebase)
        return Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
    }()

    /// Dernières lignes d'erreur de ffmpeg (message d'échec).
    var errorTail: String {
        lock.withLock { errorLines.suffix(3).joined(separator: "\n") }
    }

    func run(executable: URL, arguments: [String]) async throws -> Int32 {
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err

        out.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            self?.consumeProgress(data)
        }
        err.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            self?.consumeErrors(data)
        }

        defer { continuation.finish() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Int32, Error>) in
                process.terminationHandler = { p in cont.resume(returning: p.terminationStatus) }
                do {
                    try process.run()
                } catch {
                    process.terminationHandler = nil
                    cont.resume(throwing: error)
                }
            }
        } onCancel: {
            self.terminate()
        }
    }

    func suspend() {
        lock.withLock {
            guard process.isRunning, !suspended else { return }
            suspended = process.suspend()
        }
    }

    func resume() {
        lock.withLock {
            guard suspended else { return }
            _ = process.resume()
            suspended = false
        }
    }

    /// Arrête ffmpeg. Un processus suspendu est d'abord relancé, sinon le signal resterait en attente.
    func terminate() {
        resume()
        lock.withLock {
            if process.isRunning { process.terminate() }
        }
    }

    /// Arrêt synchrone, utilisé quand l'app quitte (sinon ffmpeg continuerait seul).
    func terminateAndWait() {
        terminate()
        let deadline = Date.now.addingTimeInterval(3)
        while process.isRunning, Date.now < deadline { usleep(20_000) }
    }

    private func consumeErrors(_ data: Data) {
        guard let text = String(data: data, encoding: .utf8) else { return }
        lock.withLock {
            errorLines.append(contentsOf: text.split(separator: "\n").map { String($0) }.filter { !$0.isEmpty })
            if errorLines.count > 40 { errorLines.removeFirst(errorLines.count - 40) }
        }
    }

    private func consumeProgress(_ data: Data) {
        var updates: [FFProgress] = []
        lock.withLock {
            buffer.append(data)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer[buffer.startIndex..<newline]
                buffer.removeSubrange(buffer.startIndex...newline)
                guard let line = String(data: lineData, encoding: .utf8),
                      let eq = line.firstIndex(of: "=") else { continue }
                let key = line[..<eq], value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                switch key {
                case "out_time_us", "out_time_ms":
                    // Les deux clés sont en microsecondes (bizarrerie historique de ffmpeg).
                    if let us = Double(value), us >= 0 { snapshot.outTime = us / 1_000_000 }
                case "total_size":
                    if let size = Int64(value) { snapshot.totalSize = size }
                case "fps":
                    snapshot.fps = Double(value) ?? snapshot.fps
                case "speed":
                    if let s = Double(value.replacingOccurrences(of: "x", with: "")) { snapshot.speed = s }
                case "progress":
                    updates.append(snapshot)
                default:
                    break
                }
            }
        }
        for update in updates { continuation.yield(update) }
    }
}
