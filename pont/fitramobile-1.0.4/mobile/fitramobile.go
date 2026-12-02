// Package fitramobile : le pont mobile de fitra.life, lié par gomobile (AAR Android, xcframework iOS).
//
// L'appli scanne le QR v1 (docs/qr-v1.md) et appelle DemarrerQR. Le pont démarre un nœud tsnet (WireGuard en espace
// utilisateur : aucun VPN système), vérifie que le pair est bien le Mac du QR (sa clé de nœud = « empreinte »), puis
// ouvre un mandataire HTTP sur 127.0.0.1 : l'appli parle à http://127.0.0.1:<port>/v1/ia/conversation comme à la démo.
//
// Le mandataire relaie tout vers pair:port, flux SSE compris (rien n'est retenu), retire tout en-tête X-Fitra-* venu
// de l'appli, et pose la seule chose qu'il doit poser : X-Fitra-Preuve (la clé Ed25519 de CET appareil, liée à CE nœud),
// que fitra-connect sur le Mac consomme et ne transmet jamais. L'identité vue par le cockpit (X-Fitra-Appareil) est posée
// par le Mac, jamais ici.
//
// Le mandataire n'accepte qu'un client qui prouve être l'appli : l'en-tête X-Fitra-Pont (Jeton()) ou le cookie de
// session fitra_pont (pour la WebView du cockpit, posé par AdresseAmorce) ; il refuse un Host étranger et n'envoie
// jamais d'en-tête CORS. Voir docs/mandataire-mobile.md.
//
// Les erreurs commencent par un code stable, suivi de « : » et d'une phrase : cle_expiree, controle_injoignable,
// pair_injoignable, empreinte, qr_invalide (et interne pour le reste : dossier illisible, etc.).
package fitramobile

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httputil"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"runtime"
	"runtime/debug"
	"strconv"
	"strings"
	"sync"
	"time"

	"fitra.life/connect/internal/identite"
	"fitra.life/connect/internal/qrv1"
	"fitra.life/connect/internal/reseau"

	"tailscale.com/client/local"
	"tailscale.com/envknob"
	"tailscale.com/ipn"
	"tailscale.com/tsnet"
)

// Les codes d'erreur (stables : les applis les lisent).
const (
	CodeCleExpiree          = "cle_expiree"
	CodeControleInjoignable = "controle_injoignable"
	CodePairInjoignable     = "pair_injoignable"
	CodeEmpreinte           = "empreinte"
	CodeQRInvalide          = "qr_invalide"
	CodeInterne             = "interne"
)

// Les états d'Etat().
const (
	EtatDemarrage = "demarrage"
	EtatEnLigne   = "en_ligne"
	EtatErreur    = "erreur"
	EtatArrete    = "arrete"
)

// Les délais (variables : les tests les raccourcissent).
var (
	delaiControle = 6 * time.Second  // la sonde de l'adresse de contrôle
	delaiNoeud    = 45 * time.Second // l'inscription et la mise en ligne du nœud
	delaiPair     = 20 * time.Second // le Mac doit apparaître dans la carte du réseau
	delaiDial     = 8 * time.Second  // une connexion vers le Mac (« Mac injoignable » au-delà)
)

// Erreur : une erreur du pont, avec son code stable.
type erreurPont struct {
	code, phrase string
	cause        error
}

func (e *erreurPont) Error() string {
	s := e.code + ": " + e.phrase
	if e.cause != nil {
		s += " (" + e.cause.Error() + ")"
	}
	return s
}

func errPont(code, phrase string, cause error) error {
	return &erreurPont{code: code, phrase: phrase, cause: cause}
}

// CodeDe : le code stable d'une erreur rendue par ce paquet (« interne » si elle n'en a pas).
func CodeDe(err error) string {
	var e *erreurPont
	if errors.As(err, &e) {
		return e.code
	}
	if err == nil {
		return ""
	}
	if c, _, ok := strings.Cut(err.Error(), ":"); ok {
		switch c {
		case CodeCleExpiree, CodeControleInjoignable, CodePairInjoignable, CodeEmpreinte, CodeQRInvalide, CodeInterne:
			return c
		}
	}
	return CodeInterne
}

// Coffre : où le pont garde ses secrets (l'état tsnet et la clé de l'appareil) quand l'appli les met dans le Trousseau
// (iOS) ou le Keystore (Android) au lieu d'un fichier. Lire rend nil (ou vide) et pas d'erreur pour une clé absente.
type Coffre interface {
	Lire(cle string) ([]byte, error)
	Ecrire(cle string, val []byte) error
}

// magasin : le Coffre vu par tsnet (ipn.StateStore).
type magasin struct{ c Coffre }

func (m magasin) ReadState(id ipn.StateKey) ([]byte, error) {
	b, err := m.c.Lire(string(id))
	if err != nil {
		return nil, err
	}
	if len(b) == 0 {
		return nil, ipn.ErrStateNotExist
	}
	return b, nil
}

func (m magasin) WriteState(id ipn.StateKey, bs []byte) error { return m.c.Ecrire(string(id), bs) }

const cleIdentiteCoffre = "fitra-identite" // la graine Ed25519 de l'appareil, en hexadécimal, dans le Coffre

