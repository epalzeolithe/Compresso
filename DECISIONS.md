# Compresso — décisions de conception

Document tenu pendant le développement (aucune question n'a été posée : chaque choix ambigu est consigné ici).

## Périmètre et projet — 29 novembre 2026

- **Nom affiché : « Compresso »** (`CFBundleDisplayName`). Cible, schéma et produit restent `MyApp` (comme dans les autres projets), identifiant de bundle inchangé.
- **macOS uniquement** (`SDKROOT = macosx`, `SUPPORTED_PLATFORMS = macosx`), macOS 27.2. Les réglages iOS/visionOS du modèle de projet ont été retirés.
- Swift 5, isolation `MainActor` par défaut : les types de données et l'outillage ffmpeg sont `nonisolated` ; rien de bloquant ne tourne sur le thread principal.
- **App Sandbox désactivé** (`ENABLE_APP_SANDBOX = NO`, Hardened Runtime conservé) : l'app doit lancer le ffmpeg de Homebrew et écrire `_c.mp4` à côté d'un fichier déposé seul, ce que le bac à sable interdit. Distribution hors App Store.
- **Numéro de build** : même mécanisme qu'EasyFilm / NZBPad / CodexUsage. `Scripts/build-number.sh` incrémente le numéro quand les sources de `Compresso/` changent (dossier renommé lors du déplacement du projet dans `~/Documents/Dev/Compresso`) (état dans `.build-number`, ignoré par git) et écrit `CFBundleVersion` et `CompressoBuildDate` dans l'Info.plist du produit. Phase de script « Numéro de build » avec `run-on-every-build` (clé du format JSON `.xcproj` ; `based-on-dependency-analysis`, utilisée dans RaceBoxStudio, n'existe pas et est ignorée). Affiché en pied de l'inspecteur : « Compresso 1.0 · Build N · date ».
- **Icône** générée par script CoreGraphics (`AppIcon.appiconset`, toutes les tailles Mac) : carré arrondi dégradé indigo → violet → corail, écran vitré avec triangle de lecture, deux chevrons qui le « compriment ». Couleur d'accent assortie (violet).

## ffmpeg

- ffmpeg / ffprobe **ne sont pas embarqués** : recherche dans `/opt/homebrew/bin`, `/usr/local/bin`, `/opt/local/bin`, `/usr/bin` puis `PATH`. Un dossier peut être choisi à la main (Réglages › Outils) ; bandeau d'avertissement si introuvables.
- Analyse : `ffprobe -show_format -show_streams -show_chapters` en JSON, **6 fichiers en parallèle**. Piste vidéo principale = la plus grande hors pochette (`attached_pic`). Débit vidéo : champ `bit_rate`, sinon tags `BPS` de mkvmerge, sinon débit global moins l'audio. Rotation (vidéos de téléphone) prise en compte dans la résolution affichée.
- Encodage : `-progress pipe:1` pour l'avancement (temps encodé, taille écrite, i/s, vitesse). Pause = `SIGSTOP`/`SIGCONT` sur ffmpeg (`Process.suspend()`), arrêt = `SIGTERM`.
- **`Process.waitUntilExit()` n'est jamais utilisé depuis Swift Concurrency** : il a bloqué indéfiniment lors des tests (runloop d'un thread du pool qui rate la fin du processus). Fin attendue par `terminationHandler`, pipes vidés sur des queues dispatch.
- Quitter pendant un batch demande confirmation, puis arrête ffmpeg (il survivrait sinon à l'app) et supprime le fichier temporaire.

## Profils d'encodage

- Trois encodeurs : **HEVC matériel** (`hevc_videotoolbox`, `-q:v`, très rapide), **HEVC x265** (référence qualité/taille), **AV1 SVT-AV1** (le plus compact, 10 bits systématique). H.264 n'est pas proposé : il ne fait pas gagner de place face aux sources usuelles.
- Qualité en 4 niveaux (Très haute / Haute / Équilibrée / Compacte) traduits par encodeur : CRF x265 20/22/24/27, CRF SVT 24/28/32/37, `-q:v` VideoToolbox 70/62/55/46. Vitesse (préréglage x265/SVT) Rapide/Normale/Lente.
- **Résolution maximale** sous forme de cadre (1080p = tenir dans 1920×1080, orienté comme la vidéo) : un 4K cinémascope 3840×1600 devient 1920×800, une vidéo portrait 2160×3840 devient 1080×1920. Jamais d'agrandissement. Mise à l'échelle Lanczos.
- Six profils fournis : Rapide · puce Apple, HEVC · même résolution (par défaut), HEVC · 4K → 1080p, AV1 · même résolution, AV1 · 1080p max, Léger · 720p. Les réglages courants peuvent être **enregistrés comme profil personnel** (UserDefaults) ; si les réglages ne correspondent à aucun profil, le menu affiche « Personnalisé ».
- 10 bits conservés pour les sources 10 bits (HDR10 et HLG gardent leurs métadonnées de couleur ; Dolby Vision n'est pas conservé, signalé).
- MP4 HEVC étiqueté `hvc1` (indispensable pour QuickTime / iOS). `+faststart`. Métadonnées et chapitres conservés.
- **Audio** : par défaut copié tel quel si le conteneur l'accepte, sinon AAC 96 kb/s par canal (DTS, TrueHD, PCM en MP4). Modes AAC 96 ou 64 kb/s par canal ; une piste AAC déjà plus légère que la cible est recopiée (la réencoder dégraderait sans gain). Toutes les pistes audio sont conservées.
- **Sous-titres** : MP4 = sous-titres texte convertis en `mov_text`, sous-titres image (PGS, VobSub) abandonnés avec un avertissement ; MKV = tout est conservé (y compris polices jointes).
- Conteneur MP4 par défaut (lisible partout chez Apple) ; MKV au choix.

## Estimation de la taille

- Heuristique, sans encodage d'essai (instantanée pour des centaines de fichiers) : débit de référence x265 en 1080p30 par niveau de qualité, ajusté à la surface de sortie (exposant 0,75 : les grandes images se compressent mieux par pixel), à la cadence (exposant 0,6), au préréglage de vitesse et à l'efficacité de l'encodeur (VideoToolbox ×1,35, AV1 ×0,75).
- **Plafond** : une source déjà compressée ne regagne pas de détails. Le débit source est ramené en « équivalent HEVC » (H.264 ÷1,6, MPEG-4/DivX ÷2,2, MPEG-2 ÷2,8, ProRes ÷8…) puis mis à l'échelle de la résolution de sortie ; l'estimation ne dépasse pas 92 % de cette valeur. Un HEVC déjà léger affiche donc « aucun gain ».
- **Calibration** : après chaque fichier converti (de plus de 10 s), le rapport réel / estimé est mémorisé pour le couple encodeur + qualité ; la moyenne géométrique (bornée entre ×0,3 et ×3) corrige les estimations suivantes de la session. La barre du bas indique « affinée sur N fichier(s) ».
- Pendant l'encodage, la colonne affiche une **taille projetée** (taille écrite ÷ avancement).
- Le gain total suppose qu'une vidéo sans gain reste à sa taille si « Garder l'original si la compression n'apporte rien » est actif.

## Sélection et batch

- Dépôt de fichiers ou dossiers sur la fenêtre (ou sur l'icône du Dock, ou « Ouvrir avec »), parcours récursif sans fichiers cachés ni paquets. Doublons ignorés. Extensions reconnues : liste étendue (mkv, avi, ts, m2ts, vob, wmv…) plus tout type conforme à `public.movie`.
- Tout est coché par défaut, **sauf** : fichiers illisibles, fichiers déjà suffixés `_c`, et originaux dont une version `_c` existe déjà (ils sont signalés sous leur nom). Espace coche/décoche la sélection du tableau.
- Les vidéos sont traitées **une à la fois** (ffmpeg exploite déjà tous les cœurs), dans l'ordre affiché : trier le tableau trie la file. La file est relue à chaque fichier : on peut cocher, décocher ou ajouter des vidéos pendant le batch. Les réglages sont verrouillés pendant le batch.
- **Temps restant** : le travail d'un fichier vaut sa durée × ses mégapixels de sortie (une 4K pèse quatre fois une 1080p). Restant du batch = travail restant ÷ cadence moyenne observée (hors pauses) ; dans les 15 premières secondes, cadence instantanée de ffmpeg. Restant du fichier = durée restante ÷ vitesse ffmpeg. Heure de fin prévue affichée.
- **Charge CPU** de ffmpeg affichée dans le panneau de suivi : temps CPU consommé (`proc_pid_rusage`, utilisateur + système) entre deux relevés espacés d'une seconde, divisé par le temps écoulé. Notation du Moniteur d'activité (100 % = un cœur, 760 % = 7,6 cœurs), avec en détail la part de la machine (« 42 % de 18 cœurs »). Tombe à 0 % en pause.
- Contrôles : Pause / Reprendre, Passer la vidéo en cours, Arrêter. Pourcentage dans le badge du Dock, veille système empêchée pendant le batch, notification à la fin si l'app n'est pas au premier plan.

## Fichiers produits

- Encodage dans un fichier caché temporaire du même dossier (`.nom.compresso-XXXX.mp4`) : jamais de fichier final à moitié écrit ; supprimé en cas d'échec, d'arrêt ou de « Passer ».
- Après le renommage, le drapeau caché (`UF_HIDDEN`) est retiré : dans iCloud Drive, le démon de synchronisation le pose en quelques secondes sur le fichier temporaire « .nom… » et il survit au renommage (vidéo grisée dans le Finder et non synchronisée). Constaté le 29 novembre 2026 sur les premières vidéos converties.
- **Suffixe** (par défaut) : `pipo.m4v` → `pipo_c.mp4`. Une ancienne sortie `_c` du même nom est remplacée.
- **Remplacement** : l'original est **mis à la corbeille** (récupérable) plutôt que supprimé, puis la sortie prend son nom avec la nouvelle extension (`pipo.m4v` → `pipo.mp4`). Si un autre `pipo.mp4` existe déjà, il n'est pas écrasé : la sortie est nommée `pipo_c.mp4`.
- « Garder l'original si la compression n'apporte rien » (activé par défaut) : une sortie pas plus petite que l'original est supprimée, la vidéo passe à l'état « Conservée ».
- Dates de création et de modification de l'original reprises par défaut (le tri par date dans le Finder ou Photos reste correct).

## Interface

- Fenêtre unique : tableau (vignette, nom et dossier relatif, taille, durée, résolution avec badge 4K/1080p…, codec et débit avec badge HDR, audio, taille après compression et gain, état), inspecteur à droite pour les réglages, barre flottante Liquid Glass en bas (synthèse et bouton « Compresser », puis suivi du batch).
- Vignettes Quick Look, avec repli sur une image extraite par ffmpeg (MKV, AVI…).
- Menu contextuel : Lire, Ouvrir avec QuickTime Player, Afficher dans le Finder ; pour une vidéo terminée : Lire / Afficher la version compressée, Comparer (les deux dans QuickTime), Mettre l'original à la corbeille (mode suffixe, après vérification) ; Informations détaillées (pistes, plan de conversion, commande ffmpeg exacte, erreur) ; Copier le chemin ; Cocher / Décocher ; Remettre en attente ; Retirer de la liste. Double-clic = Lire.
- Menu « Compression » avec raccourcis : ⌘↩ lancer, ⇧⌘P pause, ⌘. arrêter, ⌥⌘A / ⌥⌘D tout cocher / décocher. ⌘O ajouter.
- Textes en français (pas de catalogue de localisation pour l'instant).

## Vérifications effectuées

- Moteur testé hors interface sur des vidéos générées : 4K H.264, MKV MPEG-4 + DTS + SRT, portrait avec rotation 90°, faux fichier. Les 7 profils produisent des fichiers valides (`hvc1` / `av01`, rotation respectée, DTS → AAC et SRT → mov_text en MP4, DTS et SRT conservés en MKV).
- `AppModel` piloté de bout en bout : mode suffixe, mode remplacement (original à la corbeille), redépôt d'un dossier déjà traité (rien de coché), pause effective, « pas de gain → original conservé », dates conservées, aucun fichier temporaire résiduel.
- Les mires de test synthétiques se compressent de façon atypique : la justesse de l'estimation reste à juger sur de vraies vidéos (la calibration compense en cours de batch).
