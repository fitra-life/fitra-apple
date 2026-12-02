//go:build android

package fitramobile

// Android refuse aux applis le socket NETLINK_ROUTE : net.Interfaces échoue et le moniteur réseau de tsnet ne démarre
// pas. androidbin donne une interface de secours (les adresses de sortie, trouvées sans envoyer de paquet). Il n'est
// consulté que si net.Interfaces échoue. Non prouvé sur un vrai téléphone ici : c'est le Fold qui le dira.
import _ "tailscale.com/feature/androidbin"
