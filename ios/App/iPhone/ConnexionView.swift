import CoreImage.CIFilterBuiltins
import FitraCore
import SwiftUI
import UIKit

/// Relier mon IA : le VRAI code du service, le même en QR, la minuterie lue sur la fin du lien que la machine a calculée. L'écran ne décide
/// rien : il montre l'état que `ModeleConnexion` traduit de la machine de liaison.
struct ConnexionView: View {
    @State var modele: ModeleConnexion
    let personne: ModelePersonne
    @State private var deliaison: ModeleDeliaison?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(spacing: 18) {
            Text(Textes.relierMonIA).font(.title2.bold())
            contenu
            // « Délier cet appareil » est ICI, hors de l'écran « relié » : il reste offert quand la charte bloque le reste, et sa feuille ne se ferme pas
            // quand l'écran dessous change (reliée -> à vérifier) après un refus du service.
            if modele.peutDelier {
                Button(Textes.delierTitre) { deliaison = modele.modeleDeliaison(effacerAussi: { Services.oublierLAccord(); NettoyeurWebKit.effacerEnFond(); OubliDesVoix.toutOublier() }) }.buttonStyle(.bordered)
            }
            Spacer()
            Link(Textes.confidentialite, destination: LiensFitra.confidentialite(preferees: Locale.preferredLanguages))
                .font(.footnote)
        }
        .padding(24)
        .task {
            await modele.ouvrir()
            #if DEBUG
            await EssaiCaptures.apresOuverture(modele)      // les captures de l'App Store (`-capture code`), en essai seulement
            #endif
        }
        .onChange(of: phase) { _, nouvelle in
            if nouvelle == .active { Task { await modele.ouvrir() } } else { modele.quitterLEcran() }
        }
        // révoqué (le compte supprimé sur le site, ou l'appareil retiré) : la WebView du cockpit est effacée, comme au déliement
        .onChange(of: modele.ecran) { _, nouvel in if nouvel == .revoquee { NettoyeurWebKit.effacerEnFond(); OubliDesVoix.toutOublier() } }
        .onDisappear { modele.quitterLEcran() }
        .sheet(item: $deliaison) { DeliaisonView(modele: $0) }
        // la feuille ne lit que le modèle (jamais un @State optionnel) : elle ne s'ouvre pas blanche ; elle se ferme quand l'écran du code change
        .sheet(isPresented: Bindable(modele).revueOuverte) { RevueView(modele: modele) }
    }

    @ViewBuilder private var contenu: some View {
        switch modele.ecran {
        case .debut:
            Text(Textes.phraseRelier).multilineTextAlignment(.center)
            bouton(Textes.relierMonIA)
        case .enCours:
            ProgressView()
        case .code(let code):
            CodeView(code: code, modele: modele)
            bouton(Textes.nouveauCode)
            // Discret, sous le code et le QR : la personne qui vérifie l'appli tape son code de revue ICI, sans navigateur (Apple, règle 2.1(a))
            Button(Textes.revueJAiUnCode) { modele.ouvrirLaRevue() }.font(.footnote)
        case .question(let texte):
            Text(texte).multilineTextAlignment(.center)
            if modele.pannePassagere { Text(Textes.pasDeReseau).foregroundStyle(.red) }
            HStack(spacing: 16) {
                Button(Textes.non) { Task { await modele.repondre(oui: false) } }.buttonStyle(.bordered)
                Button(Textes.oui) { Task { await modele.repondre(oui: true) } }.buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
        case .reliee:
            RelieView(connexion: modele, personne: personne)
        case .expire:
            Text(Textes.codeExpire).foregroundStyle(.red)
            bouton(Textes.nouveauCode)
        case .aVerifier:
            Text(Textes.aVerifier).multilineTextAlignment(.center)
            boutonRelierDeNouveau
        case .revoquee:
            // jamais une impasse : le relecteur d'Apple supprime souvent le compte puis rouvre l'appli
            Text(Textes.revoquee).multilineTextAlignment(.center)
            boutonRelierDeNouveau
        case .attendre(let secondes):
            Text(Textes.reessayerDans(secondes)).multilineTextAlignment(.center)
        case .horsLigne:
            Text(Textes.pasDeReseau).multilineTextAlignment(.center)
            bouton(Textes.reessayer)
        case .erreur(let raison):
            Text(Textes.erreur(raison)).multilineTextAlignment(.center)
            bouton(Textes.reessayer)
        }
    }

    /// « Relier de nouveau » : une nouvelle clé et un code neuf (la machine de liaison l'accepte depuis « révoquée » et « à vérifier »).
    private var boutonRelierDeNouveau: some View {
        Button(Textes.relierDeNouveau) { Task { await modele.relierDeNouveau() } }.buttonStyle(.borderedProminent).controlSize(.large)
    }

    private func bouton(_ titre: String) -> some View {
        Button(titre) { Task { await modele.relier() } }.buttonStyle(.borderedProminent).controlSize(.large)
    }
}

