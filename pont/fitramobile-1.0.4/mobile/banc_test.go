package fitramobile

// De bout en bout contre scripts/banc-local.sh (deux nœuds tsnet sur ce Mac : celui du « Mac de banc », et celui
// de ce test, qui joue le téléphone). Ne tourne que si le banc tourne :
//
//	FITRA_BANC=/private/tmp/fitra-banc ../scripts/banc-local.sh demarrer
//	FITRA_BANC=/private/tmp/fitra-banc go test -tags "$TAGS" -run Banc -v .

import (
	"bufio"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"testing"
	"time"

	"fitra.life/connect/internal/qrv1"
)

func banc(t *testing.T) string {
	t.Helper()
	b := os.Getenv("FITRA_BANC")
	if b == "" {
		t.Skip("FITRA_BANC absent : le banc local ne tourne pas")
	}
	return b
}

// nouveauQR : un QR neuf du banc (nouvelle clé d'association ; le banc autorise le premier appareil qui arrive).
func nouveauQR(t *testing.T, nom, duree string) string {
	t.Helper()
	script, _ := filepath.Abs("../scripts/banc-local.sh")
	c := exec.Command(script, "qr", "--nom", nom, "--duree", duree, "--chaine-seule")
	c.Env = append(os.Environ(), "FITRA_BANC="+banc(t), "BANC_BIN="+filepath.Join(banc(t), "bin"))
	out, err := c.CombinedOutput()
	if err != nil {
		t.Fatalf("banc qr : %v : %s", err, out)
	}
	for _, l := range strings.Split(string(out), "\n") {
		if strings.HasPrefix(l, "fitra-connect:1?") {
			return l
		}
	}
	t.Fatalf("pas de QR : %s", out)
	return ""
}

// dossierCourt : un dossier d'état par « téléphone ».
func dossierCourt(t *testing.T) string {
	t.Helper()
	d, err := os.MkdirTemp(filepath.Join(banc(t)), "tel-")
	if err != nil {
		t.Fatal(err)
	}
	return d
}

type evenement struct {
	nom  string
	data string
	t    time.Time
}

func lireSSE(t *testing.T, r io.Reader) []evenement {
	t.Helper()
	var evs []evenement
	sc := bufio.NewScanner(r)
	var cur evenement
	for sc.Scan() {
		l := sc.Text()
		switch {
		case strings.HasPrefix(l, "event: "):
			cur = evenement{nom: strings.TrimPrefix(l, "event: "), t: time.Now()}
		case strings.HasPrefix(l, "data: "):
			cur.data = strings.TrimPrefix(l, "data: ")
		case strings.HasPrefix(l, ": ping"):
			evs = append(evs, evenement{nom: ": ping", t: time.Now()})
		case l == "" && cur.nom != "":
			evs = append(evs, cur)
			cur = evenement{}
		}
	}
	return evs
}

func derniereLigneBouchon(t *testing.T) map[string]any {
	t.Helper()
	b, err := os.ReadFile(filepath.Join(banc(t), "bouchon.jsonl"))
	if err != nil {
		t.Fatal(err)
	}
	l := strings.Split(strings.TrimSpace(string(b)), "\n")
	var m map[string]any
	if err := json.Unmarshal([]byte(l[len(l)-1]), &m); err != nil {
		t.Fatal(err)
	}
	return m
}

func converser(t *testing.T, port int, entetes map[string]string) (*http.Response, error) {
	req, _ := http.NewRequest("POST", fmt.Sprintf("http://127.0.0.1:%d/v1/ia/conversation", port),
		strings.NewReader(`{"langue":"fr","conversation_id":"6f1c2d3e-4a5b-4c6d-8e7f-0a1b2c3d4e5f","messages":[{"role":"personne","texte":"Salam"}]}`))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set(EnTeteJeton, Jeton())
	for k, v := range entetes {
		req.Header.Set(k, v)
	}
	return http.DefaultClient.Do(req)
}

