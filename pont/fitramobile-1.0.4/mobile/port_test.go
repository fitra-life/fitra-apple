package fitramobile

// Le port préféré du mandataire : l'origine de la WebView (http://127.0.0.1:<port>) reste la même d'un démarrage à
// l'autre, donc son localStorage aussi. Libre : pris ; occupé : repli annoncé (le port rendu) ; 0 : au hasard.

import (
	"go/ast"
	"go/parser"
	"go/token"
	"io"
	"net"
	"net/http"
	"net/http/cookiejar"
	"net/url"
	"path/filepath"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"

	"fitra.life/connect/internal/identite"
	"fitra.life/connect/internal/qrv1"
)

// pontOuvert : un pont dont le mandataire est ouvert par p.ouvrir (le vrai chemin de lancer), devant `mac`.
func pontOuvert(t *testing.T, mac http.Handler, portPrefere int) *pont {
	t.Helper()
	srv := &http.Server{Handler: mac}
	lm, _ := net.Listen("tcp", "127.0.0.1:0")
	go srv.Serve(lm)
	t.Cleanup(func() { srv.Close() })
	app, err := identite.Charger(filepath.Join(t.TempDir(), "identite.key"))
	if err != nil {
		t.Fatal(err)
	}
	p := &pont{q: qrv1.QR{Pair: "127.0.0.1", Port: lm.Addr().(*net.TCPAddr).Port}, app: app,
		noeud: "nodekey:" + strings.Repeat("cd", 32), jeton: nouveauJeton(), cookie: nouveauJeton(), transp: &http.Transport{}}
	if err := p.ouvrir(portPrefere); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { p.serveur.Close() })
	return p
}

func portDe(p *pont) int { return p.ecoute.Addr().(*net.TCPAddr).Port }

// portLibre : un port que personne n'écoute (à l'instant).
func portLibre(t *testing.T) int {
	t.Helper()
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	port := l.Addr().(*net.TCPAddr).Port
	l.Close()
	return port
}

// avecCourant : l'API (AdresseAmorce, Jeton) voit ce pont pendant le test.
func avecCourant(t *testing.T, p *pont) {
	t.Helper()
	mu.Lock()
	avant := courant
	courant = p
	mu.Unlock()
	t.Cleanup(func() { mu.Lock(); courant = avant; mu.Unlock() })
}

// l'en-tête ET le cookie marchent sur ce port : amorçage par AdresseAmorce, puis une page et un fetch au cookie seul.
func enTeteEtCookieMarchent(t *testing.T, p *pont, mac *fauxMac) {
	t.Helper()
	avecCourant(t, p)
	base := "http://127.0.0.1:" + strconv.Itoa(portDe(p))
	adr := AdresseAmorce("/parler")
	if !strings.HasPrefix(adr, base+CheminAmorce) {
		t.Fatalf("AdresseAmorce doit nommer le VRAI port (%d) : %q", portDe(p), adr)
	}
	avant := mac.nombre()
	req, _ := http.NewRequest("GET", base+"/api/interface", nil)
	req.Header.Set(EnTeteJeton, Jeton())
	if r, _ := faire(t, clientNu(), req); r.StatusCode != 200 {
		t.Fatalf("l'en-tête sur le port %d : %d", portDe(p), r.StatusCode)
	}
	jar, _ := cookiejar.New(nil)
	cl := &http.Client{Jar: jar, CheckRedirect: func(r *http.Request, _ []*http.Request) error { r.Header.Del(EnTeteJeton); return nil }}
	req, _ = http.NewRequest("GET", adr, nil)
	req.Header.Set(EnTeteJeton, Jeton())
	if r, corps := faire(t, cl, req); r.StatusCode != 200 || string(corps) != "ok" {
		t.Fatalf("amorçage puis page sur le port %d : %d %q", portDe(p), r.StatusCode, corps)
	}
	req, _ = http.NewRequest("GET", base+"/api/interface", nil)
	if r, _ := faire(t, cl, req); r.StatusCode != 200 {
		t.Fatalf("fetch au cookie seul sur le port %d : %d", portDe(p), r.StatusCode)
	}
	if mac.nombre() != avant+3 {
		t.Fatalf("%d requête(s) au Mac, 3 attendues", mac.nombre()-avant)
	}
	if v := mac.dernier().Header.Get("Cookie"); strings.Contains(v, NomCookie) {
		t.Fatalf("le Mac reçoit le cookie du pont : %q", v)
	}
}