// pont : un pont démarré.
type pont struct {
	q        qrv1.QR
	srv      *tsnet.Server
	lc       *local.Client
	app      *identite.Appareil
	noeud    string // notre clé de nœud (« nodekey:… »), à laquelle la preuve est liée
	ecoute   net.Listener
	serveur  *http.Server
	transp   *http.Transport
	attendue string // « nodekey:<empreinte> »
	jeton    string // le jeton du mandataire local (Jeton()), neuf à chaque démarrage
	cookie   string // la valeur du cookie de session (NomCookie), neuve à chaque démarrage, JAMAIS rendue par l'API
}

var (
	vie sync.Mutex // un seul démarrage ou arrêt à la fois

	mu       sync.Mutex // l'état lu par Etat()
	courant  *pont
	etat     = EtatArrete
	code     string
	detail   string
	appareil string // ce que le Mac dit de CET appareil : en_attente, autorise, revoque (sonde au démarrage)
	annuler  context.CancelFunc
)

func poser(e, c, d string) {
	mu.Lock()
	etat, code, detail = e, c, d
	mu.Unlock()
}

// Etat : du JSON, {"etat":"demarrage|en_ligne|erreur|arrete","chemin":"direct|relais|inconnu","detail":"…"}, plus
// « code » quand etat = erreur, et « appareil » (en_attente | autorise | revoque) quand le Mac l'a dit.
func Etat() string {
	mu.Lock()
	e, c, d, a, p := etat, code, detail, appareil, courant
	mu.Unlock()
	chemin := "inconnu"
	if p != nil && e == EtatEnLigne {
		chemin = p.chemin()
	}
	m := map[string]string{"etat": e, "chemin": chemin, "detail": d}
	if e == EtatErreur {
		m["code"] = c
	}
	if a != "" {
		m["appareil"] = a
	}
	b, _ := json.Marshal(m)
	return string(b)
}

func (p *pont) chemin() string {
	ctx, cancel := context.WithTimeout(context.Background(), 1500*time.Millisecond)
	defer cancel()
	st, err := p.lc.Status(ctx)
	if err != nil {
		return "inconnu"
	}
	for _, ps := range st.Peer {
		if ps.PublicKey.String() == p.attendue {
			switch {
			case ps.CurAddr != "":
				return "direct"
			case ps.Relay != "":
				return "relais"
			}
		}
	}
	return "inconnu"
}

// DemarrerQR : lit le QR v1, démarre le nœud (état dans `dossier`), vérifie l'empreinte du Mac, ouvre le mandataire
// sur 127.0.0.1 et rend son port. À rappeler à chaque ouverture de l'appli avec le même QR : la clé d'association ne
// sert qu'à la première inscription (l'état du nœud est gardé dans `dossier`).
func DemarrerQR(dossier, qr string) (int, error) { return demarrerTexte(dossier, nil, qr, 0) }

// DemarrerQRAvecCoffre : la même chose, mais l'état tsnet et la clé de l'appareil vont dans `coffre` (Trousseau,
// Keystore) ; `dossier` ne reçoit plus que des fichiers sans secret.
func DemarrerQRAvecCoffre(dossier string, coffre Coffre, qr string) (int, error) {
	return DemarrerQRAvecCoffreSurPort(dossier, coffre, qr, 0)
}

// DemarrerQRSurPort : DemarrerQR, avec un PORT PRÉFÉRÉ pour le mandataire, pour que l'origine de la WebView
// (http://127.0.0.1:<port>) et donc son localStorage restent les mêmes d'un démarrage à l'autre.
//   - Au premier démarrage, passe 0 (au hasard, comme DemarrerQR) et GARDE le port rendu.
//   - Ensuite, passe le port gardé : s'il est libre, le mandataire le prend ; sinon il en prend un autre (REPLI) et le
//     rend. Si le port rendu diffère du port passé, mets à jour le port gardé.
//   - N'utilise JAMAIS le port gardé pour bâtir une adresse : prends le port rendu, ou AdresseAmorce(). Après un repli,
//     le port gardé peut être celui d'une AUTRE appli : lui envoyer l'amorçage, c'est lui donner le jeton.
func DemarrerQRSurPort(dossier, qr string, portPrefere int) (int, error) {
	return demarrerTexte(dossier, nil, qr, portPrefere)
}

// DemarrerQRAvecCoffreSurPort : DemarrerQRAvecCoffre avec un port préféré (mêmes règles que DemarrerQRSurPort).
func DemarrerQRAvecCoffreSurPort(dossier string, coffre Coffre, qr string, portPrefere int) (int, error) {
	if coffre == nil {
		return 0, errPont(CodeInterne, "coffre absent", nil)
	}
	return demarrerTexte(dossier, coffre, qr, portPrefere)
}

func demarrerTexte(dossier string, coffre Coffre, qr string, portPrefere int) (int, error) {
	q, err := qrv1.Lire(qr)
	if err != nil {
		e := errPont(CodeQRInvalide, "ce QR n'est pas un QR Fitra v1 valable", err)
		poser(EtatErreur, CodeQRInvalide, e.Error())
		return 0, e
	}
	return demarrer(dossier, coffre, q, portPrefere)
}

// Demarrer : sans QR (pour les tests) ; mêmes vérifications.
func Demarrer(dossier, ctl, cle, pair string, port int, empreinte, nom string) (int, error) {
	emp, _ := qrv1.NormaliserEmpreinte(empreinte)
	q := qrv1.QR{Ctl: ctl, Cle: cle, Pair: pair, Port: port, Empreinte: emp, Nom: nom}
	if err := q.Valider(); err != nil {
		e := errPont(CodeQRInvalide, "réglages invalides", err)
		poser(EtatErreur, CodeQRInvalide, e.Error())
		return 0, e
	}
	return demarrer(dossier, nil, q, 0)
}