func TestBancSSEDeBoutEnBout(t *testing.T) {
	banc(t)
	qr := nouveauQR(t, "test-sse", "5m")
	t0 := time.Now()
	port, err := DemarrerQR(dossierCourt(t), qr)
	if err != nil {
		t.Fatalf("DemarrerQR : %v", err)
	}
	defer Fermer()
	t.Logf("pont en ligne en %s sur 127.0.0.1:%d ; état %s", time.Since(t0).Round(time.Millisecond), port, Etat())
	// le banc dit oui au premier appareil nouveau : attendre qu'il l'ait fait
	var r *http.Response
	for i := 0; i < 40; i++ {
		r, err = converser(t, port, map[string]string{"X-Fitra-Appareil": "v1.forge.par-l-appli", "X-Fitra-Preuve": "forgee"})
		if err != nil {
			t.Fatal(err)
		}
		if r.StatusCode == 200 {
			break
		}
		b, _ := io.ReadAll(r.Body)
		r.Body.Close()
		t.Logf("essai %d : %d %s", i, r.StatusCode, strings.TrimSpace(string(b)))
		time.Sleep(250 * time.Millisecond)
	}
	if r.StatusCode != 200 {
		t.Fatalf("statut %d", r.StatusCode)
	}
	tReq := time.Now()
	evs := lireSSE(t, r.Body)
	r.Body.Close()
	var noms []string
	for _, e := range evs {
		noms = append(noms, fmt.Sprintf("%s@+%dms", e.nom, e.t.Sub(tReq).Milliseconds()))
	}
	t.Logf("événements : %s", strings.Join(noms, " "))
	if len(evs) != 5 || evs[0].nom != "texte" || evs[1].nom != "texte" || evs[2].nom != ": ping" || evs[3].nom != "texte" || evs[4].nom != "fin" {
		t.Fatalf("suite inattendue : %v", noms)
	}
	// morceau par morceau : le bouchon espace ses événements de 300 ms ; s'ils étaient retenus, ils arriveraient ensemble
	if d := evs[4].t.Sub(evs[0].t); d < 600*time.Millisecond {
		t.Fatalf("texte et fin arrivés ensemble (%s) : le flux a été retenu", d)
	}
	if d := evs[3].t.Sub(evs[1].t); d < 250*time.Millisecond {
		t.Fatalf("deux textes arrivés ensemble (%s)", d)
	}
	// ce que le bouchon (le « cockpit ») a reçu : UN en-tête signé par le Mac, jamais celui de l'appli, jamais la preuve
	m := derniereLigneBouchon(t)
	t.Logf("bouchon : %v", m)
	fx, _ := m["x_fitra"].(map[string]any)
	if _, ok := fx["X-Fitra-Preuve"]; ok {
		t.Fatal("X-Fitra-Preuve est arrivée au cockpit")
	}
	va, _ := fx["X-Fitra-Appareil"].([]any)
	if len(va) != 1 {
		t.Fatalf("un seul X-Fitra-Appareil attendu : %v", fx)
	}
	if s, _ := va[0].(string); strings.Contains(s, "forge") {
		t.Fatalf("l'en-tête forgé par l'appli est arrivé : %s", s)
	}
	if m["signe_verifie"] != true || m["appareil_nom"] == "" {
		t.Fatalf("l'en-tête arrivé doit être celui, signé, du Mac : %v", m)
	}
	var e map[string]string
	json.Unmarshal([]byte(Etat()), &e)
	if e["etat"] != EtatEnLigne || (e["chemin"] != "direct" && e["chemin"] != "relais") {
		t.Fatalf("état : %v", e)
	}
	t.Logf("Etat() = %s", Etat())
	Fermer()
	json.Unmarshal([]byte(Etat()), &e)
	if e["etat"] != EtatArrete {
		t.Fatalf("après Fermer : %v", e)
	}
	if c, err := net.DialTimeout("tcp", fmt.Sprintf("127.0.0.1:%d", port), time.Second); err == nil {
		c.Close()
		t.Fatal("le mandataire écoute encore après Fermer")
	}
	Fermer() // rappelable
}

