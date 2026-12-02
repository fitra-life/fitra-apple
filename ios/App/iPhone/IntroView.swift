import AVFoundation
import FitraCore
import SwiftUI
import UIKit

/// L'INTRO de la première ouverture (décision du propriétaire) : la même que celle du site. Le mot Fitra naît d'un pouls
/// d'électrocardiogramme, le cœur du logo bat, la phrase arrive, puis le cœur s'ouvre en rond sur l'accueil. Toute la décision et tout le
/// mouvement sont dans FitraCore (ScenarioIntro, PremiereOuverture, EtatSon, ChoixLangue : testés contre le code du site) ; ici on dessine.
///
/// UN point d'accroche : `RacineView().introDeLaPremiereOuverture()` (FitraApp.swift). L'intro se pose PAR-DESSUS l'accueil, une seule fois.
///  - Elle se passe par le bouton « Passer » ; un toucher ailleurs ne la passe pas (choix du propriétaire).
///  - Réduire les animations : la version calme, le logo et la phrase, un fondu d'une seconde, sans mouvement ni son.
///  - Le son : intro-coeur.m4a, rendu par la chaîne du site ; session audio « ambient » : le mode silencieux le fait taire, la musique de la
///    personne continue ; un bouton couper/activer.
///  - VoiceOver lit la phrase ; l'accueil dessous est caché à VoiceOver tant que le voile est là.
struct IntroDeLaPremiereOuverture: ViewModifier {
    @State private var mode: ModeIntro = DebutDeLIntro.mode
    @AppStorage(LangueDeLAppli.cle) private var cleLangue = ReglageLangue.automatique.cle

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(mode != .aucune)
            .overlay {
                if mode != .aucune {
                    IntroView(mode: mode, langue: LangueDeLAppli.effective(.depuisCle(cleLangue))) { mode = .aucune }
                }
            }
    }
}

extension View {
    /// Le point d'accroche de l'intro, sur la vue racine de l'appli.
    func introDeLaPremiereOuverture() -> some View { modifier(IntroDeLaPremiereOuverture()) }
}

/// La décision, prise UNE fois par lancement (le drapeau est posé avant de montrer l'intro).
@MainActor
enum DebutDeLIntro {
    static let mode: ModeIntro = {
        #if DEBUG
        // en essai seulement (captures) : `-intro rejouer` oublie le drapeau, `-intro calme` force la version calme
        if ArgumentsEssai.argument("-intro") != nil { UserDefaults.standard.removeObject(forKey: DrapeauUserDefaults.cle) }
        let reduit = UIAccessibility.isReduceMotionEnabled || ArgumentsEssai.argument("-intro") == "calme"
        #else
        let reduit = UIAccessibility.isReduceMotionEnabled
        #endif
        return PremiereOuverture.decider(DrapeauUserDefaults(), mouvementReduit: reduit)
    }()
}

/// Le drapeau « l'intro est déjà vue », dans les préférences de l'appli.
struct DrapeauUserDefaults: DrapeauIntro {
    static let cle = "fitra.intro.vue"
    func dejaVue() -> Bool { UserDefaults.standard.bool(forKey: Self.cle) }
    func marquerVue() { UserDefaults.standard.set(true, forKey: Self.cle) }
}

/// Le réglage « Langue » (Automatique / Français / English / العربية), gardé sur le téléphone. En Automatique : les langues préférées
/// (la langue de l'appli choisie dans Réglages y vient en premier) puis la région de l'appareil, par la règle pure ChoixLangue.
enum LangueDeLAppli {
    static let cle = "fitra.langue"
    static func effective(_ r: ReglageLangue) -> LangueAppli {
        ChoixLangue.effective(r, preferees: Locale.preferredLanguages, region: Locale.current.region?.identifier)
    }
    static func detectee() -> LangueAppli {
        ChoixLangue.detecter(preferees: Locale.preferredLanguages, region: Locale.current.region?.identifier)
    }
    /// Le catalogue des textes (Chaines), dans la langue de l'appli : le .lproj de CETTE langue, qui peut ne pas être celle du téléphone.
    /// Appelé par la racine à chaque dessin : il n'installe que si la langue change.
    static func installer(_ langue: LangueAppli) {
        Chaines.installerSiAutre(SourceBundle(bundle: .main, langue: langue.code), langue: langue.code)
    }
}