func demarrer(dossier string, coffre Coffre, q qrv1.QR, portPrefere int) (int, error) {
	Fermer() // un seul pont à la fois : un nouveau QR remplace l'ancien
	vie.Lock()
	defer vie.Unlock()
	ctx, cancel := context.WithCancel(context.Background())
	mu.Lock()
	etat, code, detail, appareil, annuler = EtatDemarrage, "", "", "", cancel
	mu.Unlock()
	p, err := lancer(ctx, dossier, coffre, q, portPrefere)
	mu.Lock()
	annuler = nil
	mu.Unlock()
	cancel()
	if err != nil {
		c := CodeDe(err)
		poser(EtatErreur, c, err.Error())
		return 0, err
	}
	mu.Lock()
	courant, etat, code = p, EtatEnLigne, ""
	mu.Unlock()
	return p.ecoute.Addr().(*net.TCPAddr).Port, nil
}

// slug : un nom d'hôte sûr pour le réseau privé, tiré du nom de l'appareil.
func slug(nom string) string {
	var b strings.Builder
	b.WriteString("fm-")
	for _, r := range strings.ToLower(nom) {
		if b.Len() >= 40 {
			break
		}
		switch {
		case r >= 'a' && r <= 'z' || r >= '0' && r <= '9':
			b.WriteRune(r)
		case b.Len() > 3 && !strings.HasSuffix(b.String(), "-"):
			b.WriteByte('-')
		}
	}
	s := strings.TrimSuffix(b.String(), "-")
	if s == "fm" || s == "fm-" {
		return "fm-appareil"
	}
	return s
}

// chargerIdentite : la clé Ed25519 de l'appareil (fichier identite.key 0600, ou le Coffre).
func chargerIdentite(dossier string, coffre Coffre) (*identite.Appareil, error) {
	if coffre == nil {
		return identite.Charger(filepath.Join(dossier, "identite.key"))
	}
	b, err := coffre.Lire(cleIdentiteCoffre)
	if err != nil {
		return nil, err
	}
	var seed []byte
	if len(b) > 0 {
		seed, err = hex.DecodeString(strings.TrimSpace(string(b)))
		if err != nil || len(seed) != ed25519.SeedSize {
			return nil, errors.New("clé d'appareil illisible dans le coffre")
		}
	} else {
		seed = make([]byte, ed25519.SeedSize)
		if _, err := rand.Read(seed); err != nil {
			return nil, err
		}
		if err := coffre.Ecrire(cleIdentiteCoffre, []byte(hex.EncodeToString(seed))); err != nil {
			return nil, err
		}
	}
	k := ed25519.NewKeyFromSeed(seed)
	return &identite.Appareil{Priv: k, Pub: k.Public().(ed25519.PublicKey)}, nil
}

// dejaInscrit : l'état du nœud existe-t-il déjà ? (alors la clé d'association, à usage unique, a déjà servi)
func dejaInscrit(dirTS string, coffre Coffre) bool {
	if coffre != nil {
		b, err := coffre.Lire(string(ipn.CurrentProfileStateKey))
		return err == nil && len(b) > 0
	}
	_, err := os.Stat(filepath.Join(dirTS, "tailscaled.state"))
	return err == nil
}

// sonderControle : l'adresse de contrôle répond-elle (n'importe quelle réponse HTTP) ?
func sonderControle(ctx context.Context, ctl string) error {
	ctx, cancel := context.WithTimeout(ctx, delaiControle)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, "GET", strings.TrimRight(ctl, "/")+"/key?v=1", nil)
	if err != nil {
		return err
	}
	tr := &http.Transport{Proxy: nil, DialContext: (&net.Dialer{Timeout: delaiControle}).DialContext, TLSHandshakeTimeout: delaiControle}
	defer tr.CloseIdleConnections()
	r, err := (&http.Client{Transport: tr}).Do(req)
	if err != nil {
		return err
	}
	io.Copy(io.Discard, io.LimitReader(r.Body, 1<<16))
	r.Body.Close()
	return nil
}

// estCleRefusee : le serveur de coordination refuse la clé d'association (inconnue, expirée, déjà utilisée).
func estCleRefusee(msg string) bool {
	m := strings.ToLower(msg)
	for _, s := range []string{"authkey", "auth key", "auth-key", "preauth", "pre auth", "pre-auth", "expired", "already used", "invalid key"} {
		if strings.Contains(m, s) {
			return true
		}
	}
	return false
}