func TestBancRelanceSansCle(t *testing.T) {
	banc(t)
	qr := nouveauQR(t, "test-relance", "5m")
	d := dossierCourt(t)
	if _, err := DemarrerQR(d, qr); err != nil {
		t.Fatalf("premier démarrage : %v", err)
	}
	Fermer()
	// même QR (clé déjà utilisée) : l'état du nœud est gardé, la clé ne resert pas
	t0 := time.Now()
	port, err := DemarrerQR(d, qr)
	if err != nil {
		t.Fatalf("relance avec le même QR : %v", err)
	}
	t.Logf("relance en %s (port %d)", time.Since(t0).Round(time.Millisecond), port)
	Fermer()
}

func TestBancCleDejaUtilisee(t *testing.T) {
	banc(t)
	qr := nouveauQR(t, "test-usage", "5m")
	if _, err := DemarrerQR(dossierCourt(t), qr); err != nil {
		t.Fatalf("premier : %v", err)
	}
	Fermer()
	_, err := DemarrerQR(dossierCourt(t), qr) // un AUTRE téléphone, même QR
	t.Logf("erreur : %v", err)
	if CodeDe(err) != CodeCleExpiree {
		t.Fatalf("attendu cle_expiree : %v", err)
	}
	var e map[string]string
	json.Unmarshal([]byte(Etat()), &e)
	if e["etat"] != EtatErreur || e["code"] != CodeCleExpiree {
		t.Fatalf("état : %v", e)
	}
	Fermer()
}

func TestBancCleExpiree(t *testing.T) {
	banc(t)
	qr := nouveauQR(t, "test-expire", "1s")
	time.Sleep(2500 * time.Millisecond)
	_, err := DemarrerQR(dossierCourt(t), qr)
	t.Logf("erreur : %v", err)
	if CodeDe(err) != CodeCleExpiree {
		t.Fatalf("attendu cle_expiree : %v", err)
	}
	Fermer()
}

func TestBancMauvaiseEmpreinte(t *testing.T) {
	banc(t)
	qr := nouveauQR(t, "test-empreinte", "5m")
	i := strings.Index(qr, "empreinte=") + len("empreinte=")
	faux := qr[:i] + strings.Repeat("0", 64) + qr[i+64:]
	_, err := DemarrerQR(dossierCourt(t), faux)
	t.Logf("erreur : %v", err)
	if CodeDe(err) != CodeEmpreinte {
		t.Fatalf("attendu empreinte : %v", err)
	}
	var e map[string]string
	json.Unmarshal([]byte(Etat()), &e)
	if e["etat"] != EtatErreur || e["code"] != CodeEmpreinte {
		t.Fatalf("état : %v", e)
	}
	Fermer()
}

func TestBancPairInjoignable(t *testing.T) {
	banc(t)
	avant := delaiPair
	delaiPair = 6 * time.Second
	defer func() { delaiPair = avant }()
	qr := nouveauQR(t, "test-pair", "5m")
	// une adresse du réseau privé que Headscale n'a pas donnée (il les donne dans l'ordre depuis 100.64.0.1 ; le banc en a déjà donné plus de 100)
	faux := strings.Replace(qr, "pair=100.64.0.1&", "pair=100.127.254.253&", 1)
	if faux == qr {
		t.Skip("le Mac de banc n'est pas 100.64.0.1")
	}
	_, err := DemarrerQR(dossierCourt(t), faux)
	t.Logf("erreur : %v", err)
	if CodeDe(err) != CodePairInjoignable {
		t.Fatalf("attendu pair_injoignable : %v", err)
	}
	Fermer()
}

// coffreMemoire : un Coffre comme l'appli le ferait (Trousseau, Keystore), en mémoire.
type coffreMemoire struct {
	mu sync.Mutex
	m  map[string][]byte
}

