import Foundation
import Observation

/// Ce que l'écran de connexion montre, et ce qu'il peut demander. Il ne décide RIEN : la machine de liaison décide, le pilote exécute,
/// ici on traduit l'état de la machine en un écran, et on lance ou arrête le sondage selon que l'écran est ouvert.
@MainActor @Observable
public final class ModeleConnexion {
    public enum Ecran: Equatable, Sendable {
        case debut
        /// La création du lien est partie : on attend le code.
        case enCours
        /// Le code est affiché ; `expireA` est l'heure de fin du lien (celle que la machine a calculée).
        case code(CodeAffiche)
        /// « Relié au compte …, à ton IA … : c'est bien toi ? »
        case question(String)
        case reliee
        case expire
        case aVerifier
        case revoquee
        /// Après un 429 sur la création : pas avant ce délai.
        case attendre(secondes: Int)
        /// Panne du réseau : jamais une erreur de la personne.
        case horsLigne
        case erreur(Raison)
    }

    public enum Raison: Equatable, Sendable {
        /// 400 : un défaut de l'appli.
        case requeteInvalide
        /// 401 après le seul réessai permis.
        case refuse
        /// Le stockage (Trousseau, fichier) a répondu non.
        case stockage
    }

    /// Le code de revue des boutiques (« J'ai un code de revue ») : ce que montre sa feuille. Il n'existe que pendant l'écran du code.
    public enum EtatRevue: Equatable, Sendable {
        case fermee
        case ouverte
        /// Le code est parti : la réponse est attendue.
        case envoi
        /// Le service a refusé : la phrase est dite, le champ reste ouvert avec ce que la personne a tapé.
        case erreur(ErreurRevue)
    }

    public private(set) var ecran: Ecran = .debut
    public private(set) var revue: EtatRevue = .fermee
    /// Ce que la personne tape dans le champ (rien n'en est gardé ailleurs).
    public var saisieRevue = ""
    /// Vrai quand une panne du réseau a empêché une réponse (« oui » ou « non ») : la question reste posée.
    public private(set) var pannePassagere = false
    /// Le pilote de la liaison, une fois créé (les écrans de la charte et de la suppression s'en servent).
    public var pilote: LiaisonAppareil? { liaison }

    /// Le nom de l'IA, quand la machine le connaît (après l'approbation).
    public private(set) var nomIA: String?
    /// La démonstration des relecteurs se montre SEULEMENT si le compte donne le droit `demo` à cet appareil (même règle qu'Android).
    public private(set) var demoPermise = false

    @ObservationIgnored private let fabrique: @Sendable () throws -> LiaisonAppareil
    @ObservationIgnored private let horloge: any Horloge
    @ObservationIgnored private var liaison: LiaisonAppareil?
    @ObservationIgnored private var sondage: Task<Void, Never>?
    /// Le dernier sondage arrêté : un test peut l'attendre pour VOIR qu'il s'est arrêté (et non qu'il court encore).
    @ObservationIgnored private var sondageArrete: Task<Void, Never>?
    /// L'heure de la dernière lecture de l'état auprès du compte (la sonde de l'ouverture).
    @ObservationIgnored private var derniereSonde: Int64?

    /// Une lecture de l'état au compte à l'ouverture, une par minute au plus : une révocation (le relecteur d'Apple supprime souvent le compte, puis
    /// rouvre l'appli) se voit AVANT le premier message.
    public static let sondeMinSecondes: Int64 = 60

    /// `fabrique` crée le pilote à la première utilisation : si le Trousseau ou le fichier refusent, l'écran le dit au lieu de planter.
    public init(horloge: any Horloge = HorlogeSysteme(), fabrique: @escaping @Sendable () throws -> LiaisonAppareil) {
        self.horloge = horloge
        self.fabrique = fabrique
    }

    // MARK: - ce que l'écran demande

    /// À l'ouverture de l'écran (et quand l'appli revient au premier plan) : l'état enregistré est repris.
    public func ouvrir() async {
        guard let l = liaisonPrete() else { return }
        do { appliquer(try await l.ouvrir()) } catch { ecran = .erreur(.stockage); return }
        // APRÈS l'écran de l'état enregistré (aucune attente à l'écran) : la machine relit l'état au compte, et elle seule décide
        await sonder(l)
    }