// monter : Start + attente de « Running ». Sans clé (déjà inscrit) et le serveur demande une connexion : cle_expiree tout de suite.
func monter(ctx context.Context, s *tsnet.Server, avecCle bool) (*local.Client, error) {
	ctx, cancel := context.WithTimeout(ctx, delaiNoeud)
	defer cancel()
	lc, err := s.LocalClient() // Start
	if err != nil {
		return nil, errPont(CodeInterne, "le nœud ne démarre pas", err)
	}
	w, err := lc.WatchIPNBus(ctx, ipn.NotifyInitialState)
	if err != nil {
		return nil, errPont(CodeInterne, "le nœud ne répond pas", err)
	}
	defer w.Close()
	for {
		n, err := w.Next()
		if err != nil {
			if ctx.Err() != nil {
				return nil, errPont(CodeControleInjoignable, "le serveur de coordination ne termine pas l'inscription à temps", ctx.Err())
			}
			return nil, errPont(CodeInterne, "le nœud s'est arrêté", err)
		}
		if n.ErrMessage != nil {
			if estCleRefusee(*n.ErrMessage) {
				return nil, errPont(CodeCleExpiree, "la clé d'association est expirée ou déjà utilisée : refais un QR sur le Mac", errors.New(*n.ErrMessage))
			}
			return nil, errPont(CodeControleInjoignable, "le serveur de coordination refuse l'inscription", errors.New(*n.ErrMessage))
		}
		if !avecCle && (n.BrowseToURL != nil || (n.State != nil && *n.State == ipn.NeedsLogin)) {
			return nil, errPont(CodeCleExpiree, "cet appareil n'est plus inscrit sur le réseau : refais un QR sur le Mac", nil)
		}
		if n.State != nil && *n.State == ipn.Running {
			return lc, nil
		}
	}
}

func lancer(ctx context.Context, dossier string, coffre Coffre, q qrv1.QR, portPrefere int) (_ *pont, err error) {
	if dossier == "" {
		return nil, errPont(CodeInterne, "dossier vide", nil)
	}
	if err := os.MkdirAll(dossier, 0o700); err != nil {
		return nil, errPont(CodeInterne, "dossier illisible", err)
	}
	os.Chmod(dossier, 0o700)
	app, err := chargerIdentite(dossier, coffre)
	if err != nil {
		return nil, errPont(CodeInterne, "clé de l'appareil illisible", err)
	}
	if err := sonderControle(ctx, q.Ctl); err != nil {
		return nil, errPont(CodeControleInjoignable, "le serveur de coordination ne répond pas", err)
	}
	reseau.Durcir() // aucun journal envoyé, pas de port mapping
	// Le banc local (ctl en http vers une adresse locale) sert aussi son relais en http : le relais intégré à Headscale
	// n'a pas de certificat. En https (production), le relais reste en TLS.
	if strings.HasPrefix(q.Ctl, "http://") {
		envknob.Setenv("TS_DEBUG_USE_DERP_HTTP", "true")
	} else {
		envknob.Setenv("TS_DEBUG_USE_DERP_HTTP", "")
	}
	dirTS := filepath.Join(dossier, "ts")
	if err := os.MkdirAll(dirTS, 0o700); err != nil {
		return nil, errPont(CodeInterne, "dossier illisible", err)
	}
	avecCle := !dejaInscrit(dirTS, coffre)
	s := &tsnet.Server{Dir: dirTS, Hostname: slug(q.Nom), ControlURL: q.Ctl, Logf: journalNoeud(q.Nom), UserLogf: journalNoeud(q.Nom)}
	if avecCle {
		s.AuthKey = q.Cle
	}
	if coffre != nil {
		s.Store = magasin{coffre}
	}
	defer func() {
		if err != nil {
			s.Close()
		}
	}()
	lc, err := monter(ctx, s, avecCle)
	if err != nil {
		return nil, err
	}
	stSelf, err := lc.StatusWithoutPeers(ctx)
	if err != nil || stSelf.Self == nil {
		return nil, errPont(CodeInterne, "nœud sans identité", err)
	}
	p := &pont{q: q, srv: s, lc: lc, app: app, noeud: stSelf.Self.PublicKey.String(), attendue: "nodekey:" + q.Empreinte, jeton: nouveauJeton(), cookie: nouveauJeton()}
	// Le Mac du QR : il doit apparaître dans la carte du réseau, avec LA clé de nœud du QR.
	if err := p.attendrePair(ctx); err != nil {
		return nil, err
	}
	p.transp = &http.Transport{DialContext: p.dial, MaxIdleConns: 8, IdleConnTimeout: 60 * time.Second, DisableCompression: true}
	if err := p.ouvrir(portPrefere); err != nil {
		return nil, err
	}
	p.sonderAppareil(ctx)
	return p, nil
}

// ecouterLocal : 127.0.0.1:<portPrefere> s'il est libre ; sinon (occupé, hors bornes, refusé par le système) un port
// au hasard : le REPLI, que l'appelant voit au port rendu. 0 = au hasard, comme avant. Toujours 127.0.0.1, jamais une
// autre interface. Pas de borne écrite ici : net.Listen refuse déjà un port négatif ou au-delà de 65535 (prouvé par
// TestPortZeroAuHasard avec -1 et 70000), et une garde en double ferait un mutant équivalent.
func ecouterLocal(portPrefere int) (net.Listener, error) {
	if l, err := net.Listen("tcp", "127.0.0.1:"+strconv.Itoa(portPrefere)); err == nil {
		return l, nil
	}
	return net.Listen("tcp", "127.0.0.1:0")
}

// ouvrir : le mandataire local, sur le port préféré ou son repli (p.transp est déjà posé).
func (p *pont) ouvrir(portPrefere int) error {
	l, err := ecouterLocal(portPrefere)
	if err != nil {
		return errPont(CodeInterne, "le mandataire local ne s'ouvre pas", err)
	}
	p.ecoute = l
	p.serveur = &http.Server{Handler: p.mandataire(), ReadHeaderTimeout: 15 * time.Second}
	go p.serveur.Serve(l)
	return nil
}

// sortieJournal : où va le journal de diagnostic (FITRA_DEBUG_RESEAU) ; les tests le lisent pour prouver que le jeton
// n'y passe jamais.
var sortieJournal io.Writer = os.Stderr