func (c *coffreMemoire) Lire(cle string) ([]byte, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	return append([]byte(nil), c.m[cle]...), nil
}

func (c *coffreMemoire) Ecrire(cle string, val []byte) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if len(val) == 0 {
		delete(c.m, cle)
		return nil
	}
	c.m[cle] = append([]byte(nil), val...)
	return nil
}

func TestBancCoffre(t *testing.T) {
	banc(t)
	qr := nouveauQR(t, "test-coffre", "5m")
	c := &coffreMemoire{m: map[string][]byte{}}
	d := dossierCourt(t)
	port, err := DemarrerQRAvecCoffre(d, c, qr)
	if err != nil {
		t.Fatalf("DemarrerQRAvecCoffre : %v", err)
	}
	var r *http.Response
	for i := 0; i < 40; i++ {
		if r, err = converser(t, port, nil); err != nil {
			t.Fatal(err)
		}
		if r.StatusCode == 200 {
			break
		}
		r.Body.Close()
		time.Sleep(250 * time.Millisecond)
	}
	if r.StatusCode != 200 {
		t.Fatalf("statut %d", r.StatusCode)
	}
	evs := lireSSE(t, r.Body)
	r.Body.Close()
	if len(evs) != 5 || evs[4].nom != "fin" {
		t.Fatalf("flux : %v", evs)
	}
	Fermer()
	var cles []string
	for k := range c.m {
		cles = append(cles, k)
	}
	t.Logf("clés du coffre : %v", cles)
	for _, k := range []string{"fitra-identite", "_machinekey", "_current-profile"} {
		if len(c.m[k]) == 0 {
			t.Errorf("%s absent du coffre", k)
		}
	}
	// aucun secret en fichier
	filepath.Walk(d, func(p string, fi os.FileInfo, err error) error {
		if err == nil && !fi.IsDir() {
			t.Errorf("fichier écrit malgré le coffre : %s", p)
		}
		return nil
	})
	// relance : même coffre, même QR (clé déjà utilisée) : l'état vient du coffre
	if _, err := DemarrerQRAvecCoffre(d, c, qr); err != nil {
		t.Fatalf("relance depuis le coffre : %v", err)
	}
	Fermer()
	// témoin : un coffre VIDE avec le même QR doit échouer (la clé a servi) : c'est bien le coffre qui portait l'état
	if _, err := DemarrerQRAvecCoffre(dossierCourt(t), &coffreMemoire{m: map[string][]byte{}}, qr); CodeDe(err) != CodeCleExpiree {
		t.Fatalf("coffre vide + clé usée : attendu cle_expiree, %v", err)
	}
	Fermer()
}

func fdOuverts(t *testing.T) int {
	t.Helper()
	out, err := exec.Command("lsof", "-n", "-P", "-p", fmt.Sprint(os.Getpid())).Output()
	if err != nil {
		t.Fatal(err)
	}
	return strings.Count(string(out), "\n") - 1
}

// Fermer sans fuite : après un premier tour (qui installe ce que le processus garde une fois pour toutes), trois
// tours démarrer/fermer ne laissent ni goroutine ni descripteur de plus.
func TestBancFermerSansFuite(t *testing.T) {
	banc(t)
	qr := nouveauQR(t, "test-fuite", "5m")
	d := dossierCourt(t)
	if _, err := DemarrerQR(d, qr); err != nil {
		t.Fatal(err)
	}
	Fermer()
	time.Sleep(2 * time.Second)
	g0, f0 := runtime.NumGoroutine(), fdOuverts(t)
	for i := 0; i < 3; i++ {
		port, err := DemarrerQR(d, qr)
		if err != nil {
			t.Fatalf("tour %d : %v", i, err)
		}
		if r, err := converser(t, port, nil); err == nil {
			io.Copy(io.Discard, r.Body)
			r.Body.Close()
		}
		Fermer()
	}
	time.Sleep(2 * time.Second)
	g1, f1 := runtime.NumGoroutine(), fdOuverts(t)
	t.Logf("goroutines %d -> %d ; descripteurs %d -> %d", g0, g1, f0, f1)
	if g1 > g0+3 {
		t.Errorf("goroutines en trop après 3 tours : %d -> %d", g0, g1)
	}
	if f1 > f0+2 {
		t.Errorf("descripteurs en trop après 3 tours : %d -> %d", f0, f1)
	}
}

