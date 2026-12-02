// Compilé SEULEMENT dans la variante Développeur : l'App Store n'a aucune voix en ligne à clé (consigne du propriétaire).
#if DEVELOPPEUR
import SwiftUI
import UIKit
import FitraCore

/// « Ma voix en ligne » (voix-design.md §5) : le guide en quelques gestes. 1) le fournisseur (seulement `Fournisseur.proposes`) ; 2) sa page des clés, ouverte dans
/// le navigateur après « Ouvrir ce lien dans le navigateur ? » ; 3) la clé collée dans un champ SÉCURISÉ (masqué, sans correction ni remplissage), droit au
/// Trousseau, le champ vidé aussitôt ; 4) l'ACCORD qui nomme le fournisseur AVANT le premier envoi, puis une phrase d'essai par la voix choisie. « Oublier ma clé »
/// efface la clé, l'accord et la liste. L'écran est marqué sensible (masqué dans le sélecteur d'applis). Aucun achat : la clé est à la personne.
/// NON ESSAYÉ sur un iPhone : les gardes de source (VoixEcransSourcesTests) en tiennent les règles.
struct VoixEnLigneView: View {
    let service: ServiceVoixEnLigne
    let langue: String

    @State private var fournisseur: Fournisseur? = Fournisseur.proposes.count == 1 ? Fournisseur.proposes.first : nil
    @State private var saisie = ""
    @State private var region = ""
    @State private var note = ""
    @State private var lienAConfirmer: URL?
    @State private var accordDemande = false
    @State private var oubliDemande = false
    @State private var lignes: [LigneDeVoix] = []
    @State private var choisie = ""
    @State private var enLecture = false
    @State private var aUneCle = false
    @State private var tache: Task<Void, Never>?
    @State private var lecteur = LecteurPcmApple()
    @AppStorage("voix_choisie") private var voixGardee = ""

    var body: some View {
        Form {
            Section { Text(TextesVoix.texte("intro")) }
            Section(TextesVoix.texte("choisir")) {
                ForEach(Fournisseur.proposes, id: \.self) { f in
                    Button { choisir(f) } label: {
                        VStack(alignment: .leading) {
                            Text(f.nom)
                            Text(TextesVoix.texte(f.demandeRegion ? "plusLong" : "facile", f)).font(.footnote).foregroundStyle(.secondary)
                            if let a = TextesVoix.arret(f) { Text(a).font(.footnote) }
                        }
                    }
                }
            }
            if let f = fournisseur, Fournisseur.proposes.contains(f) { etapes(f) }
            if !note.isEmpty { Section { Text(note) } }
        }
        .navigationTitle(TextesVoix.texte("titre"))
        .privacySensitive()
        .onAppear { if let f = fournisseur { choisir(f) } }
        .onDisappear { tache?.cancel(); lecteur.couper() }
        .confirmationDialog(Textes.coquilleLienExterne, isPresented: Binding(get: { lienAConfirmer != nil }, set: { if !$0 { lienAConfirmer = nil } }),
                            titleVisibility: .visible, presenting: lienAConfirmer) { url in
            Button(Textes.coquilleOuvrirLeLien) { ouvrirDansLeNavigateur(url); lienAConfirmer = nil }
            Button(Textes.annuler, role: .cancel) { lienAConfirmer = nil }
        } message: { url in
            Text(url.host() ?? "")
        }
    }

    @ViewBuilder private func etapes(_ f: Fournisseur) -> some View {
        Section {
            // Azure : une ressource dans le portail, puis sa clé ET sa région ; ElevenLabs : une clé dans le profil
            Text(TextesVoix.texte(f.demandeRegion ? "etape1_azure" : "etape1", f))
            Button(TextesVoix.texte(f.demandeRegion ? "ouvrirPortail" : "ouvrirPage", f)) { lienAConfirmer = URL(string: f.pageDesCles) }
            Text(TextesVoix.texte(f.demandeRegion ? "etape2_azure" : "etape2"))
            Text(TextesVoix.texte("etape3"))
            // masqué, sans correction ni majuscules, jamais proposé au remplissage automatique
            SecureField(TextesVoix.texte("champCle"), text: $saisie)
                .textContentType(nil)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if f.demandeRegion {
                Picker(TextesVoix.texte("champRegion"), selection: $region) { ForEach(f.regions, id: \.id) { Text($0.nom).tag($0.id) } }
            }
            Button(TextesVoix.texte("garderCle")) { garderLaCle(f) }
        }
        Section {
            Text(TextesVoix.texte("etape4"))
            if !lignes.isEmpty {
                Picker(TextesVoix.texte("titre"), selection: $choisie) { ForEach(lignes, id: \.cle) { Text($0.libelle).tag($0.cle) } }
            }
            if enLecture {
                Button(TextesVoix.texte("arreter")) { tache?.cancel(); lecteur.couper() }
            } else {
                Button(TextesVoix.texte("tester")) { tester(f) }.disabled(!aUneCle)
            }
            if aUneCle { Button(TextesVoix.texte("oublier"), role: .destructive) { oubliDemande = true } }
        }
        .alert(TextesVoix.texte("accordTitre", f), isPresented: $accordDemande) {
            Button(TextesVoix.texte("accepter")) { if service.accepter(f) { essayer(f) } else { note = TextesVoix.texte("cle_coffre") } }
            Button(TextesVoix.texte("refuser"), role: .cancel) { service.refuser(f) }
        } message: {
            Text(TextesVoix.texte("accordTexte", f))
        }
        .confirmationDialog(TextesVoix.texte("oublierQuestion", f), isPresented: $oubliDemande, titleVisibility: .visible) {
            Button(TextesVoix.texte("oublierConfirmer"), role: .destructive) { oublierLaCle(f) }
            Button(TextesVoix.texte("annuler"), role: .cancel) {}
        } message: {
            Text(TextesVoix.texte("oublierTexte", f))
        }
    }

