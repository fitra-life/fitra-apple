package fitramobile

// (design accepté) PoserVariante : l'appli déclare sa variante (figée à sa compilation) AVANT tout Demarrer* ; le
// mandataire la pose sur CHAQUE requête qui part vers le Mac, APRÈS avoir retiré tout X-Fitra-* venu de l'appli (une page de la WebView ne la forge donc
// jamais) ; le pont du Mac ne la lit qu'à la création de l'appareil. Une valeur hors de la liste : erreur « variante_inconnue », rien n'est posé.

import (
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"

	"fitra.life/connect/internal/identite"
)

func TestPoserVariante(t *testing.T) {
	t.Cleanup(func() { muVariante.Lock(); varianteDeLAppli = ""; muVariante.Unlock() })
	vu := make(chan string, 8)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { vu <- r.Header.Get("X-Fitra-Variante") }))
	t.Cleanup(srv.Close)
	a, err := identite.Charger(filepath.Join(t.TempDir(), "a.key"))
	if err != nil {
		t.Fatal(err)
	}
	p := &pont{app: a, noeud: "nodekey:essai", transp: &http.Transport{}}
	envoyer := func(forgee string) string {
		req, _ := http.NewRequest("GET", srv.URL+"/parler", nil)
		if forgee != "" {
			req.Header.Set("X-Fitra-Variante", forgee) // ce qu'une page de la WebView pourrait poser
		}
		r, err := preuveur{p}.RoundTrip(req)
		if err != nil {
			t.Fatal(err)
		}
		r.Body.Close()
		return <-vu
	}
	// sans PoserVariante : rien ne part, même si la page en forge une
	if v := envoyer("site-android"); v != "" {
		t.Fatalf("sans variante posée, %q est parti", v)
	}
	for _, mauvaise := range []string{"", "x", "MAGASIN-IOS", "site-android ", "magasin"} {
		if err := PoserVariante(mauvaise); CodeDe(err) != "variante_inconnue" {
			t.Fatalf("%q : %v", mauvaise, err)
		}
	}
	if v := envoyer(""); v != "" {
		t.Fatalf("une variante refusée a été posée (%q)", v)
	}
	for _, bonne := range []string{"magasin-ios", "magasin-play", "site-android", "developpeur-ios"} {
		if err := PoserVariante(bonne); err != nil {
			t.Fatal(err)
		}
		if v := envoyer("site-android"); v != bonne {
			t.Fatalf("posée %q, partie %q (la page ne la remplace pas)", bonne, v)
		}
	}
	// une valeur refusée APRÈS une bonne ne l'efface pas
	PoserVariante("x")
	if v := envoyer(""); v != "developpeur-ios" {
		t.Fatalf("après un refus : %q", v)
	}
}
