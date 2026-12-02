// Package reseau : le nœud tsnet de fitra-connect. Réseau « userspace » : aucune interface, aucune route,
// aucun droit administrateur, rien de partagé avec un éventuel Tailscale installé sur la machine.
package reseau

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"os"
	"strings"
	"time"

	"tailscale.com/client/local"
	"tailscale.com/ipn/ipnstate"
	"tailscale.com/tsnet"
)

// Durcir pose les variables qui empêchent tout contact avec les serveurs de Tailscale Inc. et tout envoi de
// journal ; à appeler AVANT de créer un nœud (Demarrer l'appelle).
//
//	TS_NO_LOGS_NO_SUPPORT : aucun journal envoyé (logtail désactivé)
//	TS_DISABLE_PORTMAPPER : pas de UPnP / NAT-PMP / PCP sur le réseau local
func Durcir() {
	os.Setenv("TS_NO_LOGS_NO_SUPPORT", "true")
	os.Setenv("TS_DISABLE_PORTMAPPER", "true")
}

type Config struct {
	Dir        string // dossier d'état (un par nœud)
	Hostname   string
	ControlURL string // NOTRE Headscale ; jamais vide (sinon tsnet irait chez Tailscale)
	AuthKey    string // clé d'association à usage unique ; vide si le nœud est déjà enregistré
	Port       uint16 // 0 = port au hasard (jamais 41641 par défaut : celui du pont permanent reste libre)
	Logf       func(string, ...any)
}

type Noeud struct {
	S  *tsnet.Server
	LC *local.Client
}

var ErrControleVide = errors.New("ControlURL vide : refusé (tsnet utiliserait le serveur de Tailscale)")

func Demarrer(ctx context.Context, c Config) (*Noeud, error) {
	if strings.TrimSpace(c.ControlURL) == "" {
		return nil, ErrControleVide
	}
	if c.Port == 41641 {
		return nil, errors.New("le port 41641 est réservé au Tailscale de la machine")
	}
	Durcir()
	logf := c.Logf
	if logf == nil && os.Getenv("FITRA_DEBUG_RESEAU") != "" { // diagnostic seulement : journal du nœud sur stderr, avec l'heure
		logf = func(f string, a ...any) {
			fmt.Fprintf(os.Stderr, "%s [%s] %s\n", time.Now().Format("15:04:05.000"), c.Hostname, fmt.Sprintf(f, a...))
		}
	}
	if logf == nil {
		logf = func(string, ...any) {}
	}
	s := &tsnet.Server{Dir: c.Dir, Hostname: c.Hostname, ControlURL: c.ControlURL, AuthKey: c.AuthKey,
		Port: c.Port, Logf: logf, UserLogf: logf}
	if _, err := s.Up(ctx); err != nil {
		s.Close()
		return nil, err
	}
	lc, err := s.LocalClient()
	if err != nil {
		s.Close()
		return nil, err
	}
	return &Noeud{S: s, LC: lc}, nil
}

func (n *Noeud) Fermer() error { return n.S.Close() }

// CleNoeud : la clé publique WireGuard de ce nœud (celle que la preuve lie à l'appareil).
func (n *Noeud) CleNoeud(ctx context.Context) (string, error) {
	st, err := n.LC.StatusWithoutPeers(ctx)
	if err != nil {
		return "", err
	}
	if st.Self == nil {
		return "", errors.New("nœud sans identité")
	}
	return st.Self.PublicKey.String(), nil
}

// QuiEst : l'identité WireGuard (vérifiée par le réseau) de celui qui parle depuis remote.
func (n *Noeud) QuiEst(ctx context.Context, remote string) (cle, hostname string, err error) {
	r, err := n.LC.WhoIs(ctx, remote)
	if err != nil {
		return "", "", err
	}
	if r.Node == nil {
		return "", "", errors.New("pair inconnu")
	}
	return r.Node.Key.String(), r.Node.ComputedName, nil
}

// Pair cherche un pair par nom d'hôte (la résolution de noms est coupée : on lit la liste des pairs).
func (n *Noeud) Pair(ctx context.Context, hostname string) (*ipnstate.PeerStatus, netip.Addr, error) {
	st, err := n.LC.Status(ctx)
	if err != nil {
		return nil, netip.Addr{}, err
	}
	for _, p := range st.Peer {
		if strings.EqualFold(p.HostName, hostname) && len(p.TailscaleIPs) > 0 {
			for _, ip := range p.TailscaleIPs {
				if ip.Is4() {
					return p, ip, nil
				}
			}
			return p, p.TailscaleIPs[0], nil
		}
	}
	return nil, netip.Addr{}, fmt.Errorf("pair %q introuvable", hostname)
}

// Chemin dit comment on joint ce pair : direct (adresse) ou par relais (nom de la région).
func (n *Noeud) Chemin(ctx context.Context, hostname string) (direct bool, detail string, err error) {
	p, _, err := n.Pair(ctx, hostname)
	if err != nil {
		return false, "", err
	}
	if p.CurAddr != "" {
		return true, p.CurAddr, nil
	}
	return false, "relais:" + p.Relay, nil
}

func (n *Noeud) Dial(ctx context.Context, hostname string, port int) (net.Conn, error) {
	_, ip, err := n.Pair(ctx, hostname)
	if err != nil {
		return nil, err
	}
	return n.S.Dial(ctx, "tcp", net.JoinHostPort(ip.String(), fmt.Sprint(port)))
}

func (n *Noeud) Listen(port int) (net.Listener, error) {
	return n.S.Listen("tcp", fmt.Sprintf(":%d", port))
}
