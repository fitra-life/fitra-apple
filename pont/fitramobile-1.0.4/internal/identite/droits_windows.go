//go:build windows

package identite

import "os"

// droitsDuSecret : sous Windows les bits de mode ne disent rien des droits (les listes de contrôle d'accès les remplacent, et le dossier de l'utilisateur est déjà privé) :
// on n'invente pas un contrôle faux. À durcir (DPAPI) avec l'appli Windows.
func droitsDuSecret(os.FileInfo) bool { return true }
