package fitramobile

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"go/ast"
	"go/parser"
	"go/token"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"fitra.life/connect/internal/identite"
	"fitra.life/connect/internal/qrv1"
)

func lireEtat(t *testing.T) map[string]string {
	t.Helper()
	var m map[string]string
	if err := json.Unmarshal([]byte(Etat()), &m); err != nil {
		t.Fatalf("Etat n'est pas du JSON : %v : %s", err, Etat())
	}
	return m
}

func TestEtatArreteAuDepart(t *testing.T) {
	Fermer()
	m := lireEtat(t)
	if m["etat"] != EtatArrete || m["chemin"] != "inconnu" {
		t.Fatalf("au départ : %v", m)
	}
	if _, ok := m["detail"]; !ok {
		t.Fatalf("detail absent : %v", m)
	}
	if _, ok := m["code"]; ok {
		t.Fatalf("pas de code hors erreur : %v", m)
	}
}

func TestQRInvalideCodeEtEtat(t *testing.T) {
	Fermer()
	for _, qr := range []string{"", "bonjour", "fitra-connect:2?ctl=x", "fitra-connect:1?ctl=https%3A%2F%2Fa.b&cle=12345678&pair=100.64.0.1&port=1&nom=x"} {
		port, err := DemarrerQR(t.TempDir(), qr)
		if err == nil || port != 0 {
			t.Fatalf("%q : accepté (%d)", qr, port)
		}
		if CodeDe(err) != CodeQRInvalide || !strings.HasPrefix(err.Error(), "qr_invalide: ") {
			t.Fatalf("%q : code %q, message %q", qr, CodeDe(err), err)
		}
		m := lireEtat(t)
		if m["etat"] != EtatErreur || m["code"] != CodeQRInvalide {
			t.Fatalf("%q : état %v", qr, m)
		}
	}
	Fermer()
	if m := lireEtat(t); m["etat"] != EtatArrete {
		t.Fatalf("après Fermer : %v", m)
	}
}

func TestControleInjoignable(t *testing.T) {
	Fermer()
	l, _ := net.Listen("tcp", "127.0.0.1:0")
	adr := l.Addr().String()
	l.Close() // plus personne n'écoute là
	q := qrv1.QR{Ctl: "http://" + adr, Cle: "hskey-auth-essai-12345678", Pair: "100.64.0.1", Port: 4626, Empreinte: strings.Repeat("ab", 32), Nom: "fa-0123456789ab"}
	t0 := time.Now()
	_, err := DemarrerQR(t.TempDir(), q.Chaine())
	if CodeDe(err) != CodeControleInjoignable {
		t.Fatalf("attendu controle_injoignable : %v", err)
	}
	if time.Since(t0) > delaiControle+2*time.Second {
		t.Fatalf("trop lent : %s", time.Since(t0))
	}
	if m := lireEtat(t); m["etat"] != EtatErreur || m["code"] != CodeControleInjoignable {
		t.Fatalf("état : %v", m)
	}
	Fermer()
}

func TestFermerRappelable(t *testing.T) {
	Fermer()
	Fermer()
	Fermer()
	if m := lireEtat(t); m["etat"] != EtatArrete {
		t.Fatalf("%v", m)
	}
}

func TestCodeDe(t *testing.T) {
	cas := map[string]error{
		CodeCleExpiree:          errPont(CodeCleExpiree, "x", nil),
		CodeEmpreinte:           errPont(CodeEmpreinte, "x", errors.New("y")),
		CodePairInjoignable:     errors.New("pair_injoignable: le Mac ne répond pas"),
		CodeInterne:             errors.New("autre chose"),
		CodeControleInjoignable: errPont(CodeControleInjoignable, "x", nil),
	}
	for attendu, err := range cas {
		if c := CodeDe(err); c != attendu {
			t.Errorf("%v : %q au lieu de %q", err, c, attendu)
		}
	}
	if CodeDe(nil) != "" {
		t.Error("nil : code vide attendu")
	}
}

func TestEstCleRefusee(t *testing.T) {
	for _, m := range []string{"invalid pre auth key", "authkey expired", "AuthKey already used", "registering node: auth key not found", "preauthkey expired"} {
		if !estCleRefusee(m) {
			t.Errorf("%q devrait être une clé refusée", m)
		}
	}
	for _, m := range []string{"connection refused", "context deadline exceeded", "no route to host"} {
		if estCleRefusee(m) {
			t.Errorf("%q n'est pas une clé refusée", m)
		}
	}
}

