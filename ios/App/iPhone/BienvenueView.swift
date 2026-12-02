import FitraCore
import SwiftUI

/// Une phrase, un bouton. Le badge « IA » et la phrase « Tu parles à une IA, pas à un humain » dès la première ouverture.
/// En fr, en et ar, comme toute l'appli. La langue vient du réglage « Langue » (FitraCore, ChoixLangue) ; la racine (RacineView)
/// installe le catalogue et pose la direction de cette langue ; l'accueil la repose aussi, pour l'intro qui le recouvre.
struct BienvenueView: View {
    let suite: () -> Void
    @AppStorage(LangueDeLAppli.cle) private var cleLangue = ReglageLangue.automatique.cle

    private var langue: LangueAppli { LangueDeLAppli.effective(.depuisCle(cleLangue)) }

    var body: some View {
        let t = TextesAccueil.de(langue)
        VStack(spacing: 20) {
            Spacer()
            Text(t.badgeIA)
                .font(.caption.bold())
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(Color.accentColor.opacity(0.15), in: Capsule())
            LogoFitraView().frame(height: 52)
            Text(t.attente).font(.title3)
            Text(t.phraseIA)
                .font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
            Button(t.relier, action: suite)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            // La politique de confidentialité : une page SANS menu, ni tarifs, ni paiement (plan A), dans la langue de l'accueil.
            Link(t.confidentialite, destination: LiensFitra.confidentialite(langue: langue.code))
                .font(.footnote)
            ReglageLangueView(cle: $cleLangue)
            LicencesBouton()
        }
        .padding(24)
        .environment(\.layoutDirection, langue.droiteAGauche ? .rightToLeft : .leftToRight)
        .environment(\.locale, Locale(identifier: langue.code))
    }
}

/// Le réglage « Langue » : Automatique (la langue détectée entre parenthèses), Français, English, العربية ; gardé sur le téléphone.
/// Il change toute l'appli (le catalogue, la direction) ; la phrase « le reste en français » n'est plus vraie.
struct ReglageLangueView: View {
    @Binding var cle: String

    var body: some View {
        let langue = LangueDeLAppli.effective(.depuisCle(cle))
        let t = TextesAccueil.de(langue)
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                Text(t.langue).font(.footnote).foregroundStyle(.secondary).accessibilityHidden(true)
                Picker(t.langue, selection: $cle) {
                    ForEach(ReglageLangue.allCases, id: \.cle) { r in
                        Text(r.langue.map(TextesAccueil.nom) ?? "\(t.automatique) (\(TextesAccueil.nom(LangueDeLAppli.detectee())))").tag(r.cle)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityLabel(t.langue)
            }
        }
    }
}
