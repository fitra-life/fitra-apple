package qrv1

import (
	"errors"
	"strings"
	"testing"
)

const empOK = "8f2a6c1d9e0b4a7f3c5d2e1f0a9b8c7d6e5f4a3b2c1d0e9f8a7b6c5d4e3f2a1b"

func valide() QR {
	return QR{Ctl: "https://connect.fitra.life", Cle: "hskey-auth-AbC123_x-yz789", Pair: "100.64.0.1", Port: 4317, Empreinte: empOK, Nom: "fa-0123456789ab"}
}

func TestAllerRetour(t *testing.T) {
	q := valide()
	s := q.Chaine()
	if !strings.HasPrefix(s, "fitra-connect:1?ctl=") {
		t.Fatalf("préfixe ou ordre : %s", s)
	}
	// l'ordre documenté : ctl, cle, pair, port, empreinte, nom
	idx := func(k string) int { return strings.Index(s, k+"=") }
	if !(idx("ctl") < idx("cle") && idx("cle") < idx("pair") && idx("pair") < idx("port") && idx("port") < idx("empreinte") && idx("empreinte") < idx("nom")) {
		t.Fatalf("ordre des champs : %s", s)
	}
	r, err := Lire(s)
	if err != nil {
		t.Fatalf("Lire : %v", err)
	}
	if r != q {
		t.Fatalf("aller-retour : %+v != %+v", r, q)
	}
}

func TestEmpreinteNormalisee(t *testing.T) {
	q := valide()
	s := strings.Replace(q.Chaine(), "empreinte="+empOK, "empreinte=nodekey%3A"+strings.ToUpper(empOK), 1)
	r, err := Lire(s)
	if err != nil {
		t.Fatalf("nodekey: et majuscules acceptés : %v", err)
	}
	if r.Empreinte != empOK {
		t.Fatalf("empreinte non normalisée : %s", r.Empreinte)
	}
}

func TestChampsInconnusIgnores(t *testing.T) {
	r, err := Lire(valide().Chaine() + "&futur=1")
	if err != nil || r != valide() {
		t.Fatalf("un champ inconnu (v1 compatible en avant) doit être ignoré : %v", err)
	}
}

func TestHTTPLocalSeulement(t *testing.T) {
	for _, ctl := range []string{"http://127.0.0.1:4620", "http://localhost:4620", "http://192.168.1.20:4620", "http://10.0.2.2:4620", "http://172.16.3.4:4620", "https://connect.fitra.life", "https://connect.fitra.life:8443"} {
		q := valide()
		q.Ctl = ctl
		if _, err := Lire(q.Chaine()); err != nil {
			t.Errorf("%s doit passer : %v", ctl, err)
		}
	}
}