/// « J'ai un code de revue » : la feuille du champ. Un champ de texte ordinaire (le code se lit et se corrige : pas de champ masqué), « Valider », et pour
/// chaque refus une phrase courte ; le champ reste ouvert avec ce qui a été tapé. L'écran ne décide rien : il montre ce que `ModeleConnexion` rend.
struct RevueView: View {
    let modele: ModeleConnexion

    var body: some View {
        NavigationStack {
            Form {
                Section { Text(Textes.revueExplication) }
                Section {
                    TextField(Textes.revueChamp, text: Bindable(modele).saisieRevue)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit { Task { await modele.validerLaRevue() } }
                        .disabled(modele.revue == .envoi)
                    if case .erreur(let e) = modele.revue {
                        Text(Textes.revueErreur(e)).foregroundStyle(.red)
                    }
                }
                Section {
                    if modele.revue == .envoi {
                        ProgressView()
                    } else {
                        Button(Textes.revueValider) { Task { await modele.validerLaRevue() } }
                            .disabled(modele.saisieRevue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .navigationTitle(Textes.revueTitre)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Textes.fermer) { modele.fermerLaRevue() }.disabled(modele.revue == .envoi)
                }
            }
            .interactiveDismissDisabled(modele.revue == .envoi)
        }
    }
}

/// Le code court en grand, le même code en QR, la minuterie.
struct CodeView: View {
    let code: CodeAffiche
    let modele: ModeleConnexion

    var body: some View {
        VStack(spacing: 14) {
            Text(CodeCourt.afficher(code.code))
                .font(.system(size: 44, weight: .semibold, design: .monospaced))
                .minimumScaleFactor(0.5).lineLimit(1)
                .accessibilityLabel(Textes.codeLu(code.code))
            if let qr = QRImage.creer(code.code) {
                Image(uiImage: qr).interpolation(.none).resizable().scaledToFit()
                    .frame(width: 180, height: 180).accessibilityHidden(true)
            }
            Text(Textes.entreCeCode).multilineTextAlignment(.center)
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let reste = modele.resteSecondes(code)
                Text(reste > 0 ? Textes.valableEncore(reste) : Textes.codeExpire)
                    .monospacedDigit().foregroundStyle(reste > 0 ? Color.secondary : Color.red)
            }
        }
    }
}

enum QRImage {
    /// Le QR contient exactement le code court (contrat du compte §4, design §4 étape 2).
    static func creer(_ texte: String) -> UIImage? {
        let filtre = CIFilter.qrCodeGenerator()
        filtre.message = Data(texte.utf8)
        filtre.correctionLevel = "M"
        guard let sortie = filtre.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let image = CIContext().createCGImage(sortie, from: sortie.extent)
        else { return nil }
        return UIImage(cgImage: image)
    }
}
