// Package qrv1 : le QR d'association v1 (docs/qr-v1.md). Écrit par « fitra-connect associer » sur le Mac, lu par le
// pont mobile (paquet fitramobile). UNE seule implémentation pour les deux côtés : ce qui s'écrit ici se relit ici.
//
//	fitra-connect:1?ctl=<URL de contrôle>&cle=<clé d'association>&pair=<IP 100.x du Mac>&port=<port>&empreinte=<clé de nœud du Mac>&nom=<nom de l'appareil>
//
// Toute valeur est encodée en URL (url.QueryEscape). Mal formé, autre version, champ manquant, vide ou doublé : ErrInvalide.
// Un champ INCONNU est ignoré (une v1 pourra gagner un champ facultatif sans casser les applis déjà publiées).
package qrv1

import (
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"net/url"
	"strconv"
	"strings"
	"unicode"
	"unicode/utf8"
)

// ErrInvalide : le code stable « qr_invalide ».
var ErrInvalide = errors.New("qr_invalide")

const (
	Prefixe   = "fitra-connect:1?"
	TailleMax = 1024 // octets : un QR lisible au téléphone n'en porte pas plus
	NomMax    = 64   // octets UTF-8
)

// Les champs, dans l'ordre où Chaine les écrit.
var champs = []string{"ctl", "cle", "pair", "port", "empreinte", "nom"}

type QR struct {
	Ctl       string // adresse du serveur de coordination (Headscale) : https, ou http seulement vers une adresse locale (banc)
	Cle       string // clé d'association à usage unique (5 min)
	Pair      string // l'adresse du Mac sur le réseau privé (100.64.0.0/10, ou fd7a:115c:a1e0::/48)
	Port      int    // le port de fitra-connect sur le réseau privé
	Empreinte string // la clé de nœud WireGuard du Mac : 64 hexadécimaux en minuscules (sans « nodekey: »)
	Nom       string // l'identifiant GÉNÉRIQUE du nœud (fa-<hex>) ; le nom lisible, choisi sur le Mac, n'y est jamais
}

func invalide(f string, a ...any) error {
	return fmt.Errorf("%w : %s", ErrInvalide, fmt.Sprintf(f, a...))
}

// Chaine : le texte du QR (l'ordre des champs est celui de la doc). Ne valide pas : appeler Valider avant.
func (q QR) Chaine() string {
	v := map[string]string{"ctl": q.Ctl, "cle": q.Cle, "pair": q.Pair, "port": strconv.Itoa(q.Port), "empreinte": q.Empreinte, "nom": q.Nom}
	var b strings.Builder
	b.WriteString(Prefixe)
	for i, k := range champs {
		if i > 0 {
			b.WriteByte('&')
		}
		b.WriteString(k + "=" + url.QueryEscape(v[k]))
	}
	return b.String()
}

var (
	cgnat = netip.MustParsePrefix("100.64.0.0/10")
	ula   = netip.MustParsePrefix("fd7a:115c:a1e0::/48")
)

// NormaliserEmpreinte : « nodekey:<hex> » ou « <hex> », casse indifférente -> 64 hexadécimaux en minuscules.
func NormaliserEmpreinte(e string) (string, error) {
	e = strings.ToLower(strings.TrimSpace(e))
	e = strings.TrimPrefix(e, "nodekey:")
	if len(e) != 64 {
		return "", invalide("empreinte : 64 hexadécimaux attendus (%d caractères)", len(e))
	}
	for _, c := range e {
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f') {
			return "", invalide("empreinte : caractère non hexadécimal")
		}
	}
	return e, nil
}

// ctlPermis : https partout ; http seulement vers la boucle locale ou une adresse privée (le banc, le Wi-Fi de la maison).
func ctlPermis(s string) error {
	u, err := url.Parse(s)
	if err != nil || u.Host == "" || u.Opaque != "" {
		return invalide("ctl : adresse absolue attendue")
	}
	if u.User != nil || u.RawQuery != "" || u.Fragment != "" || u.ForceQuery {
		return invalide("ctl : ni identifiant, ni requête, ni fragment")
	}
	switch u.Scheme {
	case "https":
		return nil
	case "http":
		h := u.Hostname()
		if h == "localhost" {
			return nil
		}
		if ip, err := netip.ParseAddr(h); err == nil && (ip.IsLoopback() || ip.IsPrivate()) {
			return nil
		}
		return invalide("ctl : http seulement vers une adresse locale (127.0.0.1, 10/8, 172.16/12, 192.168/16) ; sinon https")
	default:
		return invalide("ctl : https attendu")
	}
}