func TestPortPrefereLibrePris(t *testing.T) {
	libre := portLibre(t)
	mac := &fauxMac{}
	p := pontOuvert(t, mac, libre)
	if portDe(p) != libre {
		t.Fatalf("port préféré libre %d : le mandataire écoute sur %d", libre, portDe(p))
	}
	enTeteEtCookieMarchent(t, p, mac)
}

// Occupé (par une autre appli, ou un démarrage qui traîne) : repli sur un autre port, rendu ; rien ne va à l'occupant.
func TestPortPrefereOccupeRepli(t *testing.T) {
	var recu atomic.Int32
	occupant := &http.Server{Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		recu.Add(1)
		io.WriteString(w, "occupant")
	})}
	lo, _ := net.Listen("tcp", "127.0.0.1:0")
	go occupant.Serve(lo)
	defer occupant.Close()
	occ := lo.Addr().(*net.TCPAddr).Port
	mac := &fauxMac{}
	p := pontOuvert(t, mac, occ)
	if portDe(p) == occ || portDe(p) <= 0 {
		t.Fatalf("port préféré occupé %d : le mandataire doit se replier (il écoute sur %d)", occ, portDe(p))
	}
	enTeteEtCookieMarchent(t, p, mac)
	if strings.Contains(AdresseAmorce(""), ":"+strconv.Itoa(occ)+"/") {
		t.Fatal("après un repli, l'adresse d'amorçage nomme le port de l'occupant")
	}
	if recu.Load() != 0 {
		t.Fatalf("l'occupant a reçu %d requête(s)", recu.Load())
	}
	// témoin : l'occupant écoute bien sur ce port (sinon le repli ne prouverait rien)
	r, err := http.Get("http://127.0.0.1:" + strconv.Itoa(occ) + "/")
	if err != nil {
		t.Fatal(err)
	}
	b, _ := io.ReadAll(r.Body)
	r.Body.Close()
	if string(b) != "occupant" {
		t.Fatalf("témoin : l'occupant ne répond pas (%q)", b)
	}
}

// 0 garde le comportement d'avant (au hasard) ; un port hors bornes aussi (repli, pas d'erreur).
func TestPortZeroAuHasard(t *testing.T) {
	mac := &fauxMac{}
	vus := map[int]bool{}
	for _, pp := range []int{0, 0, -1, 70000} {
		p := pontOuvert(t, mac, pp)
		if portDe(p) <= 0 || vus[portDe(p)] {
			t.Fatalf("port préféré %d : %d", pp, portDe(p))
		}
		vus[portDe(p)] = true
	}
	p := pontOuvert(t, mac, 0)
	enTeteEtCookieMarchent(t, p, mac)
}

// La relance au MÊME port : l'origine (et le localStorage) reste ; le cookie du démarrage précédent, que la WebView
// garde pour cette origine, est refusé (401) ; le nouvel amorçage le remplace.
func TestPortRelanceMemeOrigine(t *testing.T) {
	libre := portLibre(t)
	mac := &fauxMac{}
	p1 := pontOuvert(t, mac, libre)
	base := "http://127.0.0.1:" + strconv.Itoa(libre)
	jar, _ := cookiejar.New(nil)
	cl := &http.Client{Jar: jar, CheckRedirect: func(r *http.Request, _ []*http.Request) error { r.Header.Del(EnTeteJeton); return nil }}
	req, _ := http.NewRequest("GET", base+CheminAmorce, nil)
	req.Header.Set(EnTeteJeton, p1.jeton)
	if r, _ := faire(t, cl, req); r.StatusCode != 200 {
		t.Fatalf("premier démarrage : %d", r.StatusCode)
	}
	p1.serveur.Close() // Fermer
	p2 := pontOuvert(t, mac, libre)
	if portDe(p2) != libre {
		t.Fatalf("relance : le port préféré %d (libéré) doit être repris, pas %d", libre, portDe(p2))
	}
	req, _ = http.NewRequest("GET", base+"/api/interface", nil)
	if r, corps := faire(t, cl, req); r.StatusCode != 401 || codeDuCorps(corps) != "jeton_pont" {
		t.Fatalf("le cookie du démarrage précédent, même origine : %d %s", r.StatusCode, corps)
	}
	req, _ = http.NewRequest("GET", base+CheminAmorce, nil)
	req.Header.Set(EnTeteJeton, p2.jeton)
	if r, _ := faire(t, cl, req); r.StatusCode != 200 {
		t.Fatalf("nouvel amorçage : %d", r.StatusCode)
	}
	u, _ := url.Parse(base)
	if cs := jar.Cookies(u); len(cs) != 1 || cs[0].Value != p2.cookie {
		t.Fatalf("le nouvel amorçage doit REMPLACER le cookie : %d cookie(s)", len(cs))
	}
	req, _ = http.NewRequest("GET", base+"/api/interface", nil)
	if r, _ := faire(t, cl, req); r.StatusCode != 200 {
		t.Fatalf("après le nouvel amorçage : %d", r.StatusCode)
	}
}

