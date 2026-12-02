//go:build !windows

package identite

import (
	"os"
	"syscall"
)

// droitsDuSecret : le fichier est à nous et ne donne rien au groupe ni aux autres (0600, ou moins).
func droitsDuSecret(st os.FileInfo) bool {
	if st.Mode().Perm()&0o077 != 0 {
		return false
	}
	if s, ok := st.Sys().(*syscall.Stat_t); ok && int(s.Uid) != os.Getuid() {
		return false
	}
	return true
}
