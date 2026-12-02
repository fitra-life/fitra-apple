import AVFoundation
import FitraCore
import SwiftUI
import UIKit
import WebKit

// LA COQUILLE DU COCKPIT (spec-coquille-cockpit-mobile.md, colonne iPhone du §3) : le cockpit épuré du Mac de la personne, dans un WKWebView, à travers le
// mandataire du pont (http://127.0.0.1:<port>). Cette vue N'APPLIQUE que les décisions de FitraCore (Coquille.swift) ; chaque règle a sa garde de test
// (CoquilleSourcesTests). La page et son menu viennent du Mac : la page construit elle-même son menu (GET /api/interface, badges.js), l'appli ne cache
// aucune page et n'en ajoute aucune. AUCUN pont JavaScript : aucun gestionnaire de messages, aucun script injecté.

/// Efface les cookies, le cache et le stockage de la WebView (le magasin PERSISTANT de l'appli : le localStorage des pages en a besoin, les pages du cockpit
/// sont en no-store). Appelé au déliement de l'ordinateur, au déliement de l'appareil, à la demande de suppression du compte et à la révocation.
struct NettoyeurWebKit: NettoyeurDuWeb {
    func effacer() async { await Self.effacerLeMagasin() }

    /// Le magasin se manipule sur le fil principal : TOUT ce qu'il garde (cookies, cache, localStorage, IndexedDB…), depuis toujours.
    @MainActor private static func effacerLeMagasin() async {
        await WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }

    /// Depuis un geste synchrone (« Délier cet appareil ») : l'effacement part en tâche.
    static func effacerEnFond() { Task { @MainActor in await NettoyeurWebKit().effacer() } }
}

struct CoquilleView: View {
    @State var modele: ModeleCoquille
    let personne: ModelePersonne
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var fermer
    @State private var lienExterne: URL?
    @State private var telecharge: FichierTelecharge?

    var body: some View {
        NavigationStack {
            Group {
                switch modele.ecran {
                case .ouverte(let origine, let requete, let chargement):
                    WebCockpit(origine: origine, requete: requete, chargement: chargement, modele: modele,
                               lienExterne: { lienExterne = $0 }, telecharge: { telecharge = FichierTelecharge(url: $0) })
                        .ignoresSafeArea(edges: .bottom)
                case .verrouDuCockpit:
                    // le verrou d'empreinte du cockpit, ouvert en NATIF : aucune page avant lui
                    VerrouCockpitView(modele: modele, personne: personne)
                case .fermee, .enPause:
                    ProgressView()
                case .retourALaLiaison:
                    // l'écran NATIF de liaison : la coquille se ferme (un 401 du mandataire, un pont perdu, le déliement)
                    ProgressView().task { fermer() }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(Textes.fermer) { fermer() } } }
        }
        .task { modele.ouvrir() }
        .onChange(of: phase) { _, nouvelle in
            // l'arrière-plan : la page en pause (le pont se ferme, le SSE coupe) ; au retour : la reconnexion du pont (l'appli la fait, avec le verrou) PUIS
            // un nouvel amorçage et le rechargement
            switch nouvelle {
            case .background: modele.passerEnArrierePlan()
            case .active: Task { await modele.revenirAuPremierPlan { await personne.attendreLePont() } }
            default: break
            }
        }
        .confirmationDialog(Textes.coquilleLienExterne, isPresented: Binding(get: { lienExterne != nil }, set: { if !$0 { lienExterne = nil } }),
                            titleVisibility: .visible, presenting: lienExterne) { url in
            Button(Textes.coquilleOuvrirLeLien) { UIApplication.shared.open(url); lienExterne = nil }
            Button(Textes.annuler, role: .cancel) { lienExterne = nil }
        } message: { url in
            Text(url.host() ?? "")
        }
        .sheet(item: $telecharge) { f in PartageDuFichier(url: f.url) }
    }
}

/// Un fichier téléchargé par une page de l'origine, rangé dans le dossier de l'appli, à sauver où la personne veut (la feuille de partage du système).
struct FichierTelecharge: Identifiable {
    let id = UUID()
    let url: URL
}

struct PartageDuFichier: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

/// Le WKWebView lui-même : une configuration fermée, puis un délégué qui ne fait qu'appliquer FitraCore.
struct WebCockpit: UIViewRepresentable {
    let origine: OrigineDuMandataire
    let requete: RequeteHttp
    let chargement: Int
    let modele: ModeleCoquille
    let lienExterne: (URL) -> Void
    let telecharge: (URL) -> Void

    func makeCoordinator() -> Coordinateur { Coordinateur(self) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()                           // persistant (le localStorage des pages) ; effacé au déliement
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        let vue = WKWebView(frame: .zero, configuration: configuration)
        #if DEBUG
        vue.isInspectable = true
        #else
        vue.isInspectable = false                                             // pas de débogage en sortie
        #endif
        vue.navigationDelegate = context.coordinator
        vue.uiDelegate = context.coordinator
        vue.allowsLinkPreview = false
        return vue
    }

