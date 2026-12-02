package fitramobile

import (
	"encoding/json"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
	"time"

	"fitra.life/connect/internal/qrv1"
)

// Un nom générique (celui que « associer » met dans le QR) donne un nom d'hôte générique : c'est lui que Headscale garde.
func TestSlugDUnNomGeneriqueEstGenerique(t *testing.T) {
	re := regexp.MustCompile(`^fm-fa-[0-9a-f]{12}$`)
	for i := 0; i < 100; i++ {
		n := qrv1.NouveauNom()
		if h := slug(n); !re.MatchString(h) {
			t.Fatalf("%q -> %q", n, h)
		}
	}
}

// Un QR qui porte un nom LISIBLE est refusé avant toute connexion (qr_invalide) : le pont n'envoie jamais ce nom au
// serveur. Le même QR avec un nom générique passe la lecture (et va jusqu'à la sonde du contrôle, ici injoignable).
func TestQRNomLisibleRefuse(t *testing.T) {
	Fermer()
	q := qrv1.QR{Ctl: "http://127.0.0.1:1", Cle: "hskey-auth-essai-12345678", Pair: "100.64.0.1", Port: 4626, Empreinte: "1260505b799d31bad97f83a3037dd569949a368d6b32c9aed3ac6c393f25620f"}
	for _, n := range []string{"Téléphone de Sarah", "iphone-de-sarah", "fa-intrus"} {
		q.Nom = n
		if _, err := DemarrerQR(t.TempDir(), q.Chaine()); CodeDe(err) != CodeQRInvalide {
			t.Errorf("%q : %v", n, err)
		}
	}
	q.Nom = qrv1.NouveauNom()
	if _, err := DemarrerQR(t.TempDir(), q.Chaine()); CodeDe(err) != CodeControleInjoignable {
		t.Errorf("générique : %v", err)
	}
	Fermer()
}

// De bout en bout contre le banc : le nom lisible donné sur le Mac (« Téléphone de Sarah ») n'est ni dans le QR, ni chez
// Headscale ; il est dans la table du Mac et dans l'étiquette que le cockpit reçoit (l'en-tête signé, vu par le bouchon).
func TestBancNomLisibleSurLeMacSeulement(t *testing.T) {
	b := banc(t)
	const lisible = "Téléphone de Sarah"
	qr := nouveauQR(t, lisible, "5m")
	q, err := qrv1.Lire(qr)
	if err != nil {
		t.Fatal(err)
	}
	for _, morceau := range []string{"Sarah", "sarah", "T%C3%A9l", "phone"} {
		if strings.Contains(qr, morceau) {
			t.Fatalf("le QR porte le nom lisible (%q) : %s", morceau, qr)
		}
	}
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
	Fermer()
	// le cockpit (le bouchon) reçoit le nom LISIBLE, dans l'en-tête signé par le Mac
	if m := derniereLigneBouchon(t); m["appareil_nom"] != lisible || m["signe_verifie"] != true {
		t.Fatalf("étiquette vue par le cockpit : %v", m)
	}
	// la table du Mac : le nom lisible
	var tab []struct {
		Nom string `json:"nom"`
	}
	tb, _ := os.ReadFile(filepath.Join(b, "mac", "appareils.json"))
	json.Unmarshal(tb, &tab)
	vu := false
	for _, a := range tab {
		vu = vu || a.Nom == lisible
	}
	if !vu {
		t.Fatalf("le nom lisible n'est pas dans la table du Mac : %s", tb)
	}
	// Headscale : le nœud de ce QR porte l'identifiant générique, et aucun nœud ne porte le nom lisible
	hs := os.Getenv("FITRA_HEADSCALE")
	if hs == "" {
		h, _ := os.UserHomeDir()
		hs = filepath.Join(h, "Desktop", "fitra-connecteur-outils", "headscale_0.29.7_darwin_arm64")
	}
	out, err := exec.Command(hs, "-c", filepath.Join(b, "hs", "config.yaml"), "nodes", "list", "-o", "json").Output()
	if err != nil {
		t.Fatal(err)
	}
	var noeuds []struct {
		Name      string `json:"name"`
		GivenName string `json:"given_name"`
	}
	json.Unmarshal(out, &noeuds)
	notre := false
	for _, n := range noeuds {
		for _, x := range []string{n.Name, n.GivenName} {
			if strings.Contains(strings.ToLower(x), "sarah") || strings.Contains(strings.ToLower(x), "phone") {
				t.Errorf("Headscale garde un nom lisible : %q", x)
			}
		}
		notre = notre || n.Name == "fm-"+q.Nom || n.GivenName == "fm-"+q.Nom
	}
	if !notre {
		t.Fatalf("le nœud fm-%s est absent de Headscale : %s", q.Nom, out)
	}
}
