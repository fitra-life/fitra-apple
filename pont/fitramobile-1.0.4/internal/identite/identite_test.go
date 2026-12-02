package identite

import (
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestEnTeteSigne(t *testing.T) {
	s := []byte("0123456789abcdef0123456789abcdef")
	now := time.Now()
	v := SignerEnTete(s, Identite{Empreinte: "ab", Nom: "tel", Portees: []string{"parler"}, Routes: "0123456789abcdef"}, now)
	id, err := VerifierEnTete(s, v, now)
	if err != nil || id.Empreinte != "ab" || !id.A("parler") || id.A("capteurs") {
		t.Fatalf("lecture : %+v %v", id, err)
	}
	if _, err := VerifierEnTete([]byte("autre-secret-autre-secret-autre!"), v, now); err == nil {
		t.Fatal("mauvais secret accepté")
	}
	if _, err := VerifierEnTete(s, v, now.Add(time.Minute)); err == nil {
		t.Fatal("en-tête périmé accepté")
	}
	// charge modifiée, signature d'origine
	p := []rune(v)
	p[6] ^= 1
	if _, err := VerifierEnTete(s, string(p), now); err == nil {
		t.Fatal("charge modifiée acceptée")
	}
}

func TestPreuveLieeAuNoeud(t *testing.T) {
	d := t.TempDir()
	a, err := Charger(filepath.Join(d, "k"))
	if err != nil {
		t.Fatal(err)
	}
	a2, _ := Charger(filepath.Join(d, "k")) // relue : même clé
	if a2.Empreinte() != a.Empreinte() {
		t.Fatal("clé non conservée")
	}
	now := time.Now()
	pr := a.Preuve("nodekey:aaa", now)
	if pub, err := VerifierPreuve(pr, "nodekey:aaa", now); err != nil || Empreinte(pub) != a.Empreinte() {
		t.Fatalf("preuve : %v", err)
	}
	if _, err := VerifierPreuve(pr, "nodekey:bbb", now); err == nil {
		t.Fatal("preuve rejouée depuis un autre nœud acceptée")
	}
	if _, err := VerifierPreuve(pr, "nodekey:aaa", now.Add(5*time.Minute)); err == nil {
		t.Fatal("preuve périmée acceptée")
	}
}

// Chaque requête porte un nonce NEUF : le cockpit refuse un en-tête déjà vu (rejeu dans les 30 s de validité). Deux signatures de la même
// identité à la même seconde ne sont donc jamais identiques ; un en-tête sans nonce (ou avec un nonce trop court) n'est pas lu.
func TestEnTeteNonceNeuf(t *testing.T) {
	s := []byte("0123456789abcdef0123456789abcdef")
	now := time.Now()
	id := Identite{Empreinte: strings.Repeat("ab", 32), Nom: "tel", Portees: []string{"parler"}, Noeud: "nodekey:x", Routes: "0123456789abcdef"}
	a, b := SignerEnTete(s, id, now), SignerEnTete(s, id, now)
	if a == b {
		t.Fatal("deux en-têtes identiques : le nonce ne change pas")
	}
	ia, err := VerifierEnTete(s, a, now)
	if err != nil || len(ia.Nonce) < 16 {
		t.Fatalf("nonce absent ou court : %q %v", ia.Nonce, err)
	}
	// un en-tête signé SANS nonce (ancienne forme, ou un faussaire qui aurait le secret mais oublie le champ) est refusé
	sans, _ := json.Marshal(map[string]any{"emp": id.Empreinte, "nom": "tel", "portees": []string{"parler"}, "noeud": "x", "ts": now.Unix()})
	c := base64.RawURLEncoding.EncodeToString(sans)
	if _, err := VerifierEnTete(s, "v1."+c+"."+mac(s, "v1."+c), now); err == nil {
		t.Fatal("en-tête sans nonce accepté")
	}
}

// Les VECTEURS partagés avec le cockpit (fixtures-connecteur/entete-v1.json du cockpit, copie dans testdata/) : le même secret, la même heure, le
// même nonce, donc le même en-tête, octet pour octet. Le cockpit (Node) les relit : si Go change la forme de l'en-tête, ce test tombe ; si le
// fichier du cockpit n'est plus celui-ci, le test du cockpit tombe. FITRA_ECRIRE_VECTEURS=1 réécrit le fichier (à relire et recopier).
func TestVecteursEnTete(t *testing.T) {
	secret := []byte("0123456789abcdef0123456789abcdef")
	now := time.Unix(1790000000, 0)
	emp := strings.Repeat("ab", 32)
	// l'empreinte de LA liste : celle de la copie que fitra-connect garde pour ses tests (le cockpit relit ces vecteurs avec connecteur-routes.json : si les deux listes ne sont pas les mêmes, son test tombe)
	octetsListe, err := os.ReadFile(filepath.Join("..", "routes", "testdata", "connecteur-routes.json"))
	if err != nil {
		t.Fatal(err)
	}
	hListe := sha256.Sum256(octetsListe)
	liste := hex.EncodeToString(hListe[:])[:16]
	cas := func(nom string, portees []string, noeud string, nonce string) map[string]any {
		id := Identite{Empreinte: emp, Nom: nom, Portees: portees, Noeud: noeud, TS: now.Unix(), Nonce: nonce, Routes: liste}
		j, _ := json.Marshal(id)
		c := base64.RawURLEncoding.EncodeToString(j)
		return map[string]any{"nom": nom, "portees": portees, "noeud": noeud, "nonce": nonce, "entete": "v1." + c + "." + mac(secret, "v1."+c)}
	}
	casVariante := func(nom string, portees []string, noeud, nonce, variante string) map[string]any {
		id := Identite{Empreinte: emp, Nom: nom, Portees: portees, Noeud: noeud, TS: now.Unix(), Nonce: nonce, Routes: liste, Variante: variante}
		j, _ := json.Marshal(id)
		c := base64.RawURLEncoding.EncodeToString(j)
		return map[string]any{"nom": nom, "portees": portees, "noeud": noeud, "nonce": nonce, "variante": variante, "entete": "v1." + c + "." + mac(secret, "v1."+c)}
	}
	vecteurs := map[string]any{
		"_note":      "Écrit par TestVecteursEnTete (fitra-connect). Le secret est celui des tests, jamais un vrai.",
		"secret_hex": hex.EncodeToString(secret),
		"maintenant": now.Unix(),
		"emp":        emp,
		"liste":      liste,
		"cas": []map[string]any{
			cas("telephone", []string{"parler", "capteurs"}, "nodekey:aaaa", "AAAAAAAAAAAAAAAAAAAAAA"),
			cas("montre", []string{"montre"}, "nodekey:bbbb", "BBBBBBBBBBBBBBBBBBBBBB"),
			cas("sans-portee", nil, "nodekey:cccc", "CCCCCCCCCCCCCCCCCCCCCC"),
			// la portée « avance » : le cockpit doit la connaître, sinon il refuse l'en-tête entier (un appareil « avance » n'ouvrirait plus rien)
			cas("telephone-avance", []string{"parler", "avance"}, "nodekey:dddd", "DDDDDDDDDDDDDDDDDDDDDD"),
			// la portée « proprietaire » : de même, le cockpit doit la connaître
			cas("telephone-proprietaire", []string{"parler", "proprietaire"}, "nodekey:eeee", "EEEEEEEEEEEEEEEEEEEEEE"),
			// la variante de l'appli dans la charge (« var ») : le cockpit la lit ; absente dans les cas d'avant (= magasin)
			casVariante("telephone-site-android", []string{"parler"}, "nodekey:ffff", "FFFFFFFFFFFFFFFFFFFFFA", "site-android"),
			casVariante("telephone-magasin-ios", []string{"parler", "proprietaire"}, "nodekey:gggg", "GGGGGGGGGGGGGGGGGGGGGA", "magasin-ios"),
		},
	}
	voulu, _ := json.MarshalIndent(vecteurs, "", "  ")
	voulu = append(voulu, '\n')
	chemin := filepath.Join("testdata", "entete-v1.json")
	if os.Getenv("FITRA_ECRIRE_VECTEURS") == "1" {
		os.MkdirAll("testdata", 0o755)
		if err := os.WriteFile(chemin, voulu, 0o644); err != nil {
			t.Fatal(err)
		}
	}
	lu, err := os.ReadFile(chemin)
	if err != nil {
		t.Fatalf("vecteurs absents (%v) : FITRA_ECRIRE_VECTEURS=1 go test -run Vecteurs", err)
	}
	if string(lu) != string(voulu) {
		t.Fatal("les vecteurs d'en-tête ne sont plus ceux que fitra-connect signe : réécrire (FITRA_ECRIRE_VECTEURS=1), relire, recopier dans le cockpit")
	}
	// et chaque vecteur se relit avec la vérification de Go
	for _, c := range vecteurs["cas"].([]map[string]any) {
		if id, err := VerifierEnTete(secret, c["entete"].(string), now); err != nil || id.Nonce != c["nonce"] {
			t.Fatalf("vecteur %v non relu : %v", c["nom"], err)
		}
	}
}

// Un seul secret, des deux côtés : --secret désigne le fichier que le cockpit lit ; sans lui, pont.secret dans le dossier d'état.
func TestCheminSecret(t *testing.T) {
	if got := CheminSecret("/d", ""); got != "/d/pont.secret" {
		t.Fatalf("défaut : %q", got)
	}
	if got := CheminSecret("/d", "/j/connecteur.secret"); got != "/j/connecteur.secret" {
		t.Fatalf("choisi : %q", got)
	}
	// le secret fabriqué est en 0600 et se relit
	f := filepath.Join(t.TempDir(), "connecteur.secret")
	s1, err := Secret(f)
	if err != nil || len(s1) < 16 {
		t.Fatalf("secret : %v", err)
	}
	if st, _ := os.Stat(f); st.Mode().Perm() != 0o600 {
		t.Fatalf("droits %v : le cockpit refuse un secret lisible par d'autres", st.Mode().Perm())
	}
	if s2, err := Secret(f); err != nil || string(s2) != string(s1) {
		t.Fatalf("relu : %v", err)
	}
}

// Ce que fitra-connect (côté Go) refuse aussi : un nonce de 15 caractères, une version que le HMAC ne couvre pas, une trame venue du FUTUR.
func TestEnTeteRefuse(t *testing.T) {
	s := []byte("0123456789abcdef0123456789abcdef")
	now := time.Unix(1790000000, 0)
	signe := func(version string, ts int64, nonce string) string {
		j, _ := json.Marshal(Identite{Empreinte: strings.Repeat("ab", 32), Nom: "t", Portees: []string{"parler"}, Noeud: "n", TS: ts, Nonce: nonce, Routes: "0123456789abcdef"})
		c := base64.RawURLEncoding.EncodeToString(j)
		return version + "." + c + "." + mac(s, "v1."+c)
	}
	if _, err := VerifierEnTete(s, signe("v1", now.Unix(), strings.Repeat("N", 16)), now); err != nil {
		t.Fatalf("témoin : l'en-tête bien formé doit passer : %v", err)
	}
	if _, err := VerifierEnTete(s, signe("v1", now.Unix(), strings.Repeat("N", 15)), now); err == nil {
		t.Fatal("un nonce de 15 caractères accepté")
	}
	if _, err := VerifierEnTete(s, signe("v2", now.Unix(), strings.Repeat("N", 16)), now); err == nil {
		t.Fatal("une autre version, même avec un HMAC qui tombe juste, acceptée")
	}
	if _, err := VerifierEnTete(s, signe("v1", now.Unix()+60, strings.Repeat("N", 16)), now); err == nil {
		t.Fatal("une trame datée de 60 s dans le futur acceptée")
	}
	if _, err := VerifierEnTete(s, signe("v1", now.Unix()-60, strings.Repeat("N", 16)), now); err == nil {
		t.Fatal("une trame datée d'il y a 60 s acceptée")
	}
	if _, err := VerifierEnTete(s, signe("v1", now.Unix()+30, strings.Repeat("N", 16)), now); err != nil {
		t.Fatalf("30 s d'avance sont permis (horloges) : %v", err)
	}
}

// (relecture, m4) Le secret partagé avec le cockpit : un fichier existant n'est lu que s'il est à nous, régulier, en 0600 (aucun droit pour le groupe ni pour les
// autres), de 16 octets au moins en hexadécimal. Un secret lisible par d'autres est un secret que d'autres peuvent connaître : fitra-connect refuse de s'en servir et le dit
// (le cockpit, lui, refuse déjà tout en-tête signé d'un tel secret : sans ce contrôle, tout est refusé en silence côté fitra-connect).
func TestSecretMode(t *testing.T) {
	d := t.TempDir()
	hexe := strings.Repeat("ab", 32)
	ecrire := func(nom string, contenu string, mode os.FileMode) string {
		f := filepath.Join(d, nom)
		if err := os.WriteFile(f, []byte(contenu), mode); err != nil {
			t.Fatal(err)
		}
		os.Chmod(f, mode)
		return f
	}
	for _, mode := range []os.FileMode{0o600, 0o400} {
		f := ecrire(fmt.Sprintf("bon-%o", mode), hexe+"\n", mode)
		if s, err := Secret(f); err != nil || len(s) != 32 {
			t.Fatalf("mode %o refusé ou illisible : %v", mode, err)
		}
		if s, err := LireSecretFichier(f); err != nil || len(s) != 32 {
			t.Fatalf("LireSecretFichier, mode %o : %v", mode, err)
		}
	}
	for _, mode := range []os.FileMode{0o644, 0o640, 0o604, 0o660, 0o666, 0o700 | 0o001} {
		f := ecrire(fmt.Sprintf("ouvert-%o", mode), hexe+"\n", mode)
		if _, err := Secret(f); !errors.Is(err, ErrSecretOuvert) {
			t.Errorf("Secret : un secret en %o a été accepté (%v)", mode, err)
		}
		if _, err := LireSecretFichier(f); !errors.Is(err, ErrSecretOuvert) {
			t.Errorf("LireSecretFichier : un secret en %o a été accepté (%v)", mode, err)
		}
	}
	for nom, contenu := range map[string]string{"court": "abcd\n", "pas-hexa": strings.Repeat("zz", 32), "vide": ""} {
		f := ecrire("mauvais-"+nom, contenu, 0o600)
		if _, err := Secret(f); err == nil {
			t.Errorf("Secret : %s accepté", nom)
		}
		if _, err := LireSecretFichier(f); err == nil {
			t.Errorf("LireSecretFichier : %s accepté", nom)
		}
	}
	if _, err := LireSecretFichier(d); err == nil {
		t.Error("un dossier pris pour un secret")
	}
	if _, err := LireSecretFichier(filepath.Join(d, "absent")); err == nil {
		t.Error("un secret absent lu")
	}
	// LireSecretFichier ne FABRIQUE rien (seul Secret, au démarrage, crée le fichier)
	if _, err := os.Stat(filepath.Join(d, "absent")); err == nil {
		t.Error("LireSecretFichier a créé le fichier")
	}
	// un lien symbolique vers un secret : la cible compte (os.Open la suit), son mode aussi
	cible := ecrire("cible-ouverte", hexe+"\n", 0o644)
	lien := filepath.Join(d, "lien")
	if err := os.Symlink(cible, lien); err != nil {
		t.Fatal(err)
	}
	if _, err := LireSecretFichier(lien); !errors.Is(err, ErrSecretOuvert) {
		t.Errorf("un lien vers un secret ouvert : %v", err)
	}
}

// La rotation : LireSecretFichier relit le fichier à chaque appel (le cockpit aussi) ; un fichier réécrit est vu tout de suite.
func TestSecretRelu(t *testing.T) {
	f := filepath.Join(t.TempDir(), "connecteur.secret")
	a, b := strings.Repeat("11", 32), strings.Repeat("22", 32)
	os.WriteFile(f, []byte(a+"\n"), 0o600)
	s1, err := LireSecretFichier(f)
	if err != nil || hex.EncodeToString(s1) != a {
		t.Fatalf("premier : %v", err)
	}
	tmp := f + ".tmp"
	os.WriteFile(tmp, []byte(b+"\n"), 0o600)
	os.Rename(tmp, f) // la rotation propre : un fichier neuf, puis le renommage
	s2, err := LireSecretFichier(f)
	if err != nil || hex.EncodeToString(s2) != b {
		t.Fatalf("après la rotation : %x %v", s2, err)
	}
}

// L'en-tête dit quelle liste de routes fitra-connect a lue (« r ») : sans cette empreinte, ou avec une empreinte mal formée, il n'est pas lu (le cockpit le refuserait aussi).
func TestEnteteRefuseSansEmpreinteDeListe(t *testing.T) {
	s := []byte("0123456789abcdef0123456789abcdef")
	now := time.Unix(1790000000, 0)
	bon := Identite{Empreinte: strings.Repeat("ab", 32), Nom: "t", Portees: []string{"parler"}, Noeud: "n", Routes: "0123456789abcdef"}
	if _, err := VerifierEnTete(s, SignerEnTete(s, bon, now), now); err != nil {
		t.Fatalf("témoin : l'en-tête avec son empreinte doit passer : %v", err)
	}
	for _, r := range []string{"", "0123456789abcde", "0123456789abcdef0", "0123456789ABCDEF", "0123456789abcdeg", "                "} {
		x := bon
		x.Routes = r
		if _, err := VerifierEnTete(s, SignerEnTete(s, x, now), now); err == nil {
			t.Errorf("l'empreinte %q a été acceptée", r)
		}
	}
}
