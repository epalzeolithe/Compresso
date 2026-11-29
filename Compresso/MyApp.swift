import SwiftUI
import AppKit

enum BuildInfo {
    /// « Build 13 · 23/11/2026 20:45 ». Le numéro et la date sont écrits dans Info.plist par Scripts/build-number.sh ;
    /// à défaut (ancien build), on se rabat sur la date de modification de l'exécutable.
    static let stamp: String = {
        let info = Bundle.main.infoDictionary ?? [:]
        let build = info["CFBundleVersion"] as? String ?? "?"
        let date = (info["CompressoBuildDate"] as? String).flatMap { try? Date($0, strategy: .iso8601) }
            ?? Bundle.main.executableURL.flatMap {
                try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            }
        guard let date else { return "Build \(build)" }
        return "Build \(build) · " + date.formatted(date: .numeric, time: .shortened)
    }()

    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Vidéos ou dossiers déposés sur l'icône du Dock ou ouverts avec « Ouvrir avec ».
    func application(_ application: NSApplication, open urls: [URL]) {
        model.add(urls)
    }

    /// Quitter pendant un batch : confirmation, puis arrêt de ffmpeg (il survivrait sinon à l'app).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.isRunning else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Une compression est en cours"
        alert.informativeText = "Le fichier en cours sera abandonné. Les vidéos déjà compressées sont conservées."
        alert.addButton(withTitle: "Quitter")
        alert.addButton(withTitle: "Annuler")
        alert.alertStyle = .warning
        guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        model.abortForQuit()
        return .terminateNow
    }
}

@main
struct MyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Compresso", id: "main") {
            ContentView()
                .environment(delegate.model)
        }
        .defaultSize(width: 1_280, height: 760)
        .commands { AppCommands(model: delegate.model) }
    }
}

struct AppCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Ajouter des vidéos…") { model.chooseFiles() }
                .keyboardShortcut("o")
        }
        CommandMenu("Compression") {
            Button("Lancer la compression") { model.startBatch() }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.canStart)
            Button(model.isPaused ? "Reprendre" : "Pause") { model.togglePause() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(!model.isRunning)
            Button("Passer la vidéo en cours") { model.skipCurrent() }
                .disabled(!model.isRunning)
            Button("Arrêter") { model.stopBatch() }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(!model.isRunning)
            Divider()
            Button("Tout cocher") { model.setChecked(true) }
                .keyboardShortcut("a", modifiers: [.command, .option])
            Button("Tout décocher") { model.setChecked(false) }
                .keyboardShortcut("d", modifiers: [.command, .option])
            Divider()
            Button("Retirer les vidéos terminées") { model.removeFinished() }
            Button("Vider la liste") { model.clear() }
                .disabled(model.isRunning)
        }
    }
}