    func updateUIView(_ vue: WKWebView, context: Context) {
        context.coordinator.parent = self
        guard context.coordinator.dernierChargement != chargement, let url = origine.url(requete.chemin) else { return }
        context.coordinator.dernierChargement = chargement
        // l'AMORÇAGE : la requête porte X-Fitra-Pont, pour que le Set-Cookie du mandataire aille dans le magasin de CETTE WebView ; jamais le jeton dans l'adresse
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
        for (cle, valeur) in requete.enTetes { r.setValue(valeur, forHTTPHeaderField: cle) }
        vue.load(r)
    }

    static func dismantleUIView(_ vue: WKWebView, coordinator: Coordinateur) {
        vue.stopLoading()
        vue.navigationDelegate = nil
        vue.uiDelegate = nil
    }

    @MainActor
    final class Coordinateur: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
        var parent: WebCockpit
        var dernierChargement = 0
        private var telechargements: [ObjectIdentifier: URL] = [:]

        init(_ parent: WebCockpit) { self.parent = parent }

        // MARK: - une seule origine ; un lien d'ailleurs, seulement par un geste, après confirmation

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, preferences: WKWebpagePreferences) async
            -> (WKNavigationActionPolicy, WKWebpagePreferences) {
            if action.shouldPerformDownload {
                return (PolitiqueDesTelechargements.accepter(action.request.url, origine: parent.origine) ? .download : .cancel, preferences)
            }
            let decision = PolitiqueDeNavigation.decider(action.request.url, origine: parent.origine,
                                                         cadrePrincipal: action.targetFrame?.isMainFrame ?? true,
                                                         parLeGeste: action.navigationType == .linkActivated, nouvelleFenetre: false)
            switch decision {
            case .autoriser: return (.allow, preferences)
            case .lienExterne(let url): parent.lienExterne(url); return (.cancel, preferences)
            case .refuser, .chargerIci: return (.cancel, preferences)
            }
        }

        /// Le cadre principal : un 401 du mandataire (`jeton_pont`) ramène à l'écran natif de liaison, un 401 X-Verrou au verrou natif ; un fichier à
        /// télécharger part en téléchargement.
        func webView(_ webView: WKWebView, decidePolicyFor reponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            let http = reponse.response as? HTTPURLResponse
            if reponse.isForMainFrame, let http {
                // un 401 X-Verrou vient du COCKPIT (sa session) : le verrou natif ; tout autre 401 vient du mandataire : la liaison
                parent.modele.reponseDuCadrePrincipal(url: http.url, statut: http.statusCode, xVerrou: http.value(forHTTPHeaderField: "X-Verrou") == "1")
            }
            let piece = (http?.value(forHTTPHeaderField: "Content-Disposition") ?? "").lowercased().hasPrefix("attachment")
            if piece || !reponse.canShowMIMEType {
                return PolitiqueDesTelechargements.accepter(reponse.response.url, origine: parent.origine) ? .download : .cancel
            }
            return .allow
        }

        // MARK: - jamais de deuxième fenêtre

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            let decision = PolitiqueDeNavigation.decider(action.request.url, origine: parent.origine, cadrePrincipal: true,
                                                         parLeGeste: action.navigationType == .linkActivated || action.navigationType == .other,
                                                         nouvelleFenetre: true)
            switch decision {
            case .chargerIci: webView.load(action.request)
            case .lienExterne(let url): parent.lienExterne(url)
            case .autoriser, .refuser: break
            }
            return nil
        }

        // MARK: - la caméra et le micro : seulement pour l'origine, seulement si le système les a accordés ; le micro n'est pas déclaré

        // le NOM ASYNC exact du SDK (WK_SWIFT_ASYNC_NAME) : sous un autre nom, la méthode ne serait jamais appelée (avertissement « nearly matches »)
        func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo,
                     type: WKMediaCaptureType) async -> WKPermissionDecision {
            let demande: DemandeDeMedia
            switch type {
            case .camera: demande = .camera
            case .microphone: demande = .micro
            case .cameraAndMicrophone: demande = .cameraEtMicro
            @unknown default: return .deny
            }
            var camera = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
            if !camera, demande != .micro, AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                camera = await AVCaptureDevice.requestAccess(for: .video)        // la fenêtre du SYSTÈME, avec la phrase d'Info.plist
            }
            let microDeclare = Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil
            let micro = microDeclare && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            let oui = PolitiqueDesMedias.accorder(demande, schema: origin.protocol, hote: origin.host, port: origin.port, origine: parent.origine,
                                                  cameraAccordee: camera, microAccorde: micro, microDeclare: microDeclare)
            return oui ? .grant : .deny
        }

        // MARK: - les téléchargements : rangés dans le dossier de l'appli, puis sauvés par la personne

        func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
        func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }

        func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
            guard PolitiqueDesTelechargements.accepter(response.url, origine: parent.origine) else { return nil }
            let dossier = FileManager.default.temporaryDirectory.appendingPathComponent("fitra-telechargements", isDirectory: true)
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            try? FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
            let url = dossier.appendingPathComponent(PolitiqueDesTelechargements.nom(suggere: suggestedFilename))
            telechargements[ObjectIdentifier(download)] = url
            return url
        }

        func downloadDidFinish(_ download: WKDownload) {
            if let url = telechargements.removeValue(forKey: ObjectIdentifier(download)) { parent.telecharge(url) }
        }

        func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
            telechargements.removeValue(forKey: ObjectIdentifier(download))
        }

        /// Le contenu web a été tué par iOS (mémoire) : on recharge, sans rien demander d'autre.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }
    }
}