// L'empreinte est revérifiée à CHAQUE connexion : si la clé de nœud de celui qui porte l'adresse du Mac change après le
// démarrage, la requête suivante est refusée (502 empreinte) et l'état passe en erreur. On simule le changement en
// changeant la clé attendue (la carte du réseau ne se laisse pas piéger depuis un test).
func TestBancEmpreinteReverifieeAChaqueConnexion(t *testing.T) {
	banc(t)
	qr := nouveauQR(t, "test-redial", "5m")
	port, err := DemarrerQR(dossierCourt(t), qr)
	if err != nil {
		t.Fatal(err)
	}
	defer Fermer()
	ok := false
	for i := 0; i < 40 && !ok; i++ {
		r, err := converser(t, port, nil)
		if err != nil {
			t.Fatal(err)
		}
		io.Copy(io.Discard, r.Body)
		r.Body.Close()
		ok = r.StatusCode == 200
		if !ok {
			time.Sleep(250 * time.Millisecond)
		}
	}
	if !ok {
		t.Fatal("la conversation ne passe pas")
	}
	mu.Lock()
	p := courant
	p.attendue = "nodekey:" + strings.Repeat("0", 64)
	mu.Unlock()
	p.transp.CloseIdleConnections() // la prochaine requête ouvre une connexion neuve
	r, err := converser(t, port, nil)
	if err != nil {
		t.Fatal(err)
	}
	var m map[string]string
	json.NewDecoder(r.Body).Decode(&m)
	r.Body.Close()
	if r.StatusCode != 502 || m["code"] != CodeEmpreinte {
		t.Fatalf("attendu 502 empreinte : %d %v", r.StatusCode, m)
	}
	var e map[string]string
	json.Unmarshal([]byte(Etat()), &e)
	if e["etat"] != EtatErreur || e["code"] != CodeEmpreinte {
		t.Fatalf("état : %v", e)
	}
}

// « J'ai perdu cet appareil » côté serveur : le nœud est supprimé dans Headscale. Le téléphone qui relance avec son
// état (sans clé) doit le dire vite : cle_expiree (refaire un QR), pas 45 s d'attente.
func TestBancNoeudSupprime(t *testing.T) {
	b := banc(t)
	qr := nouveauQR(t, "test-supprime", "5m")
	d := dossierCourt(t)
	if _, err := DemarrerQR(d, qr); err != nil {
		t.Fatal(err)
	}
	Fermer()
	hs := os.Getenv("FITRA_HEADSCALE")
	if hs == "" {
		h, _ := os.UserHomeDir()
		hs = filepath.Join(h, "Desktop", "fitra-connecteur-outils", "headscale_0.29.7_darwin_arm64")
	}
	cfg := filepath.Join(b, "hs", "config.yaml")
	out, err := exec.Command(hs, "-c", cfg, "nodes", "list", "-o", "json").Output()
	if err != nil {
		t.Fatal(err)
	}
	var noeuds []struct {
		ID   uint64 `json:"id"`
		Name string `json:"name"`
	}
	json.Unmarshal(out, &noeuds)
	q, _ := qrv1.Lire(qr) // le QR ne porte qu'un identifiant générique : c'est lui (préfixé « fm- ») que Headscale garde
	var id uint64
	for _, n := range noeuds {
		if strings.HasPrefix(n.Name, "fm-"+q.Nom) && n.ID > id {
			id = n.ID
		}
	}
	if id == 0 {
		t.Fatalf("nœud introuvable : %s", out)
	}
	if out, err := exec.Command(hs, "-c", cfg, "nodes", "delete", "-i", fmt.Sprint(id), "--force").CombinedOutput(); err != nil {
		t.Fatalf("suppression : %v %s", err, out)
	}
	t0 := time.Now()
	_, err = DemarrerQR(d, qr)
	t.Logf("après suppression (%s) : %v", time.Since(t0).Round(time.Millisecond), err)
	if CodeDe(err) != CodeCleExpiree {
		t.Fatalf("attendu cle_expiree : %v", err)
	}
	if time.Since(t0) > 20*time.Second {
		t.Fatalf("trop lent : %s", time.Since(t0))
	}
	Fermer()
}

