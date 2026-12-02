package fitramobile

import (
	"io"
	"net/http"
	"strings"
	"testing"
)

// Relecture (m1.1) : un Set-Cookie fitra_pont envoyé par le Mac écraserait le cookie de session de la WebView
// (refus de service : la page recevrait ensuite 401). Le mandataire le retire, sous toutes les casses. Témoin : les
// autres cookies du Mac passent, y compris un nom qui COMMENCE par fitra_pont.
func TestLeMacNePosePasLeCookieDeSession(t *testing.T) {
	mac := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Add("Set-Cookie", NomCookie+"=pose-par-le-mac; Path=/")
		w.Header().Add("Set-Cookie", "FITRA_PONT=autre-casse; Path=/")
		w.Header().Add("Set-Cookie", " "+NomCookie+" =espace; Path=/")
		w.Header().Add("Set-Cookie", "autre=garde; Path=/; HttpOnly")
		w.Header().Add("Set-Cookie", NomCookie+"X=garde2; Path=/")
		io.WriteString(w, "ok")
	})
	base, p := pontLocal(t, mac)
	req, _ := http.NewRequest("GET", base+"/api/interface", nil)
	req.Header.Set(EnTeteJeton, p.jeton)
	r, _ := faire(t, clientNu(), req)
	if r.StatusCode != 200 {
		t.Fatalf("statut %d", r.StatusCode)
	}
	vus := r.Header.Values("Set-Cookie")
	var noms []string
	for _, v := range vus {
		nom, _, _ := strings.Cut(v, "=")
		nom = strings.TrimSpace(nom)
		noms = append(noms, nom)
		if strings.EqualFold(nom, NomCookie) {
			t.Errorf("le Set-Cookie du Mac %q arrive à la WebView", v)
		}
	}
	if strings.Join(noms, ",") != "autre,"+NomCookie+"X" {
		t.Fatalf("témoin : les autres cookies du Mac doivent passer, dans l'ordre : %v", noms)
	}
}
