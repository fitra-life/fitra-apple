// Package identite : la clé d'un appareil, son empreinte, la preuve qu'il donne de posséder cette clé pour
// un nœud précis, et l'en-tête SIGNÉ que fitra-connect pose pour le cockpit (à la place de Tailscale-User-Login).
//
// Règle : un client ne fabrique jamais l'en-tête d'identité. fitra-connect efface tout X-Fitra-Appareil entrant
// et pose le sien, signé par un secret que seuls fitra-connect et le cockpit de CETTE machine connaissent.
package identite

import (
	"crypto/ed25519"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

const (
	EnTeteAppareil = "X-Fitra-Appareil" // posé par fitra-connect, lu par le cockpit
	EnTetePreuve   = "X-Fitra-Preuve"   // posé par le client, consommé par fitra-connect (jamais transmis)
	ValiditePreuve = 120 * time.Second
	ValiditeEnTete = 30 * time.Second
)

var (
	ErrPreuve = errors.New("preuve invalide")
	ErrEnTete = errors.New("en-tête d'appareil invalide")
	b64       = base64.RawURLEncoding
)

// Appareil : la paire Ed25519 de l'appareil (la clé privée ne quitte jamais le fichier 0600).
type Appareil struct {
	Priv ed25519.PrivateKey
	Pub  ed25519.PublicKey
}

// Charger lit la clé du fichier, ou la fabrique (0600) si elle n'existe pas.
func Charger(chemin string) (*Appareil, error) {
	if b, err := os.ReadFile(chemin); err == nil {
		seed, err := hex.DecodeString(strings.TrimSpace(string(b)))
		if err != nil || len(seed) != ed25519.SeedSize {
			return nil, fmt.Errorf("clé d'appareil illisible : %s", chemin)
		}
		p := ed25519.NewKeyFromSeed(seed)
		return &Appareil{Priv: p, Pub: p.Public().(ed25519.PublicKey)}, nil
	} else if !os.IsNotExist(err) {
		return nil, err
	}
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		return nil, err
	}
	if err := os.WriteFile(chemin, []byte(hex.EncodeToString(priv.Seed())+"\n"), 0o600); err != nil {
		return nil, err
	}
	return &Appareil{Priv: priv, Pub: pub}, nil
}

// Empreinte : sha256 de la clé publique, en hexadécimal (64 caractères). Courte pour l'affichage : Court().
func Empreinte(pub ed25519.PublicKey) string {
	h := sha256.Sum256(pub)
	return hex.EncodeToString(h[:])
}
func (a *Appareil) Empreinte() string { return Empreinte(a.Pub) }
func Court(emp string) string {
	if len(emp) < 16 {
		return emp
	}
	return emp[:4] + "-" + emp[4:8] + "-" + emp[8:12] + "-" + emp[12:16]
}

func msgPreuve(noeud string, ts int64) []byte {
	return []byte("fitra-preuve-v1|" + noeud + "|" + strconv.FormatInt(ts, 10))
}

// Preuve : « je possède la clé Ed25519 X et je suis le nœud N » (liée au nœud : rejouée depuis un autre nœud, elle échoue).
func (a *Appareil) Preuve(noeud string, now time.Time) string {
	ts := now.Unix()
	sig := ed25519.Sign(a.Priv, msgPreuve(noeud, ts))
	return b64.EncodeToString(a.Pub) + "." + strconv.FormatInt(ts, 10) + "." + b64.EncodeToString(sig)
}

// VerifierPreuve rend la clé publique prouvée.
func VerifierPreuve(preuve, noeud string, now time.Time) (ed25519.PublicKey, error) {
	p := strings.Split(preuve, ".")
	if len(p) != 3 {
		return nil, ErrPreuve
	}
	pub, e1 := b64.DecodeString(p[0])
	ts, e2 := strconv.ParseInt(p[1], 10, 64)
	sig, e3 := b64.DecodeString(p[2])
	if e1 != nil || e2 != nil || e3 != nil || len(pub) != ed25519.PublicKeySize || noeud == "" {
		return nil, ErrPreuve
	}
	if d := now.Sub(time.Unix(ts, 0)); d > ValiditePreuve || d < -ValiditePreuve {
		return nil, ErrPreuve
	}
	if !ed25519.Verify(pub, msgPreuve(noeud, ts), sig) {
		return nil, ErrPreuve
	}
	return ed25519.PublicKey(pub), nil
}

// Identite : ce que le cockpit lit.
type Identite struct {
	Empreinte string   `json:"emp"`
	Nom       string   `json:"nom"`
	Portees   []string `json:"portees"`
	Noeud     string   `json:"noeud"`
	TS        int64    `json:"ts"`
	Nonce     string   `json:"n"`             // 16 octets au hasard, NEUFS à chaque requête : le cockpit refuse un en-tête déjà vu (rejeu)
	Routes    string   `json:"r"`             // l'empreinte de la liste de routes que fitra-connect a lue (16 hexadécimaux) : le cockpit refuse un en-tête dont la liste n'est pas la sienne
	Variante  string   `json:"var,omitempty"` // la variante de l'appli, gardée par le pont (table) ; absente = « magasin » pour le cockpit
}

func (i Identite) A(portee string) bool {
	for _, p := range i.Portees {
		if p == portee {
			return true
		}
	}
	return false
}

// empreinteListe : 16 hexadécimaux en minuscules (les 16 premiers du sha256 du fichier de la liste).
func empreinteListe(r string) bool {
	if len(r) != 16 {
		return false
	}
	for _, c := range r {
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f') {
			return false
		}
	}
	return true
}