    /// La sonde : seulement pour une liaison faite (reliée, à vérifier), une fois par minute au plus ; sans réseau, rien ne change.
    private func sonder(_ l: LiaisonAppareil) async {
        guard ecran == .reliee || ecran == .aVerifier else { return }
        let t = horloge.maintenant()
        if let d = derniereSonde, t - d < Self.sondeMinSecondes { return }
        derniereSonde = t
        if let e = try? await l.verifierEtat() { appliquer(e) }
    }

    /// La conversation a reçu « appareil révoqué » : la machine relit l'état au compte TOUT DE SUITE (sans attendre la minute) et c'est elle qui décide.
    public func revocationAnnoncee() async {
        guard let l = liaison else { return }
        derniereSonde = horloge.maintenant()
        let lu = try? await l.verifierEtat()
        if let lu { appliquer(lu) } else { appliquer(await l.etat()) }
    }

    /// « Relier de nouveau » (l'appareil est révoqué, ou la liaison est à vérifier) : une NOUVELLE paire de clés et un code neuf. Le geste de la personne
    /// est la confirmation que la machine exige.
    public func relierDeNouveau() async {
        guard let l = liaisonPrete() else { return }
        pannePassagere = false
        revue = .fermee; saisieRevue = ""
        ecran = .enCours
        do {
            if let code = try await l.relierDeNouveau(confirme: true) {
                ecran = .code(code)
                demarrerLeSondage()
            } else {
                appliquer(await l.etat())
            }
        } catch let e as ErreurLiaison {
            ecran = await ecranApres(e, l)
        } catch {
            ecran = .erreur(.stockage)
        }
    }

    /// « Relier mon IA » : demande un code au service.
    public func relier() async {
        guard let l = liaisonPrete() else { return }
        pannePassagere = false
        revue = .fermee; saisieRevue = ""
        ecran = .enCours
        do {
            let code = try await l.demanderCode()
            ecran = .code(code)
            demarrerLeSondage()
        } catch let e as ErreurLiaison {
            ecran = await ecranApres(e, l)
        } catch {
            ecran = .erreur(.stockage)
        }
    }

    // MARK: - le code de revue des boutiques

    /// La feuille du code de revue est ouverte : seulement tant qu'un code est affiché (si l'écran change, par exemple quand le sondage conclut, elle se ferme).
    public var revueOuverte: Bool {
        get {
            guard case .code = ecran else { return false }
            return revue != .fermee
        }
        set { if newValue { ouvrirLaRevue() } else { fermerLaRevue() } }
    }

    /// « J'ai un code de revue » : le champ s'ouvre. Rien ne part.
    public func ouvrirLaRevue() {
        guard case .code = ecran, revue == .fermee else { return }
        revue = .ouverte
    }

    /// Le champ se ferme (pas pendant l'envoi : la réponse est attendue).
    public func fermerLaRevue() {
        guard revue != .envoi else { return }
        revue = .fermee
    }

    /// « Valider » : le code tapé (sans les espaces autour) part au service, SIGNÉ par le lien. Au succès, on revient au sondage habituel, qui reçoit
    /// l'approbation et mène à « c'est bien toi ? », puis à l'écran « relié », comme une approbation par Mon espace. Pour chaque refus, une phrase, et le champ reste ouvert
    /// avec le code tapé. Un champ vide n'envoie rien.
    public func validerLaRevue() async {
        let code = saisieRevue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard case .code = ecran, let l = liaison, !code.isEmpty, revue != .envoi else { return }
        revue = .envoi
        do {
            try await l.envoyerRevue(code: code)
            revue = .fermee
            saisieRevue = ""
        } catch let e as ErreurRevue {
            revue = .erreur(e)
        } catch {
            revue = .erreur(.indisponible)
        }
        // Ce que la machine a décidé (410 : le code est expiré ; deux 401 : liaison à vérifier) se voit tout de suite ; sinon le sondage, s'il s'était arrêté, reprend.
        let etat = await l.etat()
        if etat.phase != .codeAffiche { appliquer(etat) } else if sondage == nil { demarrerLeSondage() }
    }

    /// « Oui, c'est moi » ou « Non » à la question.
    public func repondre(oui: Bool) async {
        guard let l = liaison else { return }
        pannePassagere = false
        do {
            appliquer(try await l.repondre(oui: oui))
        } catch ErreurLiaison.indisponible {
            pannePassagere = true       // la question reste posée
        } catch let e as ErreurLiaison {
            ecran = await ecranApres(e, l)
        } catch {
            ecran = .erreur(.stockage)
        }
    }