// journalNoeud : silencieux, sauf FITRA_DEBUG_RESEAU (diagnostic seulement).
func journalNoeud(nom string) func(string, ...any) {
	if os.Getenv("FITRA_DEBUG_RESEAU") == "" {
		return func(string, ...any) {}
	}
	return func(f string, a ...any) {
		fmt.Fprintf(sortieJournal, "%s [mobile] %s\n", time.Now().Format("15:04:05.000"), fmt.Sprintf(f, a...))
	}
}

// verifierPair : qui porte l'adresse du Mac sur le réseau privé ? Sa clé de nœud doit être celle du QR.
func (p *pont) verifierPair(ctx context.Context) (trouve bool, err error) {
	ip, err := netip.ParseAddr(p.q.Pair)
	if err != nil {
		return false, errPont(CodeQRInvalide, "pair illisible", err)
	}
	r, err := p.lc.WhoIs(ctx, netip.AddrPortFrom(ip, uint16(p.q.Port)).String())
	if err != nil || r == nil || r.Node == nil {
		return false, nil
	}
	if r.Node.Key.String() != p.attendue {
		return true, errPont(CodeEmpreinte, "le pair n'est pas le Mac du QR (sa clé de nœud diffère) : rien n'est envoyé", nil)
	}
	return true, nil
}

func (p *pont) attendrePair(ctx context.Context) error {
	ctx, cancel := context.WithTimeout(ctx, delaiPair)
	defer cancel()
	for {
		trouve, err := p.verifierPair(ctx)
		if err != nil {
			return err
		}
		if trouve {
			return nil
		}
		select {
		case <-ctx.Done():
			return errPont(CodePairInjoignable, "le Mac du QR n'apparaît pas sur le réseau privé", nil)
		case <-time.After(200 * time.Millisecond):
		}
	}
}

// dial : chaque connexion vers le Mac revérifie son empreinte, puis passe par tsnet.
func (p *pont) dial(ctx context.Context, _, _ string) (net.Conn, error) {
	ctx, cancel := context.WithTimeout(ctx, delaiDial)
	defer cancel()
	trouve, err := p.verifierPair(ctx)
	if err != nil {
		if CodeDe(err) == CodeEmpreinte {
			poser(EtatErreur, CodeEmpreinte, err.Error())
		}
		return nil, err
	}
	if !trouve {
		return nil, errPont(CodePairInjoignable, "le Mac n'est plus sur le réseau privé", nil)
	}
	c, err := p.srv.Dial(ctx, "tcp", p.q.HotePort())
	if err != nil {
		return nil, errPont(CodePairInjoignable, "le Mac ne répond pas (endormi, éteint ou hors réseau ?)", err)
	}
	return c, nil
}

// LA VARIANTE DE L'APPLI, figée à sa compilation : magasin-ios (l'App Store), magasin-play (Play), site-android (l'APK du site),
// developpeur-ios (l'iPhone compilé par la personne). Le pont du Mac la lit à la création de l'appareil seulement, et la signe ensuite dans l'identité
// que le cockpit croit ; une appli qui ne l'a pas posée compte comme « magasin » (le plus strict).
const EnTeteVariante = "X-Fitra-Variante"

var (
	muVariante       sync.Mutex
	varianteDeLAppli string
)

// PoserVariante : à appeler à chaque lancement, AVANT tout Demarrer*. Une valeur hors de la liste rend l'erreur « variante_inconnue » et ne change rien.
func PoserVariante(v string) error {
	switch v {
	case "magasin-ios", "magasin-play", "site-android", "developpeur-ios":
	default:
		return errPont("variante_inconnue", "variante inconnue : magasin-ios, magasin-play, site-android ou developpeur-ios", nil)
	}
	muVariante.Lock()
	varianteDeLAppli = v
	muVariante.Unlock()
	return nil
}

func varianteCourante() string {
	muVariante.Lock()
	defer muVariante.Unlock()
	return varianteDeLAppli
}

// retirerFitra : aucun en-tête X-Fitra-* venu de l'appli ne passe ; seul le pont du Mac pose l'identité.
func retirerFitra(h http.Header) {
	for k := range h {
		if strings.HasPrefix(strings.ToLower(k), "x-fitra-") {
			delete(h, k)
		}
	}
}

// preuveur : le dernier mot sur les en-têtes de la requête qui part (après le mandataire et sa gestion de Connection).
type preuveur struct{ p *pont }

func (t preuveur) RoundTrip(r *http.Request) (*http.Response, error) {
	r = r.Clone(r.Context())
	retirerFitra(r.Header)
	retirerCookiePont(r.Header)
	r.Header.Set(identite.EnTetePreuve, t.p.app.Preuve(t.p.noeud, time.Now()))
	if v := varianteCourante(); v != "" {
		r.Header.Set(EnTeteVariante, v) // APRÈS retirerFitra : celle de l'appli, jamais celle d'une page
	}
	resp, err := t.p.transp.RoundTrip(r)
	if err == nil && resp.StatusCode < 300 {
		// le Mac a servi : l'appareil est autorisé (l'état de la sonde de démarrage n'est plus le bon)
		mu.Lock()
		if appareil != "autorise" && courant == t.p {
			appareil = "autorise"
			if etat == EtatEnLigne {
				detail = ""
			}
		}
		mu.Unlock()
	}
	return resp, err
}