// Le port préféré passe de l'API jusqu'à p.ouvrir, sans être perdu en route (lecture du SOURCE : lancer a besoin de
// tsnet ; le banc le joue en vrai, TestBancPortPrefere).
func TestPortPrefereVaJusquAOuvrir(t *testing.T) {
	f, err := parser.ParseFile(token.NewFileSet(), "fitramobile.go", nil, 0)
	if err != nil {
		t.Fatal(err)
	}
	// fonction -> l'appel qu'elle doit faire avec SON portPrefere en dernier argument
	chaine := map[string]string{
		"DemarrerQRSurPort":           "demarrerTexte",
		"DemarrerQRAvecCoffreSurPort": "demarrerTexte",
		"demarrerTexte":               "demarrer",
		"demarrer":                    "lancer",
		"lancer":                      "ouvrir",
		"ouvrir":                      "ecouterLocal",
	}
	vus := map[string]bool{}
	for _, d := range f.Decls {
		fd, ok := d.(*ast.FuncDecl)
		if !ok {
			continue
		}
		suivant, ok := chaine[fd.Name.Name]
		if !ok {
			continue
		}
		ast.Inspect(fd.Body, func(n ast.Node) bool {
			call, ok := n.(*ast.CallExpr)
			if !ok || len(call.Args) == 0 {
				return true
			}
			nom := ""
			switch fn := call.Fun.(type) {
			case *ast.Ident:
				nom = fn.Name
			case *ast.SelectorExpr:
				nom = fn.Sel.Name
			}
			if nom != suivant {
				return true
			}
			if id, ok := call.Args[len(call.Args)-1].(*ast.Ident); ok && id.Name == "portPrefere" {
				vus[fd.Name.Name] = true
			} else {
				t.Errorf("%s appelle %s sans son portPrefere", fd.Name.Name, suivant)
			}
			return true
		})
	}
	for f := range chaine {
		if !vus[f] {
			t.Errorf("%s ne passe pas portPrefere à %s", f, chaine[f])
		}
	}
}

// Sur le banc (vrai tsnet) : DemarrerQRSurPort prend le port préféré, puis se replie s'il est occupé.
func TestBancPortPrefere(t *testing.T) {
	banc(t)
	qr := nouveauQR(t, "test-port", "5m")
	d := dossierCourt(t)
	libre := portLibre(t)
	port, err := DemarrerQRSurPort(d, qr, libre)
	if err != nil {
		t.Fatal(err)
	}
	defer Fermer()
	if port != libre {
		t.Fatalf("port préféré libre %d : %d", libre, port)
	}
	Fermer()
	lo, _ := net.Listen("tcp", "127.0.0.1:"+strconv.Itoa(libre))
	defer lo.Close()
	port, err = DemarrerQRSurPort(d, qr, libre)
	if err != nil {
		t.Fatal(err)
	}
	if port == libre || port <= 0 || !strings.Contains(AdresseAmorce(""), ":"+strconv.Itoa(port)+"/") {
		t.Fatalf("port occupé : %d, adresse %q", port, AdresseAmorce(""))
	}
}