    private func choisir(_ f: Fournisseur) {
        guard Fournisseur.proposes.contains(f) else { return }
        fournisseur = f
        region = service.region(f) ?? (f.regions.first?.id ?? "")
        aUneCle = service.aUneCle(f)
        if aUneCle && service.accordDonne(f) { chargerLesVoix(f) }
    }

    // ---- 2. la page des clés : seulement celle d'un fournisseur du catalogue, en https, après la confirmation
    private func ouvrirDansLeNavigateur(_ url: URL) {
        guard url.scheme == "https", Fournisseur.allCases.contains(where: { $0.pageDesCles == url.absoluteString }) else { return }
        UIApplication.shared.open(url)
    }

    // ---- 3. la clé, droit au Trousseau ; le champ est vidé aussitôt
    private func garderLaCle(_ f: Fournisseur) {
        let lue = saisie
        saisie = ""
        let laRegion = f.regions.first { $0.id == region }
        if f.demandeRegion { guard let laRegion, service.garderRegion(f, laRegion.id) else { note = TextesVoix.texte("region_absente", f); return } }
        switch service.garderCle(f, lue) {
        case .valide: note = TextesVoix.texte("cleGardee", f) + (laRegion.map { "\n" + TextesVoix.regionGardee($0) } ?? "")
        case .refusee(let raison): note = TextesVoix.cleRefusee(raison)
        }
        aUneCle = service.aUneCle(f)
        lignes = []
    }

    // ---- 4. l'ACCORD avant le premier envoi, puis la liste et l'essai
    private func tester(_ f: Fournisseur) {
        guard service.accordDonne(f) else { accordDemande = true; return }
        essayer(f)
    }

    private func chargerLesVoix(_ f: Fournisseur) {
        tache = Task {
            switch await service.voix(f) {
            case .voix(let v, let gardee):
                lignes = MenuMixte.lignesEnLigne([f: v], langue: langue, maintenantMs: Int64(Date().timeIntervalSince1970 * 1000))
                let i = MenuMixte.indexDuChoix(lignes, garde: voixGardee.isEmpty ? nil : voixGardee)
                choisie = i >= 0 ? lignes[i].cle : ""
                if gardee { note = TextesVoix.texte("listeGardee", f) }
            case .echec(let e):
                note = TextesVoix.erreur(e, f)
            }
        }
    }

    private func essayer(_ f: Fournisseur) {
        if lignes.isEmpty {
            tache = Task {
                if case .voix(let v, _) = await service.voix(f) {
                    lignes = MenuMixte.lignesEnLigne([f: v], langue: langue, maintenantMs: Int64(Date().timeIntervalSince1970 * 1000))
                    choisie = lignes.first?.cle ?? ""
                }
                await lireLEssai(f)
            }
        } else {
            tache = Task { await lireLEssai(f) }
        }
    }

    private func lireLEssai(_ f: Fournisseur) async {
        guard let ligne = lignes.first(where: { $0.cle == choisie }) ?? lignes.first else { return }
        enLecture = true
        note = TextesVoix.texte("lectureEnCours", f)
        let r = await service.essayer(f, voix: ligne.id, langue: langue, sortie: lecteur)
        enLecture = false
        switch r {
        case .finie: voixGardee = ligne.cle; note = TextesVoix.texte("essaiReussi")
        case .arretee: note = ""
        case .echec(let e): note = TextesVoix.erreur(e, f)
        }
    }

    // ---- « Oublier ma clé »
    private func oublierLaCle(_ f: Fournisseur) {
        tache?.cancel(); lecteur.couper()
        let ok = service.oublier(f)
        if voixGardee.hasPrefix(f.id + ":") { voixGardee = "" }
        lignes = []; choisie = ""
        aUneCle = service.aUneCle(f)
        note = ok ? TextesVoix.texte("cleOubliee", f) : TextesVoix.texte("oublierEchec")
    }
}
#endif
