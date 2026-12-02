import AVFoundation
import CoreTransferable
import FitraCore
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Le bouton « Joindre » de la conversation et ce qu'il ouvre. Les choix viennent de `MenuDesPieces` (donc de la STRATÉGIE de la conversation) ; un choix
/// grisé dit pourquoi. Trois voies, aucune ne demande l'accès à toute la photothèque :
/// - la galerie : `PhotosPicker` (le sélecteur du système, hors de l'appli : aucune permission) ;
/// - l'appareil photo : des PHOTOS seulement (filmer demanderait le micro), avec `NSCameraUsageDescription`, la permission demandée AU geste ;
/// - Fichiers : le sélecteur de documents, limité aux mêmes types.
/// Tout passe par `ModeleConversation.joindre` : la pièce est préparée sur l'appareil, puis montrée en aperçu ; rien ne part avant « Envoyer ».
struct BoutonJoindre: View {
    let modele: ModeleConversation
    @State private var galerieOuverte = false
    @State private var selection: [PhotosPickerItem] = []
    @State private var appareilOuvert = false
    @State private var fichiersOuverts = false
    @State private var cameraRefusee = false

    private var capacites: CapacitesPieces { modele.capacitesPieces }
    private var appareilPhotoDisponible: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    var body: some View {
        let choix = MenuDesPieces.choix(capacites: capacites, dejaJointes: modele.pieces.count, appareilPhotoDisponible: appareilPhotoDisponible)
        Menu {
            ForEach(choix) { c in
                Button { ouvrir(c.genre) } label: {
                    Text(TextesPieces.libelle(c.genre))
                    if let note = c.note { Text(note) }
                }
                .disabled(!c.actif)
            }
        } label: {
            Image(systemName: "paperclip").font(.title3).accessibilityLabel(TextesPieces.joindre)
        }
        // VISIBLE toujours ; grisé quand la conversation ne prend aucune pièce (la phrase est dite sous la saisie) ou pendant un envoi
        .disabled(capacites.aucunePiece || modele.ecran == .enCours || modele.preparationEnCours)
        .photosPicker(isPresented: $galerieOuverte, selection: $selection, maxSelectionCount: max(1, MenuDesPieces.reste(capacites, dejaJointes: modele.pieces.count)),
                      selectionBehavior: .ordered, matching: filtreDeLaGalerie, preferredItemEncoding: .current)
        .onChange(of: selection) { _, choisis in
            guard !choisis.isEmpty else { return }
            selection = []
            Task { for item in choisis { await recevoir(item) } }
        }
        .fileImporter(isPresented: $fichiersOuverts, allowedContentTypes: MenuDesPieces.types(capacites).compactMap(Self.utType),
                      allowsMultipleSelection: true) { resultat in
            guard case .success(let urls) = resultat else { modele.refuserLaPiece(.illisible); return }
            Task { for u in urls { await recevoir(fichier: u) } }
        }
        .fullScreenCover(isPresented: $appareilOuvert) {
            AppareilPhotoView { donnees in
                appareilOuvert = false
                guard let donnees else { return }      // « Annuler » : rien
                Task { await modele.joindre(.donnees(donnees), nom: "photo.jpg") }
            }
            .ignoresSafeArea()
        }
        .alert(TextesPieces.appareilPhotoRefuse, isPresented: $cameraRefusee) { Button(Textes.fermer, role: .cancel) {} }
    }

    private var filtreDeLaGalerie: PHPickerFilter {
        capacites.videos ? .any(of: [.images, .videos]) : .images
    }

    private func ouvrir(_ g: GenreDeChoix) {
        switch g {
        case .galerie: galerieOuverte = true
        case .fichiers: fichiersOuverts = true
        case .video: break                                       // toujours grisé, avec sa phrase
        case .appareilPhoto:
            // la permission est demandée AU geste, jamais à l'ouverture de l'écran
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: appareilOuvert = true
            case .notDetermined:
                Task {
                    if await AVCaptureDevice.requestAccess(for: .video) { appareilOuvert = true } else { cameraRefusee = true }
                }
            default: cameraRefusee = true
            }
        }
    }

    /// Un élément de la galerie : son fichier, copié dans le dossier temporaire le temps de la préparation, puis effacé.
    private func recevoir(_ item: PhotosPickerItem) async {
        do {
            guard let recu = try await item.loadTransferable(type: FichierRecu.self) else { modele.refuserLaPiece(.illisible); return }
            defer { try? FileManager.default.removeItem(at: recu.url) }
            await modele.joindre(.fichier(recu.url), nom: recu.nom)
        } catch {
            modele.refuserLaPiece(.illisible)
        }
    }

    /// Un fichier choisi dans Fichiers : lu sur place (le fichier de la personne n'est jamais modifié), le temps de la préparation.
    private func recevoir(fichier u: URL) async {
        let acces = u.startAccessingSecurityScopedResource()
        defer { if acces { u.stopAccessingSecurityScopedResource() } }
        await modele.joindre(.fichier(u), nom: u.lastPathComponent)
    }

    static func utType(_ t: TypePiece) -> UTType? {
        switch t {
        case .jpeg: .jpeg
        case .png: .png
        case .heic: .heic
        case .webp: .webP
        case .mp4: .mpeg4Movie
        case .quicktime: .quickTimeMovie
        }
    }
}