/// Les couleurs du site (app/globals.css) : le jour, la nuit.
struct CouleursIntro {
    let fond, encre, encreDouce, coeur: Color
    init(_ schema: ColorScheme) {
        let nuit = schema == .dark
        fond = nuit ? Color(red: 0, green: 0, blue: 0) : Color(red: 1, green: 1, blue: 1)
        encre = nuit ? Color(red: 0xF4 / 255, green: 0xF6 / 255, blue: 0xF5 / 255) : Color(red: 0x0A / 255, green: 0x0C / 255, blue: 0x0B / 255)
        encreDouce = nuit ? Color(red: 0xA2 / 255, green: 0xAB / 255, blue: 0xA7 / 255) : Color(red: 0x4D / 255, green: 0x55 / 255, blue: 0x52 / 255)
        coeur = nuit ? Color(red: 0x3D / 255, green: 0xDC / 255, blue: 0x84 / 255) : Color(red: 0x16 / 255, green: 0x9A / 255, blue: 0x4F / 255)
    }
}

/// Les lettres du logo en chemins (unités du logo), et leur boîte.
enum CheminsDuLogo {
    static let formes: [(Character, DessinDuLogo.Forme, Path)] = DessinDuLogo.formes().map { nom, f in (nom, f, chemin(f.commandes)) }
    static func chemin(_ c: [DessinDuLogo.Commande]) -> Path {
        var p = Path()
        for k in c {
            switch k {
            case let .aller(x, y): p.move(to: CGPoint(x: x, y: y))
            case let .ligne(x, y): p.addLine(to: CGPoint(x: x, y: y))
            case let .quad(cx, cy, x, y): p.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: cx, y: cy))
            case .fermer: p.closeSubpath()
            }
        }
        return p
    }
    static func polyligne(_ points: [PointIntro]) -> Path {
        var p = Path()
        for (i, v) in points.enumerated() { if i == 0 { p.move(to: CGPoint(x: v.x, y: v.y)) } else { p.addLine(to: CGPoint(x: v.x, y: v.y)) } }
        return p
    }
}

/// Le logotype entier (les lettres et le cœur vert), pour la version calme et pour l'accueil.
struct LogoFitraView: View {
    @Environment(\.colorScheme) private var schema
    var body: some View {
        Canvas { g, taille in
            let k = min(taille.width / LogoFitra.L, taille.height / LogoFitra.H)
            var c = g
            c.translateBy(x: (taille.width - LogoFitra.L * k) / 2, y: (taille.height - LogoFitra.H * k) / 2)
            c.scaleBy(x: k, y: k)
            let couleurs = CouleursIntro(schema)
            for (_, _, p) in CheminsDuLogo.formes { c.fill(p, with: .color(couleurs.encre)) }
            c.fill(Path(ellipseIn: CGRect(x: LogoFitra.CX - LogoFitra.R, y: LogoFitra.CY - LogoFitra.R, width: 2 * LogoFitra.R, height: 2 * LogoFitra.R)), with: .color(couleurs.coeur))
        }
        .aspectRatio(LogoFitra.L / LogoFitra.H, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("Fitra")
        .accessibilityAddTraits(.isImage)
    }
}

/// Le son des battements : la piste du site, une session audio « ambient » (le mode silencieux la fait taire ; elle se mêle à la musique).
@MainActor
final class LecteurDuCoeur {
    private var lecteur: AVAudioPlayer?
    private var avant: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?

    func demarrer(volume: Float) {
        guard let u = Bundle.main.url(forResource: "intro-coeur", withExtension: "m4a") else { return }
        let s = AVAudioSession.sharedInstance()
        avant = (s.category, s.mode, s.categoryOptions)
        do {
            try s.setCategory(.ambient, mode: .default, options: [])
            try s.setActive(true)
            let l = try AVAudioPlayer(contentsOf: u)
            l.volume = volume
            l.prepareToPlay()
            l.play()
            lecteur = l
        } catch {
            lecteur = nil   // sans son, l'intro continue
        }
    }

    func volume(_ v: Float, fondu: TimeInterval = 0.03) { lecteur?.setVolume(v, fadeDuration: fondu) }

    func arreter() {
        lecteur?.stop()
        lecteur = nil
        if let a = avant { try? AVAudioSession.sharedInstance().setCategory(a.0, mode: a.1, options: a.2) }
        avant = nil
    }
}

/// La mise en page de l'intro, calculée comme sur le site : le logo (sa hauteur suit la largeur), l'espace, la phrase ; le tout centré.
/// Le logo et le tracé sont dessinés dans le même cadre : ils restent collés, quelle que soit la taille de la phrase.
struct MiseEnPageIntro {
    let taille: CGSize, hauteurLogo: Double, largeurLogo: Double, espace: Double, taillePhrase: Double, largeurPhrase: Double, hauteurPhrase: Double
    let cadre: CGRect