// EnTeteJeton : l'en-tête que l'appli pose sur CHAQUE requête au mandataire (le code natif), avec la valeur de Jeton() ;
// la WebView, elle, le pose une fois sur l'amorçage puis porte le cookie (NomCookie). Sans l'un ni l'autre, 401
// « jeton_pont » et rien ne part vers le Mac : 127.0.0.1 est partagé par toutes les applis du téléphone (sur Android,
// n'importe quelle appli qui a INTERNET peut balayer les ports locaux) ; sans jeton, une autre appli parlerait à l'IA
// de la personne avec l'identité de CET appareil. Retiré avant de partir (comme tout X-Fitra-*).
const EnTeteJeton = "X-Fitra-Pont"

func nouveauJeton() string {
	b := make([]byte, 32)
	if _, err := rand.Read(b); err != nil {
		panic(err) // crypto/rand ne manque pas sur iOS ni Android
	}
	return hex.EncodeToString(b)
}

// Jeton : le jeton du mandataire en cours (vide s'il n'y en a pas). Neuf à chaque DemarrerQR.
func Jeton() string {
	mu.Lock()
	defer mu.Unlock()
	if courant == nil {
		return ""
	}
	return courant.jeton
}

// La WebView du cockpit (Android et iPhone ; docs/mandataire-mobile.md).
//
// Une WebView ne pose l'en-tête X-Fitra-Pont que sur le premier loadUrl : ni fetch, ni XHR, ni EventSource, ni les
// images ne le portent. Le mandataire accepte donc AUSSI un cookie de session, posé par une adresse d'amorçage :
//
//  1. port := DemarrerQR(…) ; adresse := AdresseAmorce("/") (ou un autre chemin RELATIF de la page à ouvrir) ;
//  2. la WebView charge `adresse` AVEC l'en-tête X-Fitra-Pont = Jeton() (Android : loadUrl(adresse, en-têtes) ;
//     iPhone : URLRequest + setValue(_:forHTTPHeaderField:) + load) ;
//  3. le mandataire répond 302 vers ce chemin, avec Set-Cookie: fitra_pont=<secret> ; HttpOnly ; SameSite=Strict ;
//     Path=/ ; la suite (la page, ses fetch, son EventSource, ses images) ne porte que le cookie.
//
// L'API ne rend JAMAIS la valeur du cookie (HttpOnly : le JavaScript de la page ne la lit pas non plus), et le jeton
// n'est JAMAIS dans une URL. Après chaque DemarrerQR (nouveau port, nouveau jeton, nouveau cookie), refaire l'amorçage.

// NomCookie : le nom du cookie de session du mandataire (neutre et fixe). Sa VALEUR est un secret de 32 octets, neuf à
// chaque démarrage, qu'aucune fonction de l'API ne rend ; il est retiré de la requête avant qu'elle parte vers le Mac.
const NomCookie = "fitra_pont"

// CheminAmorce : l'adresse d'amorçage, traitée par le mandataire lui-même et JAMAIS transmise au Mac. GET seulement ;
// elle exige l'en-tête X-Fitra-Pont (sinon 401 jeton_pont, même avec un bon cookie) ; elle pose le cookie et renvoie
// (302) vers « / » ou vers le chemin relatif donné par « ?vers= » (sinon 400 vers_refuse : pas de redirection ouverte).
const CheminAmorce = "/_fitra/amorce"

// AdresseAmorce : l'adresse que la WebView charge AVEC l'en-tête X-Fitra-Pont = Jeton(), pour recevoir le cookie puis
// arriver sur `vers` (un chemin de cette origine, « / » si vide). Rend "" sans pont démarré, ou si `vers` n'est pas un
// chemin relatif sûr (cheminRelatif : un seul « / » en tête, ASCII imprimable, sans espace ni « \ », 2 048 octets au
// plus ; un caractère hors de ces règles se code en %XX). Ni le jeton ni le cookie ne sont dans l'adresse rendue.
func AdresseAmorce(vers string) string {
	mu.Lock()
	p := courant
	mu.Unlock()
	if p == nil || p.ecoute == nil {
		return ""
	}
	u := fmt.Sprintf("http://127.0.0.1:%d%s", p.ecoute.Addr().(*net.TCPAddr).Port, CheminAmorce)
	if vers == "" {
		return u
	}
	if !cheminRelatif(vers) {
		return ""
	}
	return u + "?" + url.Values{"vers": {vers}}.Encode()
}

// cheminRelatif : un chemin de CETTE origine, jamais une autre. Un seul « / » en tête (« //hôte » est une autre
// origine) ; aucun « \ » (les navigateurs le lisent comme « / » : « /\hôte ») ; rien hors de l'ASCII imprimable (les
// navigateurs effacent tabulations et retours à la ligne : « /\t/hôte » deviendrait « //hôte ») ; borné.
func cheminRelatif(s string) bool {
	if len(s) == 0 || len(s) > 2048 || s[0] != '/' {
		return false
	}
	if len(s) > 1 && s[1] == '/' {
		return false
	}
	for i := 0; i < len(s); i++ {
		if c := s[i]; c <= 0x20 || c >= 0x7f || c == '\\' {
			return false
		}
	}
	return true
}

// versAmorce : la destination de l'amorçage (« / » par défaut) ; un « vers » en double est refusé (lequel croire ?).
func versAmorce(q url.Values) (string, bool) {
	v := q["vers"]
	if len(v) > 1 {
		return "", false
	}
	if len(v) == 0 || v[0] == "" {
		return "/", true
	}
	return v[0], cheminRelatif(v[0])
}

