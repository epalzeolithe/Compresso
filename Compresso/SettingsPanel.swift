import SwiftUI

/// Inspecteur : profil d'encodage, sortie et outils.
struct SettingsPanel: View {
    @Environment(AppModel.self) private var model
    @State private var isNamingProfile = false
    @State private var newProfileName = ""

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                profileMenu
                Text(model.profile.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Profil")
            }

            Section("Vidéo") {
                Picker("Encodeur", selection: $model.profile.encoder) {
                    ForEach(VideoEncoder.allCases) { Text($0.label).tag($0) }
                }
                Text(model.profile.encoder.details)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Picker("Qualité", selection: $model.profile.quality) {
                    ForEach(QualityLevel.allCases) { Text($0.label).tag($0) }
                }

                if model.profile.encoder.hasSpeedSetting {
                    Picker("Vitesse", selection: $model.profile.speed) {
                        ForEach(EncodeSpeed.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }

                Picker("Résolution", selection: $model.profile.maxResolution) {
                    ForEach(MaxResolution.allCases) { Text($0.label).tag($0) }
                }
            }

            Section("Audio et sous-titres") {
                Picker("Audio", selection: $model.profile.audio) {
                    ForEach(AudioMode.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Conserver les sous-titres", isOn: $model.profile.keepSubtitles)
                Picker("Conteneur", selection: $model.profile.container) {
                    ForEach(ContainerFormat.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(model.profile.container.details)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Fichiers produits") {
                Picker("Destination", selection: $model.output.mode) {
                    ForEach(OutputMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                Text(outputExample)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                if model.output.mode == .replace {
                    Label("L'original est placé dans la corbeille, d'où il peut être récupéré.", systemImage: "trash")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Toggle("Garder l'original si la compression n'apporte rien", isOn: $model.output.keepOriginalIfLarger)
                Toggle("Reprendre les dates de l'original", isOn: $model.output.preserveDates)
            }

            Section {
                LabeledContent("ffmpeg") {
                    if let url = model.ffmpegURL {
                        Text(model.ffmpegVersion.map { "\($0) · \(url.deletingLastPathComponent().path)" } ?? url.path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text("introuvable").foregroundStyle(.red)
                    }
                }
                .font(.caption)
                Button("Choisir le dossier de ffmpeg…") { model.chooseToolsDirectory() }
                    .font(.caption)
            } header: {
                Text("Outils")
            } footer: {
                Text("Compresso \(BuildInfo.version) · \(BuildInfo.stamp)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 8)
            }
        }
        .formStyle(.grouped)
        .disabled(model.isRunning)
        .alert("Enregistrer le profil", isPresented: $isNamingProfile) {
            TextField("Nom du profil", text: $newProfileName)
            Button("Enregistrer") { model.saveCurrentProfile(named: newProfileName) }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Les réglages vidéo et audio actuels seront proposés dans la liste des profils.")
        }
    }

    private var profileMenu: some View {
        let current = model.matchingProfile
        return HStack {
            Menu {
                ForEach(NamedProfile.builtIns) { named in
                    Button(named.name, systemImage: named.symbol) { model.profile = named.profile }
                }
                if !model.customProfiles.isEmpty {
                    Divider()
                    ForEach(model.customProfiles) { named in
                        Button(named.name, systemImage: named.symbol) { model.profile = named.profile }
                    }
                }
                Divider()
                Button("Enregistrer les réglages comme profil…", systemImage: "plus") {
                    newProfileName = current?.isBuiltIn == false ? current?.name ?? "" : ""
                    isNamingProfile = true
                }
                if let current, !current.isBuiltIn {
                    Button("Supprimer « \(current.name) »", systemImage: "trash", role: .destructive) {
                        model.deleteProfile(current)
                    }
                }
            } label: {
                Label(current?.name ?? "Personnalisé", systemImage: current?.symbol ?? "slider.horizontal.3")
            }
        }
    }

    private var outputExample: String {
        let ext = model.profile.container.fileExtension
        return model.output.mode == .suffix ? "pipo.m4v → pipo_c.\(ext)" : "pipo.m4v → pipo.\(ext)"
    }
}