    init(taille: CGSize, mode: ModeIntro, langue: LangueAppli, phrase: String) {
        let W = taille.width
        self.taille = taille
        hauteurLogo = mode == .calme ? 56 : ScenarioIntro.hauteurDuLogo(W)
        largeurLogo = hauteurLogo * LogoFitra.L / LogoFitra.H
        espace = mode == .calme ? 24 : ScenarioIntro.espacePhrase(W)
        taillePhrase = ScenarioIntro.taillePhrase(W)
        largeurPhrase = min(W - 2 * min(64, max(16, 0.044444 * W)), 16.5 * taillePhrase)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = taillePhrase * (langue == .ar ? 0.45 : 0.2)
        style.alignment = .center
        let texte = NSAttributedString(string: phrase, attributes: [.font: UIFont.systemFont(ofSize: taillePhrase), .paragraphStyle: style,
                                                                    .kern: langue == .ar ? 0 : -0.01 * taillePhrase])
        hauteurPhrase = ceil(texte.boundingRect(with: CGSize(width: largeurPhrase, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], context: nil).height)
        let haut = (taille.height - (hauteurLogo + espace + hauteurPhrase)) / 2
        cadre = CGRect(x: (W - largeurLogo) / 2, y: haut, width: largeurLogo, height: hauteurLogo)
    }
}

/// Le voile percé d'un trou rond (l'iris), centré sur le cœur.
private struct MasqueIris: Shape {
    let centre: CGPoint
    let rayon: CGFloat
    func path(in rect: CGRect) -> Path {
        var p = Path(rect.insetBy(dx: -2, dy: -2))
        if rayon > 0 { p.addEllipse(in: CGRect(x: centre.x - rayon, y: centre.y - rayon, width: 2 * rayon, height: 2 * rayon)) }
        return p
    }
}

struct IntroView: View {
    let mode: ModeIntro
    let langue: LangueAppli
    let fin: () -> Void

    @Environment(\.colorScheme) private var schema
    @Environment(\.scenePhase) private var phase
    @State private var scenario: ScenarioIntro?
    @State private var depart: Date?
    @State private var passeA: Date?
    @State private var opaciteAuPasse = 1.0
    @State private var etatSon = EtatSon()
    @State private var son = LecteurDuCoeur()
    @State private var terminee = false
    @AccessibilityFocusState private var focusPhrase: Bool

    private var textes: TextesIntro { TextesIntro.de(langue) }
    private var sens: LayoutDirection { langue.droiteAGauche ? .rightToLeft : .leftToRight }

    var body: some View {
        GeometryReader { geo in
            let mise = MiseEnPageIntro(taille: geo.size, mode: mode, langue: langue, phrase: textes.phrase)
            TimelineView(.animation(paused: terminee)) { ctx in
                let t = temps(ctx.date)
                let img = mode == .complete ? scenario?.image(t) : nil
                let couleurs = CouleursIntro(schema)
                ZStack(alignment: .topLeading) {
                    couleurs.fond
                    Group {
                        if mode == .calme {
                            LogoFitraView().frame(width: mise.cadre.width, height: mise.cadre.height).offset(x: mise.cadre.minX, y: mise.cadre.minY)
                        } else {
                            Canvas { g, _ in if let img, let scenario { Self.dessiner(g, img, scenario, mise.cadre, couleurs) } }
                                .accessibilityElement()
                                .accessibilityLabel("Fitra")
                                .accessibilityAddTraits(.isImage)
                        }
                    }
                    Text(textes.phrase)
                        .font(.system(size: mise.taillePhrase))
                        .tracking(langue == .ar ? 0 : -0.01 * mise.taillePhrase)
                        .lineSpacing(mise.taillePhrase * (langue == .ar ? 0.45 : 0.2))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(couleurs.encre)
                        .frame(width: mise.largeurPhrase)
                        .fixedSize(horizontal: false, vertical: true)
                        .environment(\.layoutDirection, sens)
                        .opacity(img.map { $0.phraseOpacite } ?? (mode == .calme ? 1 : 0))
                        .offset(x: (mise.taille.width - mise.largeurPhrase) / 2, y: mise.cadre.maxY + mise.espace + (img?.phraseDecalage ?? 0))
                        .accessibilityFocused($focusPhrase)
                    if mode == .complete {
                        VStack {
                            Spacer()
                            boutons(img, couleurs).frame(maxWidth: .infinity).padding(.bottom, max(16, geo.safeAreaInsets.bottom + 8))
                        }
                    }
                }
                .mask {
                    if let img, let scenario, img.iris > 0 {
                        MasqueIris(centre: CGPoint(x: scenario.cx, y: scenario.cy), rayon: img.iris).fill(style: FillStyle(eoFill: true))
                    } else {
                        Rectangle()
                    }
                }
                .opacity(opacite(t, img))
            }
            .onAppear { demarrer(mise) }
        }
        .ignoresSafeArea()
        // un toucher ailleurs que sur les boutons est gardé ici, sans rien passer ; l'accueil dessous ne le reçoit pas
        .contentShape(Rectangle())
        .onTapGesture {}
        .onChange(of: phase) { _, p in if p == .background { terminer() } }
        .onDisappear { terminer() }
    }

