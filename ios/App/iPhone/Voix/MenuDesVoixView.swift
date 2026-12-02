import AVFoundation
import SwiftUI
import FitraCore

/// « Délier cet appareil », la révocation et la suppression du compte : tout ce que les voix en ligne ont rangé est effacé (la clé, l'accord, la liste, au
/// Trousseau, et le choix d'une voix en ligne). Branché dans ConnexionView et SuppressionView (décision de la coordination). Dans l'App Store, il n'y a aucune voix
/// en ligne : seul le choix d'une voix en ligne qui traînerait est oublié.
enum OubliDesVoix {
    @discardableResult static func toutOublier() -> Bool {
        var ok = true
        #if DEVELOPPEUR
        ok = ServiceVoixEnLigne.duTelephone().oublierTout()
        ok = (try? RangementVoixTrousseau().toutEffacer()) != nil || ok
        #endif
        let d = UserDefaults.standard
        if let g = d.string(forKey: "voix_choisie"), !g.hasPrefix(MenuDesVoixLocales.prefixe) { d.removeObject(forKey: "voix_choisie") }
        return ok
    }
}

/// Le MENU DÉROULANT des voix de l'iPhone (voix-design.md §4), construit À L'EXÉCUTION à chaque ouverture.
/// - App Store : SEULEMENT les voix de l'APPAREIL (`AVSpeechSynthesisVoice.speechVoices()`, filtrées par langue, hors ligne). Aucune voix en ligne, aucune
///   clé, aucun guide (consigne du propriétaire : Apple refuse une clé d'API à saisir).
/// - Variante Développeur (DEVELOPPEUR) : en plus, les voix de chaque fournisseur PRÊT, lues par son API, et « Ajouter une voix en ligne… » qui ouvre le guide.
/// Le choix gardé est une clé du menu (« locale:<identifiant> », ou « elevenlabs:<id> » sous DEVELOPPEUR), jamais une clé d'API. NON ESSAYÉ sur un iPhone.
struct MenuDesVoixView: View {
    let langue: String
    let texteALire: () -> String?

    /// Une ligne du menu : `cle` (ce qu'on garde), son libellé ; `local` : l'identifiant d'une voix de l'appareil, sinon nil.
    struct Ligne: Equatable { let cle: String; let libelle: String; let local: String? }

    @State private var lignes: [Ligne] = []
    @State private var selection = ""
    @State private var note = ""
    @State private var synthese = AVSpeechSynthesizer()
    @AppStorage("voix_choisie") private var voixGardee = ""
    #if DEVELOPPEUR
    static let ligneAjouter = "fitra.voix.ajouter"
    @State private var guide = false
    @State private var tache: Task<Void, Never>?
    @State private var lecteur = LecteurPcmApple()
    private let service = ServiceVoixEnLigne.duTelephone()
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Picker(TextesVoixLocales.voix, selection: $selection) {
                    ForEach(lignes, id: \.cle) { Text($0.libelle).tag($0.cle) }
                    #if DEVELOPPEUR
                    Text(TextesVoix.texte("ajouter")).tag(Self.ligneAjouter)
                    #endif
                }
                Button(TextesVoixLocales.lireReponse) { lire() }.disabled(lignes.isEmpty)
            }
            if !note.isEmpty { Text(note).font(.footnote).foregroundStyle(.secondary) }
        }
        .task { await relire() }
        .onChange(of: selection) { _, nouvelle in
            #if DEVELOPPEUR
            if nouvelle == Self.ligneAjouter { guide = true; selection = choixGarde(); return }
            #endif
            if !nouvelle.isEmpty { voixGardee = nouvelle }
        }
        #if DEVELOPPEUR
        .sheet(isPresented: $guide, onDismiss: { Task { await relire() } }) {
            NavigationStack { VoixEnLigneView(service: service, langue: langue) }
        }
        #endif
        .onDisappear { arreterTout() }
    }

    /// À l'ouverture : les voix de l'appareil (et, sous DEVELOPPEUR, la liste relue de chaque fournisseur prêt).
    private func relire() async {
        let appareil = AVSpeechSynthesisVoice.speechVoices()
        let decrites = appareil.map { VoixLocaleDecrite(nom: $0.identifier, langue: $0.language, qualite: $0.quality.rawValue) }
        let noms = Dictionary(appareil.map { ($0.identifier, $0.name) }, uniquingKeysWith: { a, _ in a })
        var nouvelles = MenuDesVoixLocales.construire(decrites, langue: langue) { noms[$0.nom] ?? $0.nom }
            .map { Ligne(cle: MenuDesVoixLocales.prefixe + $0.nom, libelle: $0.libelle, local: $0.nom) }
        #if DEVELOPPEUR
        var enLigne: [Fournisseur: [VoixEnLigne]] = [:]
        var n = ""
        for f in service.prets() {
            switch await service.voix(f) {
            case .voix(let v, let gardee): enLigne[f] = v; if gardee { n = TextesVoix.texte("listeGardee", f) }
            case .echec(let e): n = TextesVoix.erreur(e, f)
            }
        }
        nouvelles += MenuMixte.lignesEnLigne(enLigne, langue: langue, maintenantMs: Int64(Date().timeIntervalSince1970 * 1000)).map { Ligne(cle: $0.cle, libelle: $0.libelle, local: nil) }
        note = n
        #endif
        lignes = nouvelles
        selection = choixGarde()
    }

    private func choixGarde() -> String {
        guard !lignes.isEmpty else { return "" }
        let garde = voixGardee.isEmpty ? nil : (voixGardee.contains(":") ? voixGardee : MenuDesVoixLocales.prefixe + voixGardee)
        return lignes.first { $0.cle == garde }?.cle ?? lignes[0].cle
    }

    private func lire() {
        guard let texte = texteALire(), !texte.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let l = lignes.first(where: { $0.cle == selection }) else { return }
        #if DEVELOPPEUR
        // une voix EN LIGNE : par SON fournisseur, avec la clé de la personne, en flux ; rien ne part sans l'accord (le service le garantit)
        if l.local == nil, let deux = l.cle.firstIndex(of: ":"), let f = Fournisseur.parId(String(l.cle[..<deux])) {
            let id = String(l.cle[l.cle.index(after: deux)...])
            tache?.cancel()
            tache = Task { if case .echec(let e) = await service.lire(f, voix: id, texte: texte, langue: langue, sortie: lecteur) { note = TextesVoix.erreur(e, f) } }
            return
        }
        #endif
        guard let id = l.local, let voix = AVSpeechSynthesisVoice(identifier: id) else { return }
        let u = AVSpeechUtterance(string: texte)
        u.voice = voix
        synthese.stopSpeaking(at: .immediate)
        synthese.speak(u)
    }

    private func arreterTout() {
        synthese.stopSpeaking(at: .immediate)
        #if DEVELOPPEUR
        tache?.cancel(); lecteur.couper()
        #endif
    }
}