// tamponSur : un io.Writer sûr entre goroutines (le journal du nœud écrit depuis plusieurs).
type tamponSur struct {
	mu sync.Mutex
	b  strings.Builder
}

func (t *tamponSur) Write(p []byte) (int, error) {
	t.mu.Lock()
	defer t.mu.Unlock()
	return t.b.Write(p)
}

func (t *tamponSur) String() string {
	t.mu.Lock()
	defer t.mu.Unlock()
	return t.b.String()
}

// Le jeton : neuf à chaque DemarrerQR (l'ancien est refusé), jamais sur le disque (dossier du téléphone, journal du
// bouchon, dossier du banc), jamais dans le journal de diagnostic du nœud ni dans Etat().
func TestBancJetonNeufJamaisEcrit(t *testing.T) {
	b := banc(t)
	t.Setenv("FITRA_DEBUG_RESEAU", "1")
	journal := &tamponSur{}
	avant := sortieJournal
	sortieJournal = journal
	defer func() { sortieJournal = avant }()
	qr := nouveauQR(t, "test-jeton", "5m")
	d := dossierCourt(t)
	port1, err := DemarrerQR(d, qr)
	if err != nil {
		t.Fatal(err)
	}
	j1 := Jeton()
	ok := false
	for i := 0; i < 40 && !ok; i++ {
		r, err := converser(t, port1, nil)
		if err != nil {
			t.Fatal(err)
		}
		io.Copy(io.Discard, r.Body)
		r.Body.Close()
		ok = r.StatusCode == 200
		if !ok {
			time.Sleep(250 * time.Millisecond)
		}
	}
	if !ok {
		t.Fatal("la conversation ne passe pas")
	}
	etats := Etat()
	Fermer()
	if Jeton() != "" {
		t.Fatal("un jeton reste après Fermer")
	}
	port2, err := DemarrerQR(d, qr)
	if err != nil {
		t.Fatal(err)
	}
	defer Fermer()
	j2 := Jeton()
	if len(j1) != 64 || len(j2) != 64 || j1 == j2 {
		t.Fatalf("jetons : %q puis %q", j1, j2)
	}
	// l'ancien jeton est refusé par le nouveau pont
	req, _ := http.NewRequest("POST", fmt.Sprintf("http://127.0.0.1:%d/v1/ia/conversation", port2), strings.NewReader("{}"))
	req.Header.Set(EnTeteJeton, j1)
	r, err := (&http.Client{}).Do(req)
	if err != nil {
		t.Fatal(err)
	}
	r.Body.Close()
	if r.StatusCode != 401 {
		t.Fatalf("ancien jeton : %d", r.StatusCode)
	}
	if r, err := converser(t, port2, nil); err != nil || r.StatusCode != 200 {
		t.Fatalf("nouveau jeton : %v %v", r, err)
	} else {
		io.Copy(io.Discard, r.Body)
		r.Body.Close()
	}
	etats += Etat()
	Fermer()
	if journal.String() == "" {
		t.Fatal("le journal de diagnostic est vide : le témoin ne voit rien")
	}
	for _, j := range []string{j1, j2} {
		if strings.Contains(journal.String(), j) {
			t.Error("le jeton est dans le journal du nœud")
		}
		if strings.Contains(etats, j) {
			t.Error("le jeton est dans Etat()")
		}
		for _, racine := range []string{d, b} {
			filepath.Walk(racine, func(p string, fi os.FileInfo, err error) error {
				if err != nil || fi.IsDir() || fi.Size() > 50<<20 {
					return nil
				}
				if c, err := os.ReadFile(p); err == nil && strings.Contains(string(c), j) {
					t.Errorf("le jeton est écrit dans %s", p)
				}
				return nil
			})
		}
	}
}

