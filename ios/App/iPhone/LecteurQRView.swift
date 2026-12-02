import AVFoundation
import SwiftUI
import UIKit

/// Le lecteur du code de liaison : la caméra, des QR codes SEULEMENT, rien n'est enregistré (ni photo, ni vidéo, ni son). La permission se demande ICI,
/// dans la feuille que la personne ouvre en touchant « Scanner le code » : jamais ailleurs, jamais avant. Le texte lu est donné tel quel (le pont le lit).
struct LecteurQRView: View {
    let surLu: (String) -> Void
    @Environment(\.dismiss) private var fermer
    @State private var message: String?

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                LecteurQRControleur(surLu: surLu, surImpossible: { message = $0 }).ignoresSafeArea()
                Text(message ?? Textes.personneViseLeCode)
                    .multilineTextAlignment(.center)
                    .padding(12)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .padding(16)
            }
            .navigationTitle(Textes.personneScanner)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(Textes.fermer) { fermer() } } }
        }
    }
}

struct LecteurQRControleur: UIViewControllerRepresentable {
    let surLu: (String) -> Void
    let surImpossible: (String) -> Void

    func makeUIViewController(context: Context) -> LecteurQRController { LecteurQRController(surLu: surLu, surImpossible: surImpossible) }
    func updateUIViewController(_ controleur: LecteurQRController, context: Context) {}
}

/// La session de capture, tenue dans une boîte : `startRunning` et `stopRunning` bloquent, on les lance hors du fil principal.
private final class SessionDeCapture: @unchecked Sendable {
    let session = AVCaptureSession()
    private let file = DispatchQueue(label: "life.fitra.app.lecteur-qr")
    func demarrer() { file.async { [session] in if !session.isRunning { session.startRunning() } } }
    func arreter() { file.async { [session] in if session.isRunning { session.stopRunning() } } }
}

final class LecteurQRController: UIViewController, @preconcurrency AVCaptureMetadataOutputObjectsDelegate {
    private let capture = SessionDeCapture()
    private let surLu: (String) -> Void
    private let surImpossible: (String) -> Void
    private var apercu: AVCaptureVideoPreviewLayer?
    private var dejaLu = false

    init(surLu: @escaping (String) -> Void, surImpossible: @escaping (String) -> Void) {
        self.surLu = surLu; self.surImpossible = surImpossible
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            installer()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { accorde in
                Task { @MainActor [weak self] in
                    if accorde { self?.installer() } else { self?.surImpossible(Textes.personneCameraRefusee) }
                }
            }
        default:
            surImpossible(Textes.personneCameraRefusee)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        apercu?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        capture.arreter()
    }

    private func installer() {
        guard let camera = AVCaptureDevice.default(for: .video), let entree = try? AVCaptureDeviceInput(device: camera),
              capture.session.canAddInput(entree)
        else { surImpossible(Textes.personneSansCamera); return }
        capture.session.addInput(entree)
        let sortie = AVCaptureMetadataOutput()
        guard capture.session.canAddOutput(sortie) else { surImpossible(Textes.personneSansCamera); return }
        capture.session.addOutput(sortie)
        sortie.setMetadataObjectsDelegate(self, queue: .main)
        sortie.metadataObjectTypes = [.qr]
        let couche = AVCaptureVideoPreviewLayer(session: capture.session)
        couche.videoGravity = .resizeAspectFill
        couche.frame = view.bounds
        view.layer.addSublayer(couche)
        apercu = couche
        capture.demarrer()
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard !dejaLu, let code = metadataObjects.first as? AVMetadataMachineReadableCodeObject, let texte = code.stringValue else { return }
        dejaLu = true       // un QR vu deux fois n'est donné qu'une
        capture.arreter()
        surLu(texte)
    }
}