    // MARK: - le temps

    private func temps(_ maintenant: Date) -> Double {
        #if DEBUG
        // en essai seulement (captures) : `-intro-t 6500` fige l'intro à 6,5 s
        if let fige = ArgumentsEssai.argument("-intro-t").flatMap(Double.init) { return fige }
        #endif
        guard let depart else { return 0 }
        return maintenant.timeIntervalSince(depart) * 1000
    }

    private func opacite(_ t: Double, _ img: ImageIntro?) -> Double {
        let base = mode == .calme ? ScenarioIntro.voileCalme(t) : (img?.voile ?? 1)
        guard let passeA else { return base }
        return ScenarioIntro.voilePasse(opaciteAuToucher: opaciteAuPasse, depuisLeToucher: Date().timeIntervalSince(passeA) * 1000)
    }

    private func demarrer(_ mise: MiseEnPageIntro) {
        guard depart == nil, !terminee, mise.cadre.width > 0 else { return }
        if mode == .complete {
            scenario = ScenarioIntro(gauche: mise.cadre.minX, haut: mise.cadre.minY, largeurLogo: mise.cadre.width,
                                     largeurEcran: mise.taille.width, hauteurEcran: mise.taille.height)
            son.demarrer(volume: etatSon.volume)
        }
        depart = Date()
        #if DEBUG
        let figee = ArgumentsEssai.argument("-intro-t") != nil
        #else
        let figee = false
        #endif
        if !figee {
            let duree = mode == .complete ? PartitionIntro.retire : PartitionIntro.calme
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(Int(duree)))
                terminer()
            }
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            focusPhrase = true
        }
    }

    private func passer() {
        guard passeA == nil, !terminee, let depart else { return }
        opaciteAuPasse = scenario?.image(Date().timeIntervalSince(depart) * 1000).voile ?? 1
        passeA = Date()
        son.volume(0, fondu: PartitionIntro.passe / 1000)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Int(PartitionIntro.passe)))
            terminer()
        }
    }

    private func terminer() {
        guard !terminee else { return }
        terminee = true
        son.arreter()
        fin()
    }

    // MARK: - les boutons

    @ViewBuilder
    private func boutons(_ img: ImageIntro?, _ couleurs: CouleursIntro) -> some View {
        HStack(spacing: 20) {
            if etatSon.boutonVisible {
                Button {
                    etatSon = etatSon.toucher()
                    son.volume(etatSon.volume)
                } label: {
                    HStack(spacing: 8) {
                        IconeEnceinte(couleur: couleurs.encre).frame(width: 20, height: 20)
                            .scaleEffect(img?.enceinte ?? 1, anchor: UnitPoint(x: 0.4, y: 0.5))
                            .accessibilityHidden(true)
                        Text(etatSon.libelle(textes)).font(.system(size: 14))
                    }
                    .foregroundStyle(couleurs.encre)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .frame(minHeight: 44)
                    .overlay(Capsule().strokeBorder(couleurs.encreDouce, lineWidth: 1))
                    .contentShape(Capsule())
                }
                .opacity(img?.sonOpacite ?? 0)
            }
            Button(textes.passer) { passer() }
                .font(.system(size: 15))
                .foregroundStyle(couleurs.encreDouce)
                .padding(.horizontal, 16)
                .frame(minWidth: 64, minHeight: 48)
                .contentShape(Rectangle())
                .opacity(img?.passerOpacite ?? 0)
        }
        // « Son » d'abord dans le sens de la lecture : à gauche, à droite en arabe (le site : order -1)
        .environment(\.layoutDirection, sens)
    }

    // MARK: - le dessin, dans les unités du logo

    private nonisolated static func dessiner(_ g: GraphicsContext, _ img: ImageIntro, _ sc: ScenarioIntro, _ cadre: CGRect, _ couleurs: CouleursIntro) {
        var c = g
        c.translateBy(x: cadre.minX, y: cadre.minY)
        let k = cadre.width / LogoFitra.L
        c.scaleBy(x: k, y: k)
        for (nom, f, p) in CheminsDuLogo.formes {
            guard let l = img.lettres[nom], l.opacite > 0 else { continue }
            var cl = c
            cl.opacity = l.opacite
            cl.translateBy(x: 0, y: l.decalageY * (f.bas - f.haut))
            if l.echelleX != 1 {
                let m = (f.gauche + f.droite) / 2
                cl.translateBy(x: m, y: 0); cl.scaleBy(x: l.echelleX, y: 1); cl.translateBy(x: -m, y: 0)
            }
            cl.fill(p, with: .color(couleurs.encre))
        }
        let entree = CheminsDuLogo.polyligne(sc.entree.sommets), sortie = CheminsDuLogo.polyligne(sc.sortie.sommets)
        if !img.ligne.vide {
            c.stroke(entree.trimmedPath(from: img.ligne.debut, to: img.ligne.fin), with: .color(couleurs.encre),
                     style: StrokeStyle(lineWidth: sc.epaisseur, lineCap: .round, lineJoin: .round))
        }
        if !img.ligne2.vide {
            c.stroke(sortie.trimmedPath(from: img.ligne2.debut, to: img.ligne2.fin), with: .color(couleurs.encre),
                     style: StrokeStyle(lineWidth: sc.epaisseur, lineCap: .butt, lineJoin: .round))
        }
        for d in [img.coeur, img.stylo, img.stylo2] where d.opacite > 0 {
            let r = LogoFitra.R * d.echelle
            var cd = c
            cd.opacity = d.opacite
            cd.fill(Path(ellipseIn: CGRect(x: d.x - r, y: d.y - r, width: 2 * r, height: 2 * r)), with: .color(couleurs.coeur))
        }
        // une onde : un anneau de 2 points, grandi avec elle (le site : bordure de 2 px, puis scale)
        for o in img.ondes where o.opacite > 0 {
            let e = 2 * o.echelle / k
            let r = LogoFitra.R * o.echelle - e / 2
            var co = c
            co.opacity = o.opacite
            co.stroke(Path(ellipseIn: CGRect(x: o.x - r, y: o.y - r, width: 2 * r, height: 2 * r)), with: .color(couleurs.coeur), lineWidth: e)
        }
    }
}