// L'autorisation du banc est liée à LA clé du QR : un appareil inscrit avec une AUTRE clé du même utilisateur, arrivé
// le premier pendant que l'« associer » de ce QR attend, est refusé (journalisé, laissé en attente) ; celui du QR passe.
// Témoin : l'ancien « associer » (le premier appareil nouveau) aurait autorisé l'intrus, et ce test tomberait.
func TestBancAutorisationLieeALaCle(t *testing.T) {
	b := banc(t)
	hsb := os.Getenv("FITRA_HEADSCALE")
	if hsb == "" {
		t.Skip("FITRA_HEADSCALE absent")
	}
	cfg := filepath.Join(b, "hs", "config.yaml")
	tDebut := time.Now().Add(-time.Second)
	jAvant, _ := os.ReadFile(filepath.Join(b, "mac", "associer.journal")) // seules les lignes de CET essai comptent
	qr := nouveauQR(t, "fa-tel1", "5m")
	q, err := qrv1.Lire(qr)
	if err != nil {
		t.Fatal(err)
	}
	// une AUTRE clé du même utilisateur, qu'aucun « associer » n'attend
	out, err := exec.Command(hsb, "-c", cfg, "-o", "json", "users", "list").Output()
	if err != nil {
		t.Fatal(err)
	}
	var us []struct {
		ID   uint64 `json:"id"`
		Name string `json:"name"`
	}
	json.Unmarshal(out, &us)
	var uid uint64
	for _, u := range us {
		if u.Name == "banc" {
			uid = u.ID
		}
	}
	out, err = exec.Command(hsb, "-c", cfg, "-o", "json", "preauthkeys", "create", "-u", fmt.Sprint(uid), "-e", "5m").Output()
	var k struct {
		Key string `json:"key"`
	}
	if err != nil || json.Unmarshal(out, &k) != nil || k.Key == "" {
		t.Fatalf("clé de l'intrus : %v", err)
	}
	// 1. l'intrus arrive le premier : jamais autorisé
	port, err := Demarrer(dossierCourt(t), q.Ctl, k.Key, q.Pair, q.Port, q.Empreinte, "fa-1a7e05000000") // générique : un nom lisible est refusé par le QR v1
	if err != nil {
		t.Fatalf("intrus : %v", err)
	}
	for i := 0; i < 10; i++ {
		r, err := converser(t, port, nil)
		if err != nil {
			t.Fatal(err)
		}
		io.Copy(io.Discard, r.Body)
		r.Body.Close()
		if r.StatusCode == 200 {
			Fermer()
			t.Fatal("l'appareil inscrit avec une autre clé a été autorisé par l'associer de ce QR")
		}
		time.Sleep(300 * time.Millisecond)
	}
	Fermer()
	j, _ := os.ReadFile(filepath.Join(b, "mac", "associer.journal"))
	j = j[min(len(jAvant), len(j)):]
	if !strings.Contains(string(j), "« fm-fa-1a7e05000000") || !strings.Contains(string(j), "refusé") { // le pont mobile préfixe « fm- » ; l'intrus n'a pas de nom lisible sur le Mac
		t.Fatalf("le refus de l'intrus n'est pas au journal de cet essai : %q", j)
	}
	t.Logf("journal de cet essai : %s", strings.TrimSpace(string(j)))
	// 2. l'appareil du QR : autorisé
	port, err = DemarrerQR(dossierCourt(t), qr)
	if err != nil {
		t.Fatalf("appareil du QR : %v", err)
	}
	defer Fermer()
	ok := false
	for i := 0; i < 40 && !ok; i++ {
		r, err := converser(t, port, nil)
		if err != nil {
			t.Fatal(err)
		}
		io.Copy(io.Discard, r.Body)
		r.Body.Close()
		ok = r.StatusCode == 200
		if !ok {
			time.Sleep(250 * time.Millisecond)
		}
	}
	if !ok {
		t.Fatal("l'appareil du QR n'a pas été autorisé")
	}
	Fermer()
	// 3. dans la table du Mac : le QR autorisé, l'intrus toujours en attente
	var tab []struct {
		Nom  string    `json:"nom"`
		Etat string    `json:"etat"`
		Cree time.Time `json:"cree"`
	}
	tb, _ := os.ReadFile(filepath.Join(b, "mac", "appareils.json"))
	json.Unmarshal(tb, &tab)
	etats := map[string]string{} // les appareils de CET essai (le même nom d'hôte reçoit un suffixe de Headscale)
	for _, a := range tab {
		if a.Cree.Before(tDebut) {
			continue
		}
		n := strings.TrimPrefix(a.Nom, "fm-")
		switch {
		case strings.HasPrefix(n, "fa-1a7e05000000"):
			etats["intrus"] += a.Etat
		case n == "fa-tel1": // le nom LISIBLE donné à « associer » (noms.json du Mac), pas celui du serveur
			etats["qr"] += a.Etat
		}
	}
	if etats["intrus"] != "en_attente" || etats["qr"] != "autorise" {
		t.Fatalf("table du Mac (appareils de cet essai) : %v", etats)
	}
	t.Logf("table du Mac : %v", etats)
}

