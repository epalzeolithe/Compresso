import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var showInspector = true
    @State private var isDropTargeted = false
    @State private var search = ""

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            if !model.toolsAvailable {
                ToolsMissingBanner()
            }
            if model.items.isEmpty {
                EmptyDropView()
            } else {
                VideoTableView(search: search)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if !model.items.isEmpty {
                    BottomBar()
                }
                // Numéro de build, discret, pour savoir quelle version tourne (rapports de crash).
                Text(BuildInfo.stamp)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 4)
            }
        }
        .overlay {
            if isDropTargeted { DropHighlight() }
        }
        .animation(.smooth(duration: 0.2), value: isDropTargeted)
        .dropDestination(for: URL.self) { urls, _ in
            model.add(urls)
            return true
        } isTargeted: { isDropTargeted = $0 }
        .inspector(isPresented: $showInspector) {
            SettingsPanel()
                .environment(model)
                .inspectorColumnWidth(min: 300, ideal: 330, max: 420)
        }
        .searchable(text: $search, placement: .toolbar, prompt: "Filtrer")
        .navigationTitle("Compresso")
        .navigationSubtitle(subtitle)
        .toolbar { toolbar }
        .sheet(item: $model.detailItem) { item in
            VideoDetailView(item: item)
                .environment(model)
        }
    }

    private var subtitle: String {
        if model.isScanning { return "Analyse des vidéos…" }
        guard !model.items.isEmpty else { return "" }
        let total = model.items.reduce(Int64(0)) { $0 + $1.sourceSize }
        return "\(model.items.count) vidéo\(model.items.count > 1 ? "s" : "") · \(Fmt.bytes(total))"
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button("Ajouter", systemImage: "plus") { model.chooseFiles() }
                .help("Ajouter des vidéos ou des dossiers")
        }
        ToolbarItemGroup {
            if model.isScanning {
                ProgressView().controlSize(.small)
            }
            Menu("Sélection", systemImage: "checklist") {
                Button("Tout cocher") { model.setChecked(true) }
                Button("Tout décocher") { model.setChecked(false) }
                Divider()
                Button("Retirer les vidéos terminées") { model.removeFinished() }
                Button("Vider la liste", role: .destructive) { model.clear() }
                    .disabled(model.isRunning)
            }
            .disabled(model.items.isEmpty)
            .help("Cocher, décocher, nettoyer la liste")
            Button("Vider la liste", systemImage: "trash") { model.clear() }
                .disabled(model.items.isEmpty || model.isRunning)
                .help("Retirer toutes les vidéos de la liste")
        }
        ToolbarItem {
            @Bindable var model = model
            HStack(spacing: 6) {
                Text("Gain min.").font(.caption).foregroundStyle(.secondary)
                Slider(value: $model.gainThreshold, in: 0...100, step: 1)
                    .frame(width: 120)
                Text("\(Int(model.gainThreshold)) %")
                    .font(.caption).monospacedDigit()
                    .frame(width: 36, alignment: .trailing)
            }
            .help("Les vidéos dont le gain estimé est inférieur à ce seuil sont ignorées")
        }
        ToolbarItem {
            Button("Réglages", systemImage: "sidebar.trailing") { showInspector.toggle() }
                .help("Afficher ou masquer les réglages de compression")
        }
    }
}

/// Écran d'accueil : grande zone de dépôt.
struct EmptyDropView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 22) {
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: [.indigo, .purple, .pink], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 120, height: 120)
                    .shadow(color: .purple.opacity(0.35), radius: 24, y: 10)
                Image(systemName: "film.stack")
                    .font(.system(size: 50, weight: .medium))
                    .foregroundStyle(.white)
            }
            VStack(spacing: 8) {
                Text("Déposez des vidéos ou des dossiers")
                    .font(.title.weight(.semibold))
                Text("Les sous-dossiers sont parcourus. Compresso estime la place gagnée avant de lancer quoi que ce soit.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
            Button {
                model.chooseFiles()
            } label: {
                Label("Choisir des fichiers…", systemImage: "folder.badge.plus")
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 28)
                .strokeBorder(.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 2, dash: [10, 8]))
                .padding(24)
        }
    }
}

struct DropHighlight: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.tint.opacity(0.08))
            RoundedRectangle(cornerRadius: 24)
                .strokeBorder(.tint, lineWidth: 3)
                .padding(12)
            Label("Déposer pour ajouter", systemImage: "plus.circle.fill")
                .font(.title2.weight(.semibold))
                .padding(.horizontal, 22)
                .padding(.vertical, 14)
                .glassEffect(.regular.tint(.accentColor.opacity(0.3)))
        }
        .allowsHitTesting(false)
        .transition(.opacity)
    }
}

struct ToolsMissingBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
                .font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text("ffmpeg et ffprobe sont introuvables").font(.headline)
                Text("Installez-les avec « brew install ffmpeg », ou indiquez leur dossier.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Rechercher à nouveau") { model.locateTools() }
            Button("Choisir le dossier…") { model.chooseToolsDirectory() }
        }
        .padding(12)
        .background(.yellow.opacity(0.12))
    }
}