func TestSlug(t *testing.T) {
	cas := map[string]string{"Téléphone de Lou": "fm-t-l-phone-de-lou", "Fold": "fm-fold", "!!!": "fm-appareil", "iPhone 17": "fm-iphone-17"}
	for nom, attendu := range cas {
		if s := slug(nom); s != attendu {
			t.Errorf("%q -> %q (attendu %q)", nom, s, attendu)
		}
	}
	if s := slug(strings.Repeat("a", 200)); len(s) > 40 {
		t.Errorf("trop long : %d", len(s))
	}
}

// pontLocal : le mandataire seul, devant un serveur HTTP local (sans tsnet) : ce qu'il fait des en-têtes et des flux.
// avecJeton : un client HTTP qui pose le jeton du pont (comme l'appli).
type avecJeton struct{ j string }

func (a avecJeton) RoundTrip(r *http.Request) (*http.Response, error) {
	r = r.Clone(r.Context())
	if r.Header.Get(EnTeteJeton) == "" {
		r.Header.Set(EnTeteJeton, a.j)
	}
	return http.DefaultTransport.RoundTrip(r)
}

func pontLocal(t *testing.T, h http.Handler) (string, *pont) {
	t.Helper()
	srv := httptest.NewServer(h)
	t.Cleanup(srv.Close)
	u, _ := url.Parse(srv.URL)
	port, _ := strconv.Atoi(u.Port())
	app, err := identite.Charger(filepath.Join(t.TempDir(), "identite.key"))
	if err != nil {
		t.Fatal(err)
	}
	p := &pont{q: qrv1.QR{Pair: "127.0.0.1", Port: port}, app: app, noeud: "nodekey:" + strings.Repeat("cd", 32), jeton: nouveauJeton(), cookie: nouveauJeton()}
	p.transp = &http.Transport{}
	l, _ := net.Listen("tcp", "127.0.0.1:0")
	p.ecoute = l // pour AdresseAmorce (jamais fermé par p.fermer ici : s.Close le ferme)
	s := &http.Server{Handler: p.mandataire()}
	go s.Serve(l)
	t.Cleanup(func() { s.Close() })
	clientAvant := http.DefaultClient
	http.DefaultClient = &http.Client{Transport: avecJeton{p.jeton}}
	t.Cleanup(func() { http.DefaultClient = clientAvant })
	return "http://" + l.Addr().String(), p
}

func TestMandataireRetireXFitraEtPoseLaPreuve(t *testing.T) {
	var mu sync.Mutex
	var vu http.Header
	base, p := pontLocal(t, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		vu = r.Header.Clone()
		mu.Unlock()
		w.Write([]byte("ok"))
	}))
	req, _ := http.NewRequest("POST", base+"/v1/ia/conversation?x=1", strings.NewReader("{}"))
	req.Header.Set("X-Fitra-Appareil", "v1.forge.forge")
	req.Header.Add("X-Fitra-Appareil", "v1.deux.deux")
	req.Header.Set("x-fitra-preuve", "forgee")
	req.Header.Set("X-FITRA-PORTEES", "administrer")
	req.Header.Set("X-Fitra-Autre", "z")
	req.Header.Set("X-Autre", "garde")
	r, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	io.ReadAll(r.Body)
	r.Body.Close()
	mu.Lock()
	defer mu.Unlock()
	for k := range vu {
		if strings.HasPrefix(strings.ToLower(k), "x-fitra-") && k != identite.EnTetePreuve {
			t.Errorf("en-tête de l'appli transmis : %s: %v", k, vu[k])
		}
	}
	if vu.Get("X-Autre") != "garde" {
		t.Error("un en-tête ordinaire doit passer")
	}
	pr := vu.Values(identite.EnTetePreuve)
	if len(pr) != 1 || pr[0] == "forgee" {
		t.Fatalf("une seule preuve, la nôtre : %v", pr)
	}
	if _, err := identite.VerifierPreuve(pr[0], p.noeud, time.Now()); err != nil {
		t.Fatalf("la preuve doit se vérifier pour NOTRE nœud : %v", err)
	}
}

func TestMandataireConnectionNeRetirePasLaPreuve(t *testing.T) {
	var vu http.Header
	base, _ := pontLocal(t, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { vu = r.Header.Clone() }))
	req, _ := http.NewRequest("GET", base+"/", nil)
	req.Header.Set("Connection", "X-Fitra-Preuve, keep-alive")
	r, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	r.Body.Close()
	if len(vu.Values(identite.EnTetePreuve)) != 1 {
		t.Fatalf("« Connection: X-Fitra-Preuve » ne doit pas retirer la preuve : %v", vu)
	}
}