    /// L'écran se ferme : le sondage s'arrête (il reprendra à la réouverture, l'état est enregistré).
    public func quitterLEcran() {
        sondage?.cancel()
        sondageArrete = sondage
        sondage = nil
    }

    /// Pour les tests : attend que le sondage soit fini.
    public func attendreLeSondage() async { await (sondage ?? sondageArrete)?.value }

    /// L'écran « Supprimer mon compte » : il a besoin du pilote et du nom de l'IA (pas avant le premier geste).
    public func modeleSuppression(verrou: any VerrouLocal) -> ModeleSuppression? {
        guard let l = liaison else { return nil }
        return ModeleSuppression(liaison: l, nomIA: nomIA, verrou: verrou)
    }

    /// « Délier cet appareil » est offert quand il y a une liaison à défaire : reliée, à vérifier ou révoquée (même quand la charte bloque le reste).
    public var peutDelier: Bool {
        switch ecran {
        case .reliee, .aVerifier, .revoquee: liaison != nil
        default: false
        }
    }

    /// L'écran « Délier cet appareil » : il relit l'état de la liaison après chaque geste, pour que l'écran dessous dise la vérité. `effacerAussi` :
    /// ce que l'appli garde ailleurs (l'accord donné à l'IA tierce), effacé seulement quand la liaison l'est.
    public func modeleDeliaison(effacerAussi: @escaping @Sendable () -> Void = {}) -> ModeleDeliaison? {
        guard peutDelier, let l = liaison else { return nil }
        return ModeleDeliaison(liaison: l, effacerAussi: effacerAussi, apres: { [weak self] in await self?.ouvrir() })
    }

    /// Les secondes qui restent avant la fin du lien.
    public func resteSecondes(_ code: CodeAffiche) -> Int { max(0, Int(code.expireA - horloge.maintenant())) }

    // MARK: - la traduction de l'état de la machine en écran

    public static func ecran(de etat: EtatMachine) -> Ecran {
        switch etat.phase {
        case .sansLien, .deliee: return .debut
        case .demandeEnCours: return .enCours
        case .codeAffiche:
            guard let code = etat.codeCourt else { return .debut }
            return .code(CodeAffiche(code: code, expireA: etat.lienFin))
        case .lienExpire: return .expire
        case .enAttenteDeConfirmation: return .question(MachineLiaison.question(etat))
        case .reliee: return .reliee
        case .aVerifier: return .aVerifier
        case .revoquee: return .revoquee
        }
    }

    // MARK: - le détail

    private func liaisonPrete() -> LiaisonAppareil? {
        if let l = liaison { return l }
        do {
            let l = try fabrique()
            liaison = l
            return l
        } catch {
            ecran = .erreur(.stockage)
            return nil
        }
    }

    private func appliquer(_ etat: EtatMachine) {
        // l'ancien nom ne reste pas quand il n'y a plus de liaison (délié, ou jamais relié)
        nomIA = [.sansLien, .deliee].contains(etat.phase) ? nil : (etat.iaNom ?? nomIA)
        demoPermise = etat.demo
        ecran = Self.ecran(de: etat)
        if case .code = ecran, sondage == nil { demarrerLeSondage() }
    }

    private func demarrerLeSondage() {
        sondage?.cancel()
        guard let l = liaison else { return }
        sondage = Task { [weak self] in
            do {
                let etat = try await l.attendreApprobation()
                self?.finDuSondage(etat)
            } catch is CancellationError {
                // l'écran s'est fermé : rien à montrer
            } catch {
                self?.ecran = .erreur(.stockage)
            }
        }
    }

    private func finDuSondage(_ etat: EtatMachine) {
        sondage = nil
        nomIA = etat.iaNom ?? nomIA
        demoPermise = etat.demo
        ecran = Self.ecran(de: etat)
    }

    private func ecranApres(_ erreur: ErreurLiaison, _ l: LiaisonAppareil) async -> Ecran {
        switch erreur {
        case .attendre(let secondes): return .attendre(secondes: secondes)
        case .requeteInvalide: return .erreur(.requeteInvalide)
        case .refuse: return .erreur(.refuse)
        case .indisponible: return .horsLigne
        case .etatIncompatible, .nonConfirmee, .revoque: return Self.ecran(de: await l.etat())
        }
    }
}
