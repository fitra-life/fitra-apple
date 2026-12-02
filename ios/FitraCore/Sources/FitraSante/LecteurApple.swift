#if os(iOS) || os(watchOS)
import AVFoundation
import FitraCore
import Foundation
import HealthKit
import UserNotifications
#if os(iOS)
import UIKit
#endif

/// HORS V1 (décision du propriétaire : la v1 est SANS HealthKit) : cette cible `FitraSante` n'est PAS un produit du paquet, ni l'iPhone
/// ni la montre ne la lient ; elle est gardée pour la version de la Sàrl. Le test `SansSanteTests` le vérifie.
///
/// Le lecteur du vrai système (iPhone, iPad, Apple Watch). Mince à dessein : il LIT et range dans un
/// `ProfilAppareil` ; toute la décision est dans `Evaluateur`, qui se teste sans appareil.
///
/// Il ne DEMANDE jamais rien : pas de fenêtre d'autorisation ici, seulement l'état déjà connu du système.
/// v1 : ni la position (CoreLocation) ni le mouvement (CoreMotion) ne sont lus, ni même touchés : ils sont exclus
/// (décision, session du compte), donc l'appli n'a pas non plus à déclarer leurs phrases d'usage à Apple.
/// NON ESSAYÉ sur appareil (voir le rapport) : seulement compilé et lancé sur simulateur.
public struct LecteurApple: LecteurSysteme {
    public init() {}

    public func profil() async -> ProfilAppareil {
        var materiel: Set<Capteur> = []
        var autorisations: [Autorisation: EtatAutorisation] = [:]
        var lectures: [Capteur: ResultatLecture] = [:]

        // Chronomètre de diagnostic : avec la variable FITRA_CHRONO, chaque étape dit combien de temps elle a pris.
        let chrono = ProcessInfo.processInfo.environment["FITRA_CHRONO"] != nil
        var depuis = ContinuousClock.now
        func marque(_ etape: String) {
            guard chrono else { return }
            let maintenant = ContinuousClock.now
            // Sur la sortie d'erreur : elle n'est pas tamponnée, la ligne sort tout de suite même si l'appli est tuée.
            FileHandle.standardError.write(Data("FITRA_CHRONO \(etape) : \(maintenant - depuis)\n".utf8))
            depuis = maintenant
        }

        // Micro.
        if AVAudioSession.sharedInstance().isInputAvailable { materiel.insert(.micro) }
        marque("micro (entrée disponible)")
        autorisations[.micro] = etatMicro()
        marque("micro (autorisation)")

        // Notifications : on ne lit que dans une vraie appli (le centre de notifications exige un paquet d'appli).
        autorisations[.notifications] = await etatNotifications()
        marque("notifications")

        // Santé (HealthKit).
        let santeDisponible = HKHealthStore.isHealthDataAvailable()
        if santeDisponible {
            let (a, l) = await lireSante()
            autorisations.merge(a) { _, nouveau in nouveau }
            lectures.merge(l) { _, nouveau in nouveau }
        }
        marque("santé")

        #if os(iOS)
        // La caméra n'est PAS lue : elle est cachée dans cette version, et toucher à ses API oblige à déclarer
        // une phrase d'usage de la caméra à Apple pour rien. Quand elle sortira, on l'ajoutera ici.
        let forme: FormeAppareil = await MainActor.run { UIDevice.current.userInterfaceIdiom == .pad ? .tablette : .telephone }
        #else
        let forme = FormeAppareil.montre
        #endif

        return ProfilAppareil(
            nom: "appareil", forme: forme, versionMajeure: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
            sante: santeDisponible ? .disponible : .absent, capteursMateriel: materiel, autorisations: autorisations,
            lectures: lectures, montreJumelee: nil)   // nil : WatchConnectivity n'est pas activé ici (voir le rapport)
    }

    // MARK: - Santé

    /// Pour chaque type : l'état de la demande (jamais faite, ou déjà faite), puis, si elle a été faite,
    /// UNE lecture d'un échantillon pour savoir si des données arrivent.
    private func lireSante() async -> ([Autorisation: EtatAutorisation], [Capteur: ResultatLecture]) {
        let types: [(Capteur, Autorisation, HKSampleType)] = [
            (.pas, .activite, HKQuantityType(.stepCount)),
            (.frequenceCardiaque, .coeur, HKQuantityType(.heartRate)),
            (.coeurRepos, .coeurRepos, HKQuantityType(.restingHeartRate)),
            (.oxygene, .oxygene, HKQuantityType(.oxygenSaturation)),
            (.sommeil, .sommeil, HKCategoryType(.sleepAnalysis))
        ]
        let magasin = HKHealthStore()
        var autorisations: [Autorisation: EtatAutorisation] = [:]
        var lectures: [Capteur: ResultatLecture] = [:]
        for (capteur, autorisation, type) in types {
            let statut = try? await magasin.statusForAuthorizationRequest(toShare: [], read: [type])
            switch statut {
            case .shouldRequest:
                autorisations[autorisation] = .nonDemandee
                lectures[capteur] = .jamaisLue
            case .unnecessary:
                // La fenêtre a déjà été montrée. iOS ne dit PAS si la lecture est accordée : seules les données le disent.
                autorisations[autorisation] = .nonVerifiable
                lectures[capteur] = await uneLecture(type, magasin)
            default:
                autorisations[autorisation] = .nonVerifiable   // inconnu, ou le système a refusé de répondre
                lectures[capteur] = .jamaisLue
            }
        }
        return (autorisations, lectures)
    }

    private func uneLecture(_ type: HKSampleType, _ magasin: HKHealthStore) async -> ResultatLecture {
        let requete = HKSampleQueryDescriptor(predicates: [.sample(type: type)], sortDescriptors: [], limit: 1)
        guard let echantillons = try? await requete.result(for: magasin) else { return .jamaisLue }
        return echantillons.isEmpty ? .vide : .donnees
    }

    // MARK: - Micro et notifications

    private func etatMicro() -> EtatAutorisation {
        // AVAudioApplication existe depuis iOS 17 et watchOS 10 (nos versions minimales) : une seule écriture.
        switch AVAudioApplication.shared.recordPermission {
        case .undetermined: return .nonDemandee
        case .denied: return .refusee
        case .granted: return .accordee
        @unknown default: return .nonVerifiable
        }
    }

    private func etatNotifications() async -> EtatAutorisation {
        guard Bundle.main.bundlePath.hasSuffix(".app") else { return .nonVerifiable }
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: return .nonDemandee
        case .denied: return .refusee
        case .authorized, .provisional, .ephemeral: return .accordee
        @unknown default: return .nonVerifiable
        }
    }

}
#endif