// Le flux SSE passe morceau par morceau : le client lit le premier « texte » bien avant que le serveur écrive « fin ».
func TestMandataireSSESansTampon(t *testing.T) {
	const pas = 400 * time.Millisecond
	base, _ := pontLocal(t, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		fl := w.(http.Flusher)
		for i := 0; i < 3; i++ {
			io.WriteString(w, "event: texte\ndata: {\"index\":"+strconv.Itoa(i)+"}\n\n")
			fl.Flush()
			time.Sleep(pas)
		}
		io.WriteString(w, "event: fin\ndata: {}\n\n")
	}))
	r, err := http.DefaultClient.Post(base+"/v1/ia/conversation", "application/json", strings.NewReader("{}"))
	if err != nil {
		t.Fatal(err)
	}
	defer r.Body.Close()
	var temps []time.Time
	sc := bufio.NewScanner(r.Body)
	t0 := time.Now()
	for sc.Scan() {
		if strings.HasPrefix(sc.Text(), "event: ") {
			temps = append(temps, time.Now())
		}
	}
	if len(temps) != 4 {
		t.Fatalf("4 événements attendus, %d", len(temps))
	}
	if d := temps[3].Sub(temps[0]); d < 2*pas {
		t.Fatalf("le premier texte et la fin sont arrivés ensemble (%s) : le flux a été retenu", d)
	}
	if d := temps[0].Sub(t0); d > pas {
		t.Fatalf("le premier texte arrive trop tard (%s)", d)
	}
}

func TestMandataireMacInjoignable502(t *testing.T) {
	_, p := pontLocal(t, http.NotFoundHandler())
	l, _ := net.Listen("tcp", "127.0.0.1:0")
	p.q.Port = l.Addr().(*net.TCPAddr).Port
	l.Close()
	l2, _ := net.Listen("tcp", "127.0.0.1:0")
	s2 := &http.Server{Handler: p.mandataire()} // la cible est lue à la construction : après le changement de port
	go s2.Serve(l2)
	defer s2.Close()
	base := "http://" + l2.Addr().String()
	p.transp = &http.Transport{DialContext: func(ctx context.Context, n, a string) (net.Conn, error) {
		c, err := (&net.Dialer{}).DialContext(ctx, n, a)
		if err != nil {
			return nil, errPont(CodePairInjoignable, "le Mac ne répond pas", err)
		}
		return c, nil
	}}
	r, err := http.DefaultClient.Get(base + "/v1/ia/conversation")
	if err != nil {
		t.Fatal(err)
	}
	defer r.Body.Close()
	var m map[string]string
	json.NewDecoder(r.Body).Decode(&m)
	if r.StatusCode != 502 || m["code"] != CodePairInjoignable {
		t.Fatalf("%d %v", r.StatusCode, m)
	}
}

// Un flux qui n'est pas du SSE (NDJSON, comme la porte locale) passe aussi morceau par morceau.
func TestMandataireNDJSONSansTampon(t *testing.T) {
	const pas = 400 * time.Millisecond
	base, _ := pontLocal(t, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/x-ndjson")
		fl := w.(http.Flusher)
		for i := 0; i < 3; i++ {
			io.WriteString(w, "{\"type\":\"texte\",\"index\":"+strconv.Itoa(i)+"}\n")
			fl.Flush()
			time.Sleep(pas)
		}
	}))
	r, err := http.DefaultClient.Get(base + "/flux")
	if err != nil {
		t.Fatal(err)
	}
	defer r.Body.Close()
	var temps []time.Time
	sc := bufio.NewScanner(r.Body)
	for sc.Scan() {
		temps = append(temps, time.Now())
	}
	if len(temps) != 3 {
		t.Fatalf("3 lignes attendues, %d", len(temps))
	}
	if d := temps[2].Sub(temps[0]); d < pas {
		t.Fatalf("les lignes sont arrivées ensemble (%s) : le flux a été retenu", d)
	}
}