/// La petite enceinte du bouton « Son » (le dessin du site, viewBox 24 × 24).
private struct IconeEnceinte: View {
    let couleur: Color
    var body: some View {
        Canvas { g, taille in
            var c = g
            c.scaleBy(x: taille.width / 24, y: taille.height / 24)
            var corps = Path()
            corps.move(to: CGPoint(x: 4, y: 9.5)); corps.addLine(to: CGPoint(x: 4, y: 14.5)); corps.addLine(to: CGPoint(x: 7.5, y: 14.5))
            corps.addLine(to: CGPoint(x: 12, y: 18.5)); corps.addLine(to: CGPoint(x: 12, y: 5.5)); corps.addLine(to: CGPoint(x: 7.5, y: 9.5)); corps.closeSubpath()
            c.fill(corps, with: .color(couleur))
            var ondes = Path()
            ondes.addArc(center: CGPoint(x: 12.146, y: 12), radius: 4.5, startAngle: .degrees(-41.8), endAngle: .degrees(41.8), clockwise: false)
            ondes.move(to: CGPoint(x: 12.191 + 8 * cos(-43.4 * .pi / 180), y: 12 + 8 * sin(-43.4 * .pi / 180)))
            ondes.addArc(center: CGPoint(x: 12.191, y: 12), radius: 8, startAngle: .degrees(-43.4), endAngle: .degrees(43.4), clockwise: false)
            c.stroke(ondes, with: .color(couleur), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
        }
    }
}