// refuser : une réponse d'erreur du mandataire lui-même (JSON {code, erreur}, jamais d'en-tête CORS).
func refuser(w http.ResponseWriter, statut int, code, phrase string) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(statut)
	json.NewEncoder(w).Encode(map[string]string{"code": code, "erreur": phrase})
}

// hoteLocal : l'en-tête Host doit être 127.0.0.1:<notre port> ou localhost:<notre port>. Contre le rebinding DNS : une
// page d'un autre site dont le nom pointe soudain sur 127.0.0.1 arrive ici avec SON nom dans Host. Le port est celui
// de la connexion reçue (pas un réglage) ; sans lui, refus.
func hoteLocal(r *http.Request) bool {
	a, ok := r.Context().Value(http.LocalAddrContextKey).(*net.TCPAddr)
	if !ok {
		return false
	}
	port := strconv.Itoa(a.Port)
	return r.Host == "127.0.0.1:"+port || r.Host == "localhost:"+port
}

// enTeteValide : l'en-tête X-Fitra-Pont porte le jeton de CE démarrage (temps constant).
func (p *pont) enTeteValide(r *http.Request) bool {
	return p.jeton != "" && subtle.ConstantTimeCompare([]byte(r.Header.Get(EnTeteJeton)), []byte(p.jeton)) == 1
}

// cookieValide : un cookie fitra_pont porte le secret de CE démarrage (temps constant ; le nom exact, sensible à la
// casse comme le veut la RFC 6265). Un pont sans secret n'accepte aucun cookie (pas même un cookie vide).
func (p *pont) cookieValide(r *http.Request) bool {
	if p.cookie == "" {
		return false
	}
	ok := false
	for _, c := range r.Cookies() {
		if c.Name == NomCookie && subtle.ConstantTimeCompare([]byte(c.Value), []byte(p.cookie)) == 1 {
			ok = true
		}
	}
	return ok
}

// amorcer : pose le cookie, puis renvoie vers un chemin relatif. Ne part jamais vers le Mac.
func (p *pont) amorcer(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store") // le Set-Cookie ne doit être gardé par aucun cache
	if !p.enTeteValide(r) {                     // l'en-tête SEUL : ni le cookie, ni rien de l'URL
		refuser(w, http.StatusUnauthorized, "jeton_pont", "l'amorçage exige l'en-tête "+EnTeteJeton)
		return
	}
	if r.Method != http.MethodGet {
		w.Header().Set("Allow", http.MethodGet)
		refuser(w, http.StatusMethodNotAllowed, "methode", "l'amorçage se fait en GET")
		return
	}
	vers, ok := versAmorce(r.URL.Query())
	if !ok {
		refuser(w, http.StatusBadRequest, "vers_refuse", "« vers » doit être un chemin relatif de cette origine (« /… »)")
		return
	}
	if p.cookie == "" {
		refuser(w, http.StatusInternalServerError, CodeInterne, "pont sans cookie de session")
		return
	}
	// Pas de Secure : le mandataire parle en http, sur 127.0.0.1, dans le téléphone (rien ne sort de l'appareil en
	// clair : la suite passe par WireGuard). Un cookie Secure ne serait jamais renvoyé sur http://127.0.0.1 par
	// toutes les WebView, et l'amorçage ne servirait à rien. Pas de Domain : le cookie reste à l'hôte qui l'a posé.
	// Pas de Max-Age ni d'Expires : un cookie de session, et de toute façon refusé au démarrage suivant.
	http.SetCookie(w, &http.Cookie{Name: NomCookie, Value: p.cookie, Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode})
	w.Header().Set("Location", vers)
	w.WriteHeader(http.StatusFound)
}

// Le gardien du mandataire, dans cet ordre : le Host (rebinding), l'amorçage (traité ici), puis l'en-tête OU le cookie.
func (p *pont) mandataire() http.Handler {
	rp := p.relais()
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !hoteLocal(r) {
			refuser(w, http.StatusMisdirectedRequest, "hote_refuse", "hôte refusé : seuls 127.0.0.1 et localhost, à ce port")
			return
		}
		if r.URL.Path == CheminAmorce {
			p.amorcer(w, r)
			return
		}
		if !p.enTeteValide(r) && !p.cookieValide(r) {
			refuser(w, http.StatusUnauthorized, "jeton_pont", "jeton du pont absent ou faux (en-tête "+EnTeteJeton+" ou cookie "+NomCookie+")")
			return
		}
		rp.ServeHTTP(w, r)
	})
}

// retirerCookiePont : le cookie du pont ne part JAMAIS vers le Mac ; les autres cookies passent tels quels (leurs
// paires nom=valeur intactes, séparées par « ; »). Le nom est comparé SANS la casse ici (retirer plus n'ouvre rien,
// alors que cookieValide n'accepte que le nom exact). Appelé à un seul endroit, le dernier mot (preuveur.RoundTrip),
// qui voit toutes les requêtes vers le Mac : une seule garde, donc un mutant qui la retire n'est pas équivalent.
func retirerCookiePont(h http.Header) {
	var garde []string
	for _, v := range h.Values("Cookie") {
		var morceaux []string
		for _, m := range strings.Split(v, ";") {
			m = strings.TrimSpace(m)
			if m == "" {
				continue
			}
			nom, _, _ := strings.Cut(m, "=")
			if strings.EqualFold(strings.TrimSpace(nom), NomCookie) {
				continue
			}
			morceaux = append(morceaux, m)
		}
		if len(morceaux) > 0 {
			garde = append(garde, strings.Join(morceaux, "; "))
		}
	}
	h.Del("Cookie")
	for _, g := range garde {
		h.Add("Cookie", g)
	}
}