/// Le fichier que la galerie rend : il est copié tout de suite (le système efface le sien en sortant), sous un nom neuf, dans le dossier des pièces
/// (protégé, hors sauvegarde) ; la copie est effacée dès la préparation finie.
struct FichierRecu: Transferable, Sendable {
    let url: URL
    let nom: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { try copier($0.file) }
        FileRepresentation(importedContentType: .image) { try copier($0.file) }
    }

    static func copier(_ source: URL) throws -> FichierRecu {
        let cible = try DossierDesPieces.parDefaut().fichierNeuf(source.pathExtension.isEmpty ? "bin" : source.pathExtension.lowercased())
        try FileManager.default.copyItem(at: source, to: cible)
        return FichierRecu(url: cible, nom: source.lastPathComponent)
    }
}

/// L'appareil photo du système, en PHOTO seulement (pas de vidéo : elle demanderait le micro). La photo est redessinée droite, puis rendue en JPEG ;
/// la préparation la réduit et retire toutes ses métadonnées.
struct AppareilPhotoView: UIViewControllerRepresentable {
    let surPhoto: (Data?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = .camera
        c.mediaTypes = [UTType.image.identifier]
        c.cameraCaptureMode = .photo
        c.allowsEditing = false
        c.delegate = context.coordinator
        return c
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinateur { Coordinateur(surPhoto: surPhoto) }

    final class Coordinateur: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let surPhoto: (Data?) -> Void
        init(surPhoto: @escaping (Data?) -> Void) { self.surPhoto = surPhoto }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            guard let image = info[.originalImage] as? UIImage else { surPhoto(nil); return }
            // redessinée droite (l'orientation passe dans les pixels) : la préparation n'a plus d'étiquette d'orientation à lire
            let format = UIGraphicsImageRendererFormat()
            format.scale = image.scale
            let droite = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: image.size)) }
            surPhoto(droite.jpegData(compressionQuality: 0.95))
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { surPhoto(nil) }
    }
}

/// L'aperçu des pièces avant l'envoi : une vignette par pièce, et « Retirer » sur chacune.
struct ApercuDesPieces: View {
    let modele: ModeleConversation

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if modele.avisImageAMontrer {
                // l'intérieur de l'appli est en français (décision du propriétaire) ; l'anglais et l'arabe attendent les langues de la traductrice
                Text(TextesPieces.avantLaPremiereImage(.fr)).font(.footnote).foregroundStyle(.secondary)
            }
            if !modele.pieces.isEmpty || modele.preparationEnCours {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(modele.pieces) { p in
                            ZStack(alignment: .topTrailing) {
                                VignetteDePiece(piece: p).frame(width: 64, height: 64)
                                Button { modele.retirer(p.id) } label: {
                                    Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.6))
                                }
                                .accessibilityLabel(TextesPieces.retirer)
                                .disabled(modele.ecran == .enCours)
                            }
                        }
                        if modele.preparationEnCours { ProgressView().frame(width: 64, height: 64).accessibilityLabel(TextesPieces.preparation) }
                    }
                }
            }
            if let refus = modele.refusDePiece { Text(TextesPieces.phrase(refus, parMessage: modele.capacitesPieces.parMessage)).font(.footnote).foregroundStyle(.red) }
            if modele.envoiDesPiecesEnCours { Text(TextesPieces.envoiDesPieces).font(.footnote).foregroundStyle(.secondary) }
            if let phrase = MenuDesPieces.phraseSousLeBouton(modele.capacitesPieces) { Text(phrase).font(.footnote).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 12)
    }
}

/// La vignette d'une pièce : son aperçu (sans métadonnées), ou un pictogramme pour une vidéo sans aperçu.
struct VignetteDePiece: View {
    let piece: PieceJointe

    var body: some View {
        Group {
            if let a = piece.apercu, let image = UIImage(data: a) {
                Image(uiImage: image).resizable().scaledToFill()
                    .overlay(alignment: .bottomLeading) {
                        if piece.type.estUneVideo { Image(systemName: "video.fill").font(.caption).foregroundStyle(.white).padding(4) }
                    }
            } else {
                Image(systemName: piece.type.estUneVideo ? "video" : "photo").font(.title2).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.secondary.opacity(0.15))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityElement()
        .accessibilityLabel(piece.type.estUneVideo ? TextesPieces.video : TextesPieces.galerie)
    }
}
