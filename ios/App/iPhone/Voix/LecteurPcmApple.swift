// Compilé SEULEMENT dans la variante Développeur : l'App Store n'a aucune voix en ligne à clé (consigne du propriétaire).
#if DEVELOPPEUR
import AVFoundation
import FitraCore

/// Le son en FLUX sur l'iPhone : chaque morceau de PCM (16 bits signés, petit-boutiste, mono) est converti et programmé dans un `AVAudioPlayerNode` dès qu'il
/// arrive. La fin ne bloque rien : le moteur s'arrête quand le dernier morceau programmé a été joué. « Arrêter » (`couper`) coupe tout de suite.
/// NON ESSAYÉ sur un iPhone (aucun appareil ce soir) : seule la conversion est éprouvée par les tests du paquet.
final class LecteurPcmApple: SortieSon, @unchecked Sendable {
    private final class Session: @unchecked Sendable {
        let moteur = AVAudioEngine()
        let noeud = AVAudioPlayerNode()
        let format: AVAudioFormat
        private let verrou = NSLock()
        private var enAttente = 0
        private var finDemandee = false
        private var arretee = false

        init?(frequence: Int) {
            guard let f = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(frequence), channels: 1, interleaved: false) else { return nil }
            format = f
            moteur.attach(noeud)
            moteur.connect(noeud, to: moteur.mainMixerNode, format: f)
            do { try moteur.start() } catch { return nil }
            noeud.play()
        }

        func programmer(_ pcm: Data) {
            let n = pcm.count / 2
            guard n > 0, let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)), let canal = b.floatChannelData?[0] else { return }
            b.frameLength = AVAudioFrameCount(n)
            pcm.withUnsafeBytes { brut in
                for i in 0..<n { canal[i] = Float(Int16(bitPattern: UInt16(brut[2 * i]) | (UInt16(brut[2 * i + 1]) << 8))) / 32_768 }
            }
            let ok = verrou.withLock { () -> Bool in if arretee { return false }; enAttente += 1; return true }
            guard ok else { return }
            noeud.scheduleBuffer(b) { [weak self] in self?.unDeMoins() }
        }

        private func unDeMoins() {
            let arreter = verrou.withLock { () -> Bool in enAttente -= 1; return finDemandee && enAttente <= 0 && !arretee }
            if arreter { arreterLeMoteur() }
        }

        func finir() {
            let arreter = verrou.withLock { () -> Bool in finDemandee = true; return enAttente <= 0 && !arretee }
            if arreter { arreterLeMoteur() }
        }

        func arreterLeMoteur() {
            let deja = verrou.withLock { () -> Bool in let d = arretee; arretee = true; return d }
            guard !deja else { return }
            noeud.stop(); moteur.stop()
        }
    }

    private let verrou = NSLock()
    private var session: Session?

    func debut(frequence: Int) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        let nouvelle = Session(frequence: frequence)
        let ancienne = verrou.withLock { () -> Session? in let a = session; session = nouvelle; return a }
        ancienne?.arreterLeMoteur()
    }

    func jouer(_ pcm: Data) { verrou.withLock { session }?.programmer(pcm) }
    func fin() { verrou.withLock { session }?.finir() }
    /// « Arrêter » : tout de suite, sans finir ce qui est programmé.
    func couper() { verrou.withLock { session }?.arreterLeMoteur() }
}
#endif