// Le jeton du mandataire : sans lui (ou faux), 401 et RIEN ne part vers le Mac ; avec lui, il ne part pas non plus.
func TestMandataireJeton(t *testing.T) {
	var mu sync.Mutex
	vus := 0
	var vu http.Header
	base, p := pontLocal(t, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		vus++
		vu = r.Header.Clone()
		mu.Unlock()
	}))
	nu := &http.Client{}
	for _, j := range []string{"", "faux", p.jeton[:63], p.jeton + "0", strings.ToUpper(p.jeton)} {
		req, _ := http.NewRequest("POST", base+"/v1/ia/conversation", strings.NewReader("{}"))
		if j != "" {
			req.Header.Set(EnTeteJeton, j)
		}
		r, err := nu.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		var m map[string]string
		json.NewDecoder(r.Body).Decode(&m)
		r.Body.Close()
		if r.StatusCode != 401 || m["code"] != "jeton_pont" {
			t.Errorf("jeton %q : %d %v", j, r.StatusCode, m)
		}
	}
	mu.Lock()
	if vus != 0 {
		t.Fatalf("%d requête(s) parties vers le Mac sans le bon jeton", vus)
	}
	mu.Unlock()
	req, _ := http.NewRequest("POST", base+"/v1/ia/conversation", strings.NewReader("{}"))
	req.Header.Set(EnTeteJeton, p.jeton)
	r, err := nu.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	r.Body.Close()
	mu.Lock()
	defer mu.Unlock()
	if r.StatusCode != 200 || vus != 1 {
		t.Fatalf("avec le jeton : %d, %d requête(s)", r.StatusCode, vus)
	}
	if vu.Get(EnTeteJeton) != "" {
		t.Fatal("le jeton est parti vers le Mac")
	}
}

// Un pont sans jeton (jamais fabriqué ainsi, mais la garde ne doit pas s'ouvrir) : rien ne passe, même sans en-tête.
func TestMandataireJetonVideFerme(t *testing.T) {
	vus := 0
	base, p := pontLocal(t, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { vus++ }))
	p.jeton = ""
	l, _ := net.Listen("tcp", "127.0.0.1:0")
	s := &http.Server{Handler: p.mandataire()}
	go s.Serve(l)
	defer s.Close()
	_ = base
	r, err := (&http.Client{}).Get("http://" + l.Addr().String() + "/v1/ia/conversation")
	if err != nil {
		t.Fatal(err)
	}
	r.Body.Close()
	if r.StatusCode != 401 || vus != 0 {
		t.Fatalf("jeton vide : %d, %d requête(s) parties", r.StatusCode, vus)
	}
}

// Le jeton est comparé en temps constant : lecture du SOURCE (un test de temps serait trop bruité pour trancher).
// Toute comparaison == / != où entre le jeton est refusée, sauf « jeton == "" » ; et un appel à
// subtle.ConstantTimeCompare doit porter le jeton.
func TestJetonCompareEnTempsConstant(t *testing.T) {
	fs := token.NewFileSet()
	f, err := parser.ParseFile(fs, "fitramobile.go", nil, 0)
	if err != nil {
		t.Fatal(err)
	}
	estJeton := func(e ast.Expr) bool {
		switch x := e.(type) {
		case *ast.SelectorExpr:
			return x.Sel.Name == "jeton"
		case *ast.CallExpr: // r.Header.Get(EnTeteJeton) et []byte(p.jeton)
			if s, ok := x.Fun.(*ast.SelectorExpr); ok && s.Sel.Name == "Get" && len(x.Args) == 1 {
				if id, ok := x.Args[0].(*ast.Ident); ok && id.Name == "EnTeteJeton" {
					return true
				}
			}
		}
		return false
	}
	vide := func(e ast.Expr) bool { b, ok := e.(*ast.BasicLit); return ok && b.Value == `""` }
	appels := 0
	ast.Inspect(f, func(n ast.Node) bool {
		switch x := n.(type) {
		case *ast.BinaryExpr:
			if (x.Op == token.EQL || x.Op == token.NEQ) && (estJeton(x.X) || estJeton(x.Y)) && !vide(x.X) && !vide(x.Y) {
				t.Errorf("%s : comparaison directe du jeton", fs.Position(x.Pos()))
			}
		case *ast.CallExpr:
			if s, ok := x.Fun.(*ast.SelectorExpr); ok && s.Sel.Name == "ConstantTimeCompare" {
				for _, a := range x.Args {
					ast.Inspect(a, func(m ast.Node) bool {
						if e, ok := m.(ast.Expr); ok && estJeton(e) {
							appels++
							return false
						}
						return true
					})
				}
			}
		}
		return true
	})
	if appels < 2 {
		t.Fatalf("subtle.ConstantTimeCompare doit comparer l'en-tête reçu et le jeton (%d opérande(s) trouvée(s))", appels)
	}
}

func TestJetonNeuf(t *testing.T) {
	vus := map[string]bool{}
	for i := 0; i < 100; i++ {
		j := nouveauJeton()
		if len(j) != 64 || strings.Trim(j, "0123456789abcdef") != "" || vus[j] {
			t.Fatalf("jeton %q", j)
		}
		vus[j] = true
	}
}