func mac(secret []byte, charge string) string {
	m := hmac.New(sha256.New, secret)
	m.Write([]byte(charge))
	return hex.EncodeToString(m.Sum(nil))
}

// SignerEnTete : « v1.<charge>.<hmac> ». Un nonce neuf à chaque appel (sauf si l'appelant en donne un : les vecteurs d'essai).
func SignerEnTete(secret []byte, id Identite, now time.Time) string {
	id.TS = now.Unix()
	if id.Nonce == "" {
		n := make([]byte, 16)
		if _, err := rand.Read(n); err != nil {
			panic("pas de hasard : " + err.Error()) // jamais un nonce prévisible
		}
		id.Nonce = b64.EncodeToString(n)
	}
	j, _ := json.Marshal(id)
	c := b64.EncodeToString(j)
	return "v1." + c + "." + mac(secret, "v1."+c)
}

// VerifierEnTete : ce que fait le cockpit (et les tests). Refuse : mauvaise signature, trop vieux, mauvaise forme.
func VerifierEnTete(secret []byte, v string, now time.Time) (Identite, error) {
	var id Identite
	p := strings.Split(v, ".")
	if len(p) != 3 || p[0] != "v1" || len(secret) < 16 {
		return id, ErrEnTete
	}
	if !hmac.Equal([]byte(mac(secret, "v1."+p[1])), []byte(p[2])) {
		return id, ErrEnTete
	}
	j, err := b64.DecodeString(p[1])
	if err != nil || json.Unmarshal(j, &id) != nil {
		return id, ErrEnTete
	}
	if d := now.Sub(time.Unix(id.TS, 0)); d > ValiditeEnTete || d < -ValiditeEnTete {
		return id, ErrEnTete
	}
	if len(id.Nonce) < 16 { // sans nonce neuf, le cockpit ne peut pas refuser un rejeu : pas lu
		return id, ErrEnTete
	}
	if !empreinteListe(id.Routes) { // sans l'empreinte de la liste, le cockpit ne peut pas savoir que c'est la même liste : pas lu
		return id, ErrEnTete
	}
	return id, nil
}

// CheminSecret : le fichier du secret partagé avec le cockpit. Par défaut « pont.secret » dans le dossier d'état ; l'appli du Mac passe
// --secret avec le fichier que le cockpit lit (connecteur.secret du dossier de ses réglages) : un seul fichier, des deux côtés.
func CheminSecret(dossier, choisi string) string {
	if choisi != "" {
		return choisi
	}
	return filepath.Join(dossier, "pont.secret")
}

// ErrSecretOuvert : le fichier du secret donne des droits au groupe ou aux autres, ou n'est pas à nous : un secret que d'autres peuvent lire n'est plus un secret.
var ErrSecretOuvert = errors.New("secret lisible par d'autres (ou pas à nous) : « chmod 600 » ou à refaire")

// LireSecretFichier relit le fichier du secret (le cockpit le fait à chaque requête, fitra-connect à chaque signature : une rotation est vue tout de suite). Il ne fabrique
// rien. Le fichier doit être régulier, à nous, en 0600, de 16 octets au moins en hexadécimal ; le contrôle se fait sur le descripteur ouvert (pas de course entre le contrôle
// et la lecture). Pour une rotation : écrire un fichier neuf à côté, puis le renommer (un fichier à moitié écrit est refusé, jamais lu).
func LireSecretFichier(chemin string) ([]byte, error) {
	f, err := os.Open(chemin)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	st, err := f.Stat()
	if err != nil {
		return nil, err
	}
	if !st.Mode().IsRegular() || st.Size() > 4096 {
		return nil, fmt.Errorf("secret illisible : %s n'est pas un fichier de secret", chemin)
	}
	if !droitsDuSecret(st) {
		return nil, fmt.Errorf("%w : %s", ErrSecretOuvert, chemin)
	}
	b, err := io.ReadAll(io.LimitReader(f, 4097))
	if err != nil {
		return nil, err
	}
	s, err := hex.DecodeString(strings.TrimSpace(string(b)))
	if err != nil || len(s) < 16 {
		return nil, fmt.Errorf("secret illisible : %s", chemin)
	}
	return s, nil
}

// Secret lit le secret partagé fitra-connect / cockpit (LireSecretFichier : les droits sont contrôlés), ou le fabrique (0600) s'il n'existe pas.
func Secret(chemin string) ([]byte, error) {
	if _, err := os.Stat(chemin); err == nil {
		return LireSecretFichier(chemin)
	} else if !os.IsNotExist(err) {
		return nil, err
	}
	s := make([]byte, 32)
	if _, err := rand.Read(s); err != nil {
		return nil, err
	}
	return s, os.WriteFile(chemin, []byte(hex.EncodeToString(s)+"\n"), 0o600)
}

// SignerRequete : la signature de chaque requête à l'API du compte (contrat-compte.md §4, point 5) :
// méthode, chemin, horodatage, condensat du corps.
func SignerRequete(priv ed25519.PrivateKey, methode, chemin string, corps []byte, now time.Time) (ts, sig string) {
	ts = strconv.FormatInt(now.Unix(), 10)
	h := sha256.Sum256(corps)
	return ts, b64.EncodeToString(ed25519.Sign(priv, []byte(methode+"|"+chemin+"|"+ts+"|"+hex.EncodeToString(h[:]))))
}

func Base64(b []byte) string { return b64.EncodeToString(b) }