func cleValide(c string) error {
	if len(c) < 8 || len(c) > 200 {
		return invalide("cle : 8 à 200 caractères")
	}
	for _, r := range c {
		if !(r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z' || r >= '0' && r <= '9' || r == '-' || r == '_') {
			return invalide("cle : seulement lettres, chiffres, « - » et « _ »")
		}
	}
	return nil
}

func pairValide(p string) error {
	ip, err := netip.ParseAddr(p)
	if err != nil || ip.Zone() != "" {
		return invalide("pair : une adresse IP du réseau privé attendue")
	}
	if !cgnat.Contains(ip) && !ula.Contains(ip) {
		return invalide("pair : hors du réseau privé (100.64.0.0/10)")
	}
	return nil
}

func nomValide(n string) error {
	if n == "" || len(n) > NomMax || !utf8.ValidString(n) {
		return invalide("nom : 1 à %d octets UTF-8", NomMax)
	}
	for _, r := range n {
		if unicode.IsControl(r) {
			return invalide("nom : caractère de contrôle")
		}
	}
	if !NomGenerique(n) {
		return invalide("nom : un identifiant générique attendu (fa-<hexadécimal>) ; le nom lisible reste sur le Mac")
	}
	return nil
}

// Valider : chaque champ, comme Lire le ferait.
func (q QR) Valider() error {
	if err := ctlPermis(q.Ctl); err != nil {
		return err
	}
	if err := cleValide(q.Cle); err != nil {
		return err
	}
	if err := pairValide(q.Pair); err != nil {
		return err
	}
	if q.Port < 1 || q.Port > 65535 {
		return invalide("port : 1 à 65535")
	}
	if e, err := NormaliserEmpreinte(q.Empreinte); err != nil {
		return err
	} else if e != q.Empreinte {
		return invalide("empreinte : non normalisée")
	}
	return nomValide(q.Nom)
}

// Lire : le texte scanné -> le QR, ou une erreur qui enveloppe ErrInvalide.
func Lire(s string) (QR, error) {
	s = strings.TrimSpace(s)
	if len(s) > TailleMax {
		return QR{}, invalide("trop long (%d octets)", len(s))
	}
	if !strings.HasPrefix(s, Prefixe) {
		if strings.HasPrefix(s, "fitra-connect:") {
			return QR{}, invalide("version non prise en charge (ce pont lit la v1)")
		}
		return QR{}, invalide("ce n'est pas un QR fitra-connect")
	}
	vals, err := url.ParseQuery(s[len(Prefixe):])
	if err != nil {
		return QR{}, invalide("encodage illisible")
	}
	un := map[string]string{}
	for _, k := range champs {
		l := vals[k]
		if len(l) == 0 {
			return QR{}, invalide("champ manquant : %s", k)
		}
		if len(l) > 1 {
			return QR{}, invalide("champ doublé : %s", k)
		}
		un[k] = l[0]
	}
	// strconv.Atoi lit « +4317 » : on n'accepte que des chiffres
	ps := un["port"]
	if ps == "" || strings.TrimLeft(ps, "0123456789") != "" {
		return QR{}, invalide("port : un nombre attendu")
	}
	port, err := strconv.Atoi(ps)
	if err != nil {
		return QR{}, invalide("port : un nombre attendu")
	}
	emp, err := NormaliserEmpreinte(un["empreinte"])
	if err != nil {
		return QR{}, err
	}
	q := QR{Ctl: un["ctl"], Cle: un["cle"], Pair: un["pair"], Port: port, Empreinte: emp, Nom: un["nom"]}
	if err := q.Valider(); err != nil {
		return QR{}, err
	}
	return q, nil
}

// HotePort : « pair:port » prêt pour un Dial.
func (q QR) HotePort() string { return net.JoinHostPort(q.Pair, strconv.Itoa(q.Port)) }

// NomGenerique : « fa- » suivi de 8 à 32 hexadécimaux en minuscules. C'est le seul nom que le QR porte : Headscale le
// garde comme nom du nœud, et il ne dit rien de la personne ni de l'appareil (le nom lisible reste sur le Mac).
func NomGenerique(n string) bool {
	h, ok := strings.CutPrefix(n, "fa-")
	if !ok || len(h) < 8 || len(h) > 32 {
		return false
	}
	for _, c := range h {
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f') {
			return false
		}
	}
	return true
}

// NouveauNom : un nom générique neuf, « fa- » + 12 hexadécimaux tirés au hasard.
func NouveauNom() string {
	b := make([]byte, 6)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	return "fa-" + hex.EncodeToString(b)
}