// TestQRReel : un VRAI QR v1 (fichier FITRA_QR_FICHIER, 0600, jamais affiché), par exemple celui de connect.fitra.life :
// le pont mobile démarre, l'appareil attend le oui du Mac, puis la conversation passe en SSE jusqu'à « fin ».
func TestQRReel(t *testing.T) {
	f := os.Getenv("FITRA_QR_FICHIER")
	if f == "" {
		t.Skip("FITRA_QR_FICHIER absent")
	}
	b, err := os.ReadFile(f)
	if err != nil {
		t.Fatal(err)
	}
	qr := strings.TrimSpace(string(b))
	d, err := os.MkdirTemp(filepath.Dir(f), "tel-")
	if err != nil {
		t.Fatal(err)
	}
	t0 := time.Now()
	port, err := DemarrerQR(d, qr)
	if err != nil {
		t.Fatalf("DemarrerQR : code %s : %v", CodeDe(err), err)
	}
	defer Fermer()
	t.Logf("pont mobile en ligne en %s ; état %s", time.Since(t0).Round(time.Millisecond), Etat())
	var r *http.Response
	for i := 0; i < 60; i++ {
		if r, err = converser(t, port, nil); err != nil {
			t.Fatal(err)
		}
		if r.StatusCode == 200 {
			break
		}
		io.Copy(io.Discard, r.Body)
		r.Body.Close()
		time.Sleep(250 * time.Millisecond)
	}
	if r.StatusCode != 200 {
		t.Fatalf("statut %d", r.StatusCode)
	}
	tReq := time.Now()
	evs := lireSSE(t, r.Body)
	r.Body.Close()
	var noms []string
	for _, e := range evs {
		noms = append(noms, fmt.Sprintf("%s@+%dms", e.nom, e.t.Sub(tReq).Milliseconds()))
	}
	t.Logf("événements : %s ; état %s", strings.Join(noms, " "), Etat())
	if len(evs) == 0 || evs[len(evs)-1].nom != "fin" {
		t.Fatalf("le flux ne finit pas par « fin » : %v", noms)
	}
}