// retirerCORS : le mandataire n'envoie JAMAIS d'en-tête Access-Control-* (ni les siens, ni ceux du Mac) : aucune autre
// origine ne doit pouvoir lire ce qu'il rend. La WebView est de la même origine et n'en a pas besoin.
func retirerCORS(h http.Header) {
	for k := range h {
		if strings.HasPrefix(strings.ToLower(k), "access-control-") {
			delete(h, k)
		}
	}
}

// retirerCookieDuMac : le Mac ne pose JAMAIS le cookie de session (fitra_pont, sous toutes les casses) : un Set-Cookie
// venu de lui écraserait celui de l'amorçage dans la WebView (refus de service). Les autres cookies passent.
func retirerCookieDuMac(h http.Header) {
	vs := h.Values("Set-Cookie")
	if len(vs) == 0 {
		return
	}
	h.Del("Set-Cookie")
	for _, v := range vs {
		if nom, _, _ := strings.Cut(v, "="); strings.EqualFold(strings.TrimSpace(nom), NomCookie) {
			continue
		}
		h.Add("Set-Cookie", v)
	}
}

func (p *pont) relais() http.Handler {
	cible := &url.URL{Scheme: "http", Host: p.q.HotePort()}
	return &httputil.ReverseProxy{
		Rewrite: func(pr *httputil.ProxyRequest) {
			pr.SetURL(cible)
			pr.Out.Host = ""
			retirerFitra(pr.Out.Header)
		},
		Transport:     preuveur{p},
		FlushInterval: -1, // chaque morceau (SSE) part tout de suite
		ModifyResponse: func(resp *http.Response) error {
			retirerCORS(resp.Header)
			retirerCookieDuMac(resp.Header)
			return nil
		},
		ErrorHandler: func(w http.ResponseWriter, r *http.Request, err error) {
			c := CodeDe(err)
			if c == CodeInterne {
				c = CodePairInjoignable
			}
			if r.Context().Err() != nil {
				return // l'appli a fermé : rien à dire
			}
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusBadGateway)
			json.NewEncoder(w).Encode(map[string]string{"code": c, "erreur": err.Error()})
		},
	}
}

// sonderAppareil : demande au Mac où en est CET appareil. fitra-connect le note dans sa table (« en_attente » s'il est
// nouveau) et répond avant tout cockpit : appareil_en_attente / appareil_revoque ; un appareil autorisé reçoit le refus
// de route de la liste (la route de sonde n'y est pas), ce qui dit « autorisé » sans rien demander au cockpit.
func (p *pont) sonderAppareil(ctx context.Context) {
	ctx, cancel := context.WithTimeout(ctx, delaiDial)
	defer cancel()
	req, _ := http.NewRequestWithContext(ctx, "GET", "http://"+p.q.HotePort()+"/_fitra/appareil", nil)
	r, err := (&http.Client{Transport: preuveur{p}}).Do(req)
	if err != nil {
		poser(EtatDemarrage, "", "Mac injoignable à la sonde : "+err.Error())
		return
	}
	defer r.Body.Close()
	var c struct {
		Code string `json:"code"`
	}
	json.NewDecoder(io.LimitReader(r.Body, 1<<14)).Decode(&c)
	a := ""
	switch c.Code {
	case "appareil_en_attente":
		a = "en_attente"
	case "appareil_revoque":
		a = "revoque"
	case "route_non_permise", "portee_refusee":
		a = "autorise"
	}
	mu.Lock()
	appareil = a
	if a == "en_attente" {
		detail = "en attente : dis oui sur le Mac"
	}
	mu.Unlock()
}

// Fermer : arrête le mandataire et le nœud, sans fuite. Peut être rappelé ; annule un démarrage en cours.
func Fermer() {
	mu.Lock()
	if annuler != nil {
		annuler()
	}
	mu.Unlock()
	vie.Lock()
	defer vie.Unlock()
	mu.Lock()
	p := courant
	courant = nil
	mu.Unlock()
	if p != nil {
		p.fermer()
	}
	mu.Lock()
	etat, code, detail, appareil = EtatArrete, "", "", ""
	mu.Unlock()
}

func (p *pont) fermer() {
	if p.serveur != nil {
		p.serveur.Close()
	}
	if p.ecoute != nil {
		p.ecoute.Close()
	}
	if p.transp != nil {
		p.transp.CloseIdleConnections()
	}
	p.srv.Close()
}

// Version : le pont et ses briques.
func Version() string {
	ts := "?"
	if bi, ok := debug.ReadBuildInfo(); ok {
		for _, d := range bi.Deps {
			if d.Path == "tailscale.com" {
				ts = d.Version
			}
		}
	}
	return fmt.Sprintf("fitramobile %s (QR v1, tailscale.com %s, %s, %s/%s)", VersionPont, ts, runtime.Version(), runtime.GOOS, runtime.GOARCH)
}

const VersionPont = "1.0.4" // 1.0.4 : la variante (PoserVariante) ; 1.0.3 : le cookie de session et l'amorçage
