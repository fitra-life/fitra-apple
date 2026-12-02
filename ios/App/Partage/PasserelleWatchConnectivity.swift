import FitraCore
import Foundation
import WatchConnectivity

/// Le lien montre ↔ iPhone : WatchConnectivity. La montre n'ouvre aucune connexion réseau « bas niveau » (et le pont réseau ne tourne que sur l'iPhone) : sa
/// conversation avec l'IA de la personne passe par l'iPhone, appli ouverte. Des messages de TEXTES seulement ; rien n'est gardé, rien n'est mis en file :
/// un message qui ne peut pas partir tout de suite échoue (« Ouvre Fitra sur ton iPhone »). Compilé par l'iPhone ET par la montre.
final class PasserelleWatchConnectivity: NSObject, PasserelleMessages, WCSessionDelegate, @unchecked Sendable {
    static let partagee = PasserelleWatchConnectivity()

    private let verrou = NSLock()
    private var abonnes: [UUID: AsyncStream<[String: String]>.Continuation] = [:]

    /// À appeler UNE fois au lancement : le système veut son délégué dès le départ.
    func activer() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    var pairAtteignable: Bool {
        guard WCSession.isSupported() else { return false }
        let session = WCSession.default
        return session.activationState == .activated && session.isReachable
    }

    /// Un message à la fois, avec son accusé de réception : l'ordre est tenu et un échec se voit (la montre dit alors d'ouvrir Fitra).
    func envoyer(_ message: [String: String]) async throws {
        guard pairAtteignable else { throw ErreurPasserelle.nonAtteignable }
        try await withCheckedThrowingContinuation { (suite: CheckedContinuation<Void, any Error>) in
            WCSession.default.sendMessage(message, replyHandler: { _ in suite.resume() }, errorHandler: { _ in suite.resume(throwing: ErreurPasserelle.nonAtteignable) })
        }
    }

    func recus() -> AsyncStream<[String: String]> {
        let identifiant = UUID()
        let (flux, continuation) = AsyncStream<[String: String]>.makeStream(bufferingPolicy: .unbounded)
        verrou.withLock { abonnes[identifiant] = continuation }
        continuation.onTermination = { [weak self] _ in self?.verrou.withLock { self?.abonnes[identifiant] = nil } }
        return flux
    }

    private func diffuser(_ message: [String: String]) {
        let cibles = verrou.withLock { Array(abonnes.values) }
        cibles.forEach { $0.yield(message) }
    }

    // MARK: - WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?) {}

    func sessionReachabilityDidChange(_ session: WCSession) {
        if !session.isReachable { diffuser(MessageMontre.perdu) }       // le lien s'est coupé : une réponse en route est « interrompue »
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        replyHandler([:])                                                 // l'accusé de réception
        diffuser(message.compactMapValues { $0 as? String })
    }

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    #endif
}