func TestRefus(t *testing.T) {
	base := valide().Chaine()
	sans := func(champ string) string {
		parts := strings.SplitN(base, "?", 2)
		var gardes []string
		for _, kv := range strings.Split(parts[1], "&") {
			if !strings.HasPrefix(kv, champ+"=") {
				gardes = append(gardes, kv)
			}
		}
		return parts[0] + "?" + strings.Join(gardes, "&")
	}
	avec := func(champ, val string) string {
		q := valide()
		switch champ {
		case "ctl":
			q.Ctl = val
		case "cle":
			q.Cle = val
		case "pair":
			q.Pair = val
		case "empreinte":
			q.Empreinte = val
		case "nom":
			q.Nom = val
		}
		return q.Chaine()
	}
	cas := map[string]string{
		"vide":              "",
		"espaces":           "   ",
		"autre schéma":      strings.Replace(base, "fitra-connect:", "fitra-connecte:", 1),
		"version 2":         strings.Replace(base, "fitra-connect:1?", "fitra-connect:2?", 1),
		"version 10":        strings.Replace(base, "fitra-connect:1?", "fitra-connect:10?", 1),
		"version absente":   strings.Replace(base, "fitra-connect:1?", "fitra-connect:?", 1),
		"sans point d'int":  strings.Replace(base, "fitra-connect:1?", "fitra-connect:1", 1),
		"url http":          strings.Replace(base, "fitra-connect:1?", "https://fitra.life/?", 1),
		"encodage cassé":    base + "&nom=%zz",
		"sans ctl":          sans("ctl"),
		"sans cle":          sans("cle"),
		"sans pair":         sans("pair"),
		"sans port":         sans("port"),
		"sans empreinte":    sans("empreinte"),
		"sans nom":          sans("nom"),
		"ctl vide":          avec("ctl", ""),
		"ctl relatif":       avec("ctl", "/chemin"),
		"ctl ftp":           avec("ctl", "ftp://connect.fitra.life"),
		"ctl http public":   avec("ctl", "http://connect.fitra.life"),
		"ctl http ip pub":   avec("ctl", "http://8.8.8.8:4620"),
		"ctl avec userinfo": avec("ctl", "https://personne@example.org"),
		"ctl avec requête":  avec("ctl", "https://connect.fitra.life/?x=1"),
		"ctl avec fragment": avec("ctl", "https://connect.fitra.life/#x"),
		"cle vide":          avec("cle", ""),
		"cle courte":        avec("cle", "abc"),
		"cle espace":        avec("cle", "hskey auth 12345678"),
		"cle trop longue":   avec("cle", strings.Repeat("a", 201)),
		"pair vide":         avec("pair", ""),
		"pair nom":          avec("pair", "mac.local"),
		"pair hors 100.64":  avec("pair", "192.168.1.2"),
		"pair 100.128":      avec("pair", "100.128.0.1"),
		"pair avec port":    avec("pair", "100.64.0.1:4317"),
		"empreinte courte":  avec("empreinte", empOK[:63]),
		"empreinte longue":  avec("empreinte", empOK+"0"),
		"empreinte non hex": avec("empreinte", strings.Replace(empOK, "8", "g", 1)),
		"empreinte préfixe": avec("empreinte", "machinekey:"+empOK),
		"nom vide":          avec("nom", ""),
		"nom contrôle":      avec("nom", "a\nb"),
		"nom trop long":     avec("nom", strings.Repeat("é", 33)),
		"port zéro":         strings.Replace(base, "port=4317", "port=0", 1),
		"port négatif":      strings.Replace(base, "port=4317", "port=-1", 1),
		"port trop grand":   strings.Replace(base, "port=4317", "port=65536", 1),
		"port texte":        strings.Replace(base, "port=4317", "port=abc", 1),
		"port +1":           strings.Replace(base, "port=4317", "port=%2B4317", 1),
		"port doublé":       base + "&port=4318",
		"cle doublée":       base + "&cle=hskey-auth-autre-12345678",
		"trop long":         base + "&x=" + strings.Repeat("a", 2048),
	}
	for nom, s := range cas {
		_, err := Lire(s)
		if err == nil {
			t.Errorf("%s : accepté à tort (%q)", nom, s)
			continue
		}
		if !errors.Is(err, ErrInvalide) {
			t.Errorf("%s : erreur sans ErrInvalide : %v", nom, err)
		}
	}
}

func TestChaineRefuseUnQRInvalide(t *testing.T) {
	q := valide()
	q.Port = 0
	if err := q.Valider(); !errors.Is(err, ErrInvalide) {
		t.Fatalf("Valider doit refuser le port 0 : %v", err)
	}
}

// Le nom du QR est un identifiant GÉNÉRIQUE (fa-<hexadécimal>) : Headscale le garde comme nom du nœud ; le nom lisible
// (« Téléphone de Sarah ») reste dans la table du Mac.
func TestNomGenerique(t *testing.T) {
	for _, n := range []string{"fa-0123456789ab", "fa-d27296a1", "fa-" + strings.Repeat("f", 32)} {
		if !NomGenerique(n) {
			t.Errorf("%q devrait être générique", n)
		}
		q := valide()
		q.Nom = n
		if _, err := Lire(q.Chaine()); err != nil {
			t.Errorf("%q refusé : %v", n, err)
		}
	}
	for _, n := range []string{"Téléphone de Lou", "iphone-de-sarah", "test-sse", "fa-intrus", "fa-0123", "FA-0123456789AB",
		"fa-0123456789AB", "fa-0123456789ab-1", "fm-fa-0123456789ab", "fa-" + strings.Repeat("f", 33), "fa-", " fa-0123456789ab"} {
		if NomGenerique(n) {
			t.Errorf("%q n'est pas générique", n)
		}
		q := valide()
		q.Nom = n
		if err := q.Valider(); !errors.Is(err, ErrInvalide) {
			t.Errorf("Valider accepte %q", n)
		}
		if _, err := Lire(q.Chaine()); !errors.Is(err, ErrInvalide) {
			t.Errorf("Lire accepte %q", n)
		}
	}
	vus := map[string]bool{}
	for i := 0; i < 200; i++ {
		n := NouveauNom()
		if !NomGenerique(n) || len(n) != len("fa-")+12 || vus[n] {
			t.Fatalf("NouveauNom : %q", n)
		}
		vus[n] = true
	}
}
