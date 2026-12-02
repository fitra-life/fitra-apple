package fitramobile

// Le cookie de session du mandataire (pour la WebView du cockpit), son adresse d'amorçage, et les défenses en plus
// (Host, CORS). Chaque test négatif porte son TÉMOIN positif : sans lui, un refus ne prouverait rien (un mandataire qui
// refuse tout passerait).

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"go/ast"
	"go/parser"
	"go/token"
	"io"
	"net"
	"net/http"
	"net/http/cookiejar"
	"net/url"
	"reflect"
	"strconv"
	"strings"
	"sync"
	"testing"
)

// fauxMac : le Mac en aval ; il garde une copie de chaque requête reçue.
type fauxMac struct {
	mu   sync.Mutex
	reqs []*http.Request
}

func (f *fauxMac) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	f.mu.Lock()
	f.reqs = append(f.reqs, r.Clone(context.Background()))
	f.mu.Unlock()
	w.Header().Set("X-Mac", "oui")
	io.WriteString(w, "ok")
}

func (f *fauxMac) nombre() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return len(f.reqs)
}

func (f *fauxMac) dernier() *http.Request {
	f.mu.Lock()
	defer f.mu.Unlock()
	if len(f.reqs) == 0 {
		return nil
	}
	return f.reqs[len(f.reqs)-1]
}

// clientNu : aucun jeton posé d'office, aucune redirection suivie.
func clientNu() *http.Client {
	return &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
}

func faire(t *testing.T, cl *http.Client, req *http.Request) (*http.Response, []byte) {
	t.Helper()
	r, err := cl.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer r.Body.Close()
	b, _ := io.ReadAll(r.Body)
	return r, b
}

func codeDuCorps(b []byte) string {
	var m map[string]string
	json.Unmarshal(b, &m)
	return m["code"]
}

func amorcer(t *testing.T, base, jeton, requete string) (*http.Response, []byte) {
	t.Helper()
	req, _ := http.NewRequest("GET", base+CheminAmorce+requete, nil)
	if jeton != "" {
		req.Header.Set(EnTeteJeton, jeton)
	}
	return faire(t, clientNu(), req)
}

func cookieDe(r *http.Response) *http.Cookie {
	for _, c := range r.Cookies() {
		if c.Name == NomCookie {
			return c
		}
	}
	return nil
}

// conv : POST /v1/ia/conversation avec ces en-têtes Cookie (bruts), sans en-tête du pont.
func conv(t *testing.T, base string, cookies ...string) (*http.Response, []byte) {
	t.Helper()
	req, _ := http.NewRequest("POST", base+"/v1/ia/conversation", strings.NewReader("{}"))
	for _, c := range cookies {
		req.Header.Add("Cookie", c)
	}
	return faire(t, clientNu(), req)
}

func sansCORS(t *testing.T, quoi string, r *http.Response) {
	t.Helper()
	for k := range r.Header {
		if strings.HasPrefix(strings.ToLower(k), "access-control-") {
			t.Errorf("%s : en-tête CORS envoyé : %s: %v", quoi, k, r.Header[k])
		}
	}
}

// Le cookie seul suffit : l'amorçage (avec l'en-tête) le pose, puis une requête qui ne porte QUE lui passe.
func TestCookieSeulPasse(t *testing.T) {
	mac := &fauxMac{}
	base, p := pontLocal(t, mac)
	r, _ := amorcer(t, base, p.jeton, "")
	c := cookieDe(r)
	if r.StatusCode != http.StatusFound || c == nil {
		t.Fatalf("l'amorçage doit poser le cookie : %d, %v", r.StatusCode, r.Header)
	}
	if c.Value != p.cookie || c.Value == p.jeton {
		t.Fatalf("le cookie doit être le secret du cookie, pas le jeton")
	}
	r2, corps := conv(t, base, NomCookie+"="+c.Value)
	if r2.StatusCode != 200 || string(corps) != "ok" || mac.nombre() != 1 {
		t.Fatalf("le cookie seul : %d %q, %d requête(s) au Mac", r2.StatusCode, corps, mac.nombre())
	}
}

// Ni en-tête ni cookie, un mauvais cookie, le jeton mis en cookie, un autre nom : 401 jeton_pont et rien ne part.
func TestCookieRefus(t *testing.T) {
	mac := &fauxMac{}
	base, p := pontLocal(t, mac)
	if r, _ := conv(t, base, NomCookie+"="+p.cookie); r.StatusCode != 200 {
		t.Fatalf("témoin : le bon cookie doit passer (%d)", r.StatusCode)
	}
	mauvais := []string{
		"",
		NomCookie + "=",
		NomCookie + "=" + nouveauJeton(),
		NomCookie + "=" + p.jeton,
		NomCookie + "=" + p.cookie[:63],
		NomCookie + "=" + p.cookie + "0",
		NomCookie + "=" + strings.ToUpper(p.cookie),
		"fitra_pont2=" + p.cookie,
		"FITRA_PONT=" + p.cookie,
		"autre=" + p.cookie,
	}
	for _, c := range mauvais {
		var r *http.Response
		var corps []byte
		if c == "" {
			r, corps = conv(t, base)
		} else {
			r, corps = conv(t, base, c)
		}
		if r.StatusCode != 401 || codeDuCorps(corps) != "jeton_pont" {
			t.Errorf("cookie %q : %d %s", c, r.StatusCode, corps)
		}
	}
	if n := mac.nombre(); n != 1 {
		t.Fatalf("%d requête(s) au Mac : seul le témoin devait passer", n)
	}
}

// Le cookie d'un démarrage précédent ne vaut rien pour le suivant (ni son jeton pour l'amorçage).
func TestCookieDUnDemarragePrecedent(t *testing.T) {
	mac := &fauxMac{}
	base1, p1 := pontLocal(t, mac)
	base2, p2 := pontLocal(t, mac)
	r1, _ := amorcer(t, base1, p1.jeton, "")
	r2, _ := amorcer(t, base2, p2.jeton, "")
	c1, c2 := cookieDe(r1), cookieDe(r2)
	if c1 == nil || c2 == nil {
		t.Fatalf("les deux amorçages doivent poser un cookie : %v / %v", r1.Header, r2.Header)
	}
	if c1.Value == c2.Value || len(c1.Value) < 64 || len(c2.Value) < 64 {
		t.Fatalf("deux démarrages, deux cookies neufs de 32 octets : %q / %q", c1.Value, c2.Value)
	}
	if r, _ := conv(t, base2, NomCookie+"="+c2.Value); r.StatusCode != 200 {
		t.Fatalf("témoin : le cookie de CE démarrage passe (%d)", r.StatusCode)
	}
	if r, corps := conv(t, base2, NomCookie+"="+c1.Value); r.StatusCode != 401 || codeDuCorps(corps) != "jeton_pont" {
		t.Fatalf("le cookie du démarrage précédent : %d %s", r.StatusCode, corps)
	}
	if r, _ := amorcer(t, base2, p1.jeton, ""); r.StatusCode != 401 || cookieDe(r) != nil {
		t.Fatalf("le jeton du démarrage précédent amorce encore : %d", r.StatusCode)
	}
}

// Le cookie est tiré dans lancer(), neuf à chaque démarrage, à part du jeton (lecture du SOURCE : lancer a besoin de
// tsnet ; le banc local le joue en vrai).
func TestLancerTireUnCookieNeuf(t *testing.T) {
	f, err := parser.ParseFile(token.NewFileSet(), "fitramobile.go", nil, 0)
	if err != nil {
		t.Fatal(err)
	}
	tires := map[string]int{}
	for _, d := range f.Decls {
		fd, ok := d.(*ast.FuncDecl)
		if !ok || fd.Name.Name != "lancer" {
			continue
		}
		ast.Inspect(fd, func(n ast.Node) bool {
			cl, ok := n.(*ast.CompositeLit)
			if !ok {
				return true
			}
			if id, ok := cl.Type.(*ast.Ident); !ok || id.Name != "pont" {
				return true
			}
			for _, e := range cl.Elts {
				kv, ok := e.(*ast.KeyValueExpr)
				if !ok {
					continue
				}
				k, _ := kv.Key.(*ast.Ident)
				call, ok := kv.Value.(*ast.CallExpr)
				if !ok || k == nil {
					continue
				}
				if fn, ok := call.Fun.(*ast.Ident); ok && fn.Name == "nouveauJeton" {
					tires[k.Name]++
				}
			}
			return true
		})
	}
	if tires["jeton"] != 1 || tires["cookie"] != 1 {
		t.Fatalf("lancer doit tirer jeton ET cookie par nouveauJeton() : %v", tires)
	}
}

// L'amorçage exige l'en-tête : sans lui, faux, avec le jeton dans l'URL ou en cookie, ou avec le seul cookie : 401, pas
// de cookie posé. Et l'amorçage n'est JAMAIS transmis au Mac.
func TestAmorceExigeLEnTete(t *testing.T) {
	mac := &fauxMac{}
	base, p := pontLocal(t, mac)
	if r, _ := amorcer(t, base, p.jeton, ""); r.StatusCode != http.StatusFound || cookieDe(r) == nil {
		t.Fatalf("témoin : avec l'en-tête, l'amorçage pose le cookie (%d)", r.StatusCode)
	}
	j := p.jeton
	cas := map[string]func() *http.Request{
		"sans en-tête": func() *http.Request { r, _ := http.NewRequest("GET", base+CheminAmorce, nil); return r },
		"en-tête faux": func() *http.Request {
			r, _ := http.NewRequest("GET", base+CheminAmorce, nil)
			r.Header.Set(EnTeteJeton, nouveauJeton())
			return r
		},
		"jeton dans l'URL": func() *http.Request {
			r, _ := http.NewRequest("GET", base+CheminAmorce+"?jeton="+j+"&X-Fitra-Pont="+j+"&x-fitra-pont="+j+"&"+NomCookie+"="+j, nil)
			return r
		},
		"jeton en cookie": func() *http.Request {
			r, _ := http.NewRequest("GET", base+CheminAmorce, nil)
			r.Header.Set("Cookie", EnTeteJeton+"="+j+"; "+NomCookie+"="+j)
			return r
		},
		"cookie valide seul": func() *http.Request {
			r, _ := http.NewRequest("GET", base+CheminAmorce, nil)
			r.Header.Set("Cookie", NomCookie+"="+p.cookie)
			return r
		},
	}
	for nom, f := range cas {
		r, corps := faire(t, clientNu(), f())
		if r.StatusCode != 401 || codeDuCorps(corps) != "jeton_pont" || cookieDe(r) != nil || r.Header.Get("Location") != "" {
			t.Errorf("%s : %d %s %v", nom, r.StatusCode, corps, r.Header)
		}
	}
	// une autre méthode, même avec l'en-tête : traitée ici, jamais transmise
	req, _ := http.NewRequest("POST", base+CheminAmorce, strings.NewReader("{}"))
	req.Header.Set(EnTeteJeton, j)
	if r, _ := faire(t, clientNu(), req); r.StatusCode != http.StatusMethodNotAllowed || cookieDe(r) != nil {
		t.Errorf("POST sur l'amorçage : %d", r.StatusCode)
	}
	if n := mac.nombre(); n != 0 {
		t.Fatalf("l'amorçage est parti vers le Mac (%d fois)", n)
	}
}

// Les attributs du cookie et la redirection relative.
func TestAmorceCookieEtRedirection(t *testing.T) {
	mac := &fauxMac{}
	base, p := pontLocal(t, mac)
	r, _ := amorcer(t, base, p.jeton, "")
	if r.StatusCode != http.StatusFound || r.Header.Get("Location") != "/" {
		t.Fatalf("amorçage sans « vers » : %d vers %q", r.StatusCode, r.Header.Get("Location"))
	}
	sc := r.Header.Values("Set-Cookie")
	if len(sc) != 1 {
		t.Fatalf("un seul Set-Cookie attendu : %q", sc)
	}
	morceaux := strings.Split(sc[0], ";")
	nom, val, _ := strings.Cut(morceaux[0], "=")
	if nom != NomCookie || val != p.cookie || len(val) < 64 || val == p.jeton {
		t.Fatalf("nom ou valeur : %q", morceaux[0])
	}
	attrs := map[string]string{}
	for _, m := range morceaux[1:] {
		k, v, _ := strings.Cut(strings.TrimSpace(m), "=")
		attrs[strings.ToLower(k)] = v
	}
	if _, ok := attrs["httponly"]; !ok {
		t.Errorf("HttpOnly manque : %q", sc[0])
	}
	if !strings.EqualFold(attrs["samesite"], "Strict") {
		t.Errorf("SameSite=Strict manque : %q", sc[0])
	}
	if v, ok := attrs["path"]; !ok || v != "/" {
		t.Errorf("Path=/ manque : %q", sc[0])
	}
	for _, interdit := range []string{"domain", "secure", "max-age", "expires"} {
		if _, ok := attrs[interdit]; ok {
			t.Errorf("attribut %s interdit (cookie de session, hôte seul, http local) : %q", interdit, sc[0])
		}
	}
	if !strings.Contains(r.Header.Get("Cache-Control"), "no-store") {
		t.Errorf("la réponse d'amorçage ne doit pas être gardée en cache : %q", r.Header.Get("Cache-Control"))
	}
	sansCORS(t, "amorçage", r)
	u, _ := url.Parse(base)
	for _, vers := range []string{"/", "/parler", "/v1/ia/conversation?x=1&y=2", "/a/b/../c", "/%2F/x", "/_fitra/appareil", "/@evil.example"} {
		r, _ := amorcer(t, base, p.jeton, "?"+url.Values{"vers": {vers}}.Encode())
		loc := r.Header.Get("Location")
		if r.StatusCode != http.StatusFound || loc != vers || cookieDe(r) == nil {
			t.Errorf("vers %q : %d vers %q", vers, r.StatusCode, loc)
			continue
		}
		if dest, err := u.Parse(loc); err != nil || dest.Scheme != "http" || dest.Host != u.Host {
			t.Errorf("vers %q : la redirection sort de l'origine (%v)", vers, dest)
		}
	}
	if r, _ := amorcer(t, base, p.jeton, "?vers="); r.StatusCode != http.StatusFound || r.Header.Get("Location") != "/" {
		t.Errorf("vers vide : %d vers %q", r.StatusCode, r.Header.Get("Location"))
	}
	if n := mac.nombre(); n != 0 {
		t.Fatalf("l'amorçage est parti vers le Mac (%d fois)", n)
	}
}

// Une redirection vers une autre origine (ou douteuse) est refusée : 400 vers_refuse, sans cookie ni Location.
func TestAmorceRedirectionEtrangereRefusee(t *testing.T) {
	mac := &fauxMac{}
	base, p := pontLocal(t, mac)
	if r, _ := amorcer(t, base, p.jeton, "?vers=%2Fparler"); r.StatusCode != http.StatusFound {
		t.Fatalf("témoin : un chemin relatif passe (%d)", r.StatusCode)
	}
	mauvais := []string{
		"//evil.example", "//evil.example/x", "///evil.example", "//", "/\\evil.example", "\\\\evil.example",
		"\\/evil.example", "/\\/evil.example", "http://evil.example/", "https://evil.example", "HTTP://evil.example",
		"http:evil.example", "javascript:alert(1)", "data:text/html,x", "evil.example", "parler", " /parler",
		"/\t/evil.example", "/\n/evil.example", "/\r\n/evil.example", "/x\x00", "/x y", "/x\x7f", "/café",
		"/" + strings.Repeat("a", 3000),
	}
	refuse := func(quoi, requete string) {
		t.Helper()
		r, corps := amorcer(t, base, p.jeton, requete)
		if r.StatusCode != 400 || codeDuCorps(corps) != "vers_refuse" || cookieDe(r) != nil || r.Header.Get("Location") != "" {
			t.Errorf("%s : %d %s, Location %q", quoi, r.StatusCode, corps, r.Header.Get("Location"))
		}
	}
	for _, v := range mauvais {
		refuse(strconv.Quote(v), "?"+url.Values{"vers": {v}}.Encode())
	}
	refuse("deux « vers »", "?vers=%2Fa&vers=%2F%2Fevil.example")
	refuse("deux « vers » sages", "?vers=%2Fa&vers=%2Fb")
	if n := mac.nombre(); n != 0 {
		t.Fatalf("l'amorçage est parti vers le Mac (%d fois)", n)
	}
}

// Le Mac ne reçoit JAMAIS fitra_pont (ni sa valeur, ni le jeton) ; les autres cookies passent tels quels.
func TestLeMacNeRecoitJamaisLeCookie(t *testing.T) {
	mac := &fauxMac{}
	base, p := pontLocal(t, mac)
	cp := NomCookie + "=" + p.cookie
	cas := []struct {
		entetes []string
		jeton   bool
		attendu []string
	}{
		{[]string{"a=1; " + cp + "; b=2"}, false, []string{"a=1; b=2"}},
		{[]string{cp}, false, nil},
		{[]string{cp + "; theme=sombre"}, true, []string{"theme=sombre"}},
		{[]string{"a=1;" + cp + ";b=2"}, false, []string{"a=1; b=2"}},
		{[]string{cp, "x=1; FITRA_PONT=zzz; Fitra_Pont=" + p.cookie}, false, []string{"x=1"}},
		{[]string{"fitra_pontX=1; x=fitra_pont; " + cp + "; fitra=2"}, false, []string{"fitra_pontX=1; x=fitra_pont; fitra=2"}},
		{[]string{"seul=1"}, true, []string{"seul=1"}},
		{nil, true, nil},
	}
	for i, c := range cas {
		req, _ := http.NewRequest("POST", base+"/v1/ia/conversation", strings.NewReader("{}"))
		for _, h := range c.entetes {
			req.Header.Add("Cookie", h)
		}
		if c.jeton {
			req.Header.Set(EnTeteJeton, p.jeton)
		}
		avant := mac.nombre()
		r, _ := faire(t, clientNu(), req)
		if r.StatusCode != 200 || mac.nombre() != avant+1 {
			t.Errorf("cas %d : %d, la requête n'est pas arrivée au Mac", i, r.StatusCode)
			continue
		}
		vu := mac.dernier()
		recu := vu.Header.Values("Cookie")
		if len(recu) == 0 {
			recu = nil
		}
		if !reflect.DeepEqual(recu, c.attendu) {
			t.Errorf("cas %d : le Mac reçoit Cookie %q, attendu %q", i, recu, c.attendu)
		}
		for k, vs := range vu.Header {
			for _, v := range vs {
				if strings.Contains(v, p.cookie) || strings.Contains(v, p.jeton) {
					t.Errorf("cas %d : le secret du pont part vers le Mac dans %s", i, k)
				}
			}
		}
		for _, ck := range vu.Cookies() {
			if strings.EqualFold(ck.Name, NomCookie) {
				t.Errorf("cas %d : le Mac reçoit un cookie %s", i, ck.Name)
			}
		}
	}
}

// Le parcours de la WebView : loadUrl(amorçage, en-tête) ; la redirection et la suite ne portent que le cookie.
func TestParcoursWebView(t *testing.T) {
	mac := &fauxMac{}
	base, p := pontLocal(t, mac)
	jar, _ := cookiejar.New(nil)
	// la WebView ne repose pas l'en-tête du loadUrl sur la redirection : on l'enlève comme elle
	cl := &http.Client{Jar: jar, CheckRedirect: func(r *http.Request, _ []*http.Request) error { r.Header.Del(EnTeteJeton); return nil }}
	req, _ := http.NewRequest("GET", base+CheminAmorce+"?vers=%2Fparler", nil)
	req.Header.Set(EnTeteJeton, p.jeton)
	r, corps := faire(t, cl, req)
	if r.StatusCode != 200 || string(corps) != "ok" || mac.nombre() != 1 {
		t.Fatalf("la page après l'amorçage : %d %q, %d requête(s) au Mac", r.StatusCode, corps, mac.nombre())
	}
	vu := mac.dernier()
	if vu.URL.Path != "/parler" || vu.Header.Get(EnTeteJeton) != "" || vu.Header.Get("Cookie") != "" {
		t.Fatalf("le Mac reçoit %s, jeton %q, cookie %q", vu.URL.Path, vu.Header.Get(EnTeteJeton), vu.Header.Get("Cookie"))
	}
	// un fetch de la page : le cookie seul
	req2, _ := http.NewRequest("GET", base+"/api/interface", nil)
	if r, _ := faire(t, cl, req2); r.StatusCode != 200 || mac.nombre() != 2 {
		t.Fatalf("fetch de la page : %d", r.StatusCode)
	}
	u, _ := url.Parse(base)
	if len(jar.Cookies(u)) != 1 {
		t.Fatalf("la WebView garde un seul cookie pour 127.0.0.1 : %v", jar.Cookies(u))
	}
	ul, _ := url.Parse("http://localhost:" + u.Port() + "/")
	if len(jar.Cookies(ul)) != 0 {
		t.Fatalf("sans Domain, le cookie reste à l'hôte qui l'a posé : %v", jar.Cookies(ul))
	}
}

// Un Host étranger (rebinding DNS) est refusé : 421 hote_refuse, même avec le jeton ET le cookie ; rien ne part.
func TestHoteEtrangerRefuse(t *testing.T) {
	mac := &fauxMac{}
	base, p := pontLocal(t, mac)
	u, _ := url.Parse(base)
	port := u.Port()
	n, _ := strconv.Atoi(port)
	autre := strconv.Itoa(n + 1)
	avec := func(host, chemin string) (*http.Response, []byte) {
		req, _ := http.NewRequest("GET", base+chemin, nil)
		req.Host = host
		req.Header.Set(EnTeteJeton, p.jeton)
		req.Header.Set("Cookie", NomCookie+"="+p.cookie)
		return faire(t, clientNu(), req)
	}
	for _, h := range []string{"127.0.0.1:" + port, "localhost:" + port} {
		if r, _ := avec(h, "/v1/ia/conversation"); r.StatusCode != 200 {
			t.Fatalf("témoin : Host %q doit passer (%d)", h, r.StatusCode)
		}
	}
	vus := mac.nombre()
	etrangers := []string{
		"evil.example:" + port, "evil.example", "127.0.0.1:" + autre, "127.0.0.1", "localhost", "localhost:" + autre,
		"127.0.0.1.evil.example:" + port, "localhost.evil.example:" + port, "[::1]:" + port, "0.0.0.0:" + port,
		"127.0.0.2:" + port, "127.0.0.1:" + port + ".evil.example",
	}
	for _, h := range etrangers {
		r, corps := avec(h, "/v1/ia/conversation")
		if r.StatusCode != http.StatusMisdirectedRequest || codeDuCorps(corps) != "hote_refuse" {
			t.Errorf("Host %q : %d %s", h, r.StatusCode, corps)
		}
		sansCORS(t, "Host "+h, r)
		if r, _ := avec(h, CheminAmorce); r.StatusCode != http.StatusMisdirectedRequest || cookieDe(r) != nil {
			t.Errorf("amorçage, Host %q : %d", h, r.StatusCode)
		}
	}
	// la forme absolue de la ligne de requête (comme un mandataire) : c'est son hôte qui compte
	c, err := net.Dial("tcp", u.Host)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	fmt.Fprintf(c, "GET http://evil.example/v1/ia/conversation HTTP/1.1\r\nHost: %s\r\n%s: %s\r\nConnection: close\r\n\r\n", u.Host, EnTeteJeton, p.jeton)
	if r, err := http.ReadResponse(bufio.NewReader(c), nil); err != nil || r.StatusCode != http.StatusMisdirectedRequest {
		t.Errorf("forme absolue vers evil.example : %v %v", r, err)
	}
	if mac.nombre() != vus {
		t.Fatalf("%d requête(s) d'un Host étranger parties vers le Mac", mac.nombre()-vus)
	}
}

// Aucun en-tête Access-Control-* ne sort du mandataire : ni les siens, ni ceux que le Mac enverrait.
func TestJamaisDAccessControl(t *testing.T) {
	mac := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Access-Control-Allow-Origin", "*")
		w.Header().Set("Access-Control-Allow-Credentials", "true")
		w.Header().Set("Access-Control-Allow-Headers", EnTeteJeton)
		w.Header().Set("Access-Control-Expose-Headers", "X-Mac")
		w.Header().Set("X-Mac", "oui")
		io.WriteString(w, "ok")
	})
	base, p := pontLocal(t, mac)
	req, _ := http.NewRequest("GET", base+"/api/interface", nil)
	req.Header.Set(EnTeteJeton, p.jeton)
	req.Header.Set("Origin", "http://evil.example")
	r, _ := faire(t, clientNu(), req)
	if r.StatusCode != 200 || r.Header.Get("X-Mac") != "oui" {
		t.Fatalf("témoin : la réponse du Mac et ses en-têtes ordinaires passent (%d, %v)", r.StatusCode, r.Header)
	}
	sansCORS(t, "réponse du Mac", r)
	pre, _ := http.NewRequest("OPTIONS", base+"/v1/ia/conversation", nil)
	pre.Header.Set("Origin", "http://evil.example")
	pre.Header.Set("Access-Control-Request-Method", "POST")
	pre.Header.Set("Access-Control-Request-Headers", "x-fitra-pont")
	if r, _ := faire(t, clientNu(), pre); r.StatusCode != 401 {
		t.Errorf("préflight d'une autre origine : %d", r.StatusCode)
	} else {
		sansCORS(t, "préflight", r)
	}
	r401, _ := amorcer(t, base, "", "")
	r400, _ := amorcer(t, base, p.jeton, "?vers=%2F%2Fevil.example")
	sansCORS(t, "amorçage 401", r401)
	sansCORS(t, "amorçage 400", r400)
}

// Un pont sans cookie (jamais fabriqué ainsi) : un cookie vide n'ouvre rien, et l'amorçage refuse de poser du vide.
func TestCookieVideFerme(t *testing.T) {
	mac := &fauxMac{}
	_, p := pontLocal(t, mac)
	p.cookie = ""
	l, _ := net.Listen("tcp", "127.0.0.1:0")
	s := &http.Server{Handler: p.mandataire()}
	go s.Serve(l)
	defer s.Close()
	base := "http://" + l.Addr().String()
	for _, c := range []string{NomCookie + "=", NomCookie + `=""`} {
		if r, _ := conv(t, base, c); r.StatusCode != 401 {
			t.Errorf("cookie vide %q : %d", c, r.StatusCode)
		}
	}
	r, corps := amorcer(t, base, p.jeton, "")
	if r.StatusCode != 500 || codeDuCorps(corps) != CodeInterne || cookieDe(r) != nil {
		t.Errorf("amorçage d'un pont sans cookie : %d %s %v", r.StatusCode, corps, r.Header)
	}
	req, _ := http.NewRequest("GET", base+"/api/interface", nil)
	req.Header.Set(EnTeteJeton, p.jeton)
	if r, _ := faire(t, clientNu(), req); r.StatusCode != 200 || mac.nombre() != 1 {
		t.Fatalf("témoin : l'en-tête marche toujours (%d, %d)", r.StatusCode, mac.nombre())
	}
}

// Le cookie est comparé en temps constant (lecture du SOURCE, comme pour le jeton) : jamais == / != sur p.cookie ni
// sur la valeur d'un cookie reçu (.Value), sauf contre "" ; et subtle.ConstantTimeCompare porte les deux.
func TestCookieCompareEnTempsConstant(t *testing.T) {
	fs := token.NewFileSet()
	f, err := parser.ParseFile(fs, "fitramobile.go", nil, 0)
	if err != nil {
		t.Fatal(err)
	}
	estSel := func(nom string) func(ast.Expr) bool {
		return func(e ast.Expr) bool { s, ok := e.(*ast.SelectorExpr); return ok && s.Sel.Name == nom }
	}
	estCookie, estValeur := estSel("cookie"), estSel("Value")
	vide := func(e ast.Expr) bool { b, ok := e.(*ast.BasicLit); return ok && b.Value == `""` }
	avecCookie, avecValeur := 0, 0
	ast.Inspect(f, func(n ast.Node) bool {
		switch x := n.(type) {
		case *ast.BinaryExpr:
			if x.Op != token.EQL && x.Op != token.NEQ || vide(x.X) || vide(x.Y) {
				return true
			}
			if estCookie(x.X) || estCookie(x.Y) || estValeur(x.X) || estValeur(x.Y) {
				t.Errorf("%s : comparaison directe du cookie", fs.Position(x.Pos()))
			}
		case *ast.CallExpr:
			if s, ok := x.Fun.(*ast.SelectorExpr); ok && s.Sel.Name == "ConstantTimeCompare" {
				for _, a := range x.Args {
					ast.Inspect(a, func(m ast.Node) bool {
						if e, ok := m.(ast.Expr); ok {
							if estCookie(e) {
								avecCookie++
							}
							if estValeur(e) {
								avecValeur++
							}
						}
						return true
					})
				}
			}
		}
		return true
	})
	if avecCookie < 1 || avecValeur < 1 {
		t.Fatalf("subtle.ConstantTimeCompare doit comparer la valeur reçue (%d) et p.cookie (%d)", avecValeur, avecCookie)
	}
}

// L'API de l'AAR : l'adresse d'amorçage, jamais le jeton ni le cookie dedans.
func TestAPIAdresseAmorce(t *testing.T) {
	mac := &fauxMac{}
	base, p := pontLocal(t, mac)
	mu.Lock()
	avant := courant
	courant = p
	mu.Unlock()
	t.Cleanup(func() { mu.Lock(); courant = avant; mu.Unlock() })
	a := AdresseAmorce("")
	if a != base+CheminAmorce {
		t.Fatalf("AdresseAmorce(\"\") = %q, attendu %q", a, base+CheminAmorce)
	}
	a2 := AdresseAmorce("/parler?x=1")
	if a2 != base+CheminAmorce+"?vers=%2Fparler%3Fx%3D1" {
		t.Fatalf("AdresseAmorce(\"/parler?x=1\") = %q", a2)
	}
	for _, m := range []string{"//evil.example", "http://evil.example/", "parler", "/\\evil.example"} {
		if s := AdresseAmorce(m); s != "" {
			t.Errorf("AdresseAmorce(%q) = %q : vide attendu", m, s)
		}
	}
	for _, s := range []string{a, a2} {
		if strings.Contains(s, p.jeton) || strings.Contains(s, p.cookie) {
			t.Fatalf("un secret dans l'adresse : %q", s)
		}
	}
	req, _ := http.NewRequest("GET", a2, nil)
	req.Header.Set(EnTeteJeton, Jeton())
	if r, _ := faire(t, clientNu(), req); r.StatusCode != http.StatusFound || r.Header.Get("Location") != "/parler?x=1" || cookieDe(r) == nil {
		t.Fatalf("suivre l'adresse rendue : %d vers %q", r.StatusCode, r.Header.Get("Location"))
	}
	mu.Lock()
	courant = nil
	mu.Unlock()
	if s := AdresseAmorce(""); s != "" {
		t.Fatalf("sans pont : %q", s)
	}
}

// Aucune fonction publique (l'API gomobile) ne rend la valeur du cookie. Toute NOUVELLE fonction publique fait tomber
// ce test : la vérifier, puis l'ajouter ici.
func TestAPIPubliqueSansCookie(t *testing.T) {
	connues := map[string]bool{"CodeDe": true, "Etat": true, "DemarrerQR": true, "DemarrerQRAvecCoffre": true, "Demarrer": true,
		"Jeton": true, "Fermer": true, "Version": true, "AdresseAmorce": true,
		"DemarrerQRSurPort": true, "DemarrerQRAvecCoffreSurPort": true, // elles rendent un port, jamais le cookie
		"PoserVariante": true} // elle ne rend qu'une erreur (« variante_inconnue »), jamais le cookie
	f, err := parser.ParseFile(token.NewFileSet(), "fitramobile.go", nil, 0)
	if err != nil {
		t.Fatal(err)
	}
	for _, d := range f.Decls {
		if fd, ok := d.(*ast.FuncDecl); ok && fd.Recv == nil && fd.Name.IsExported() && !connues[fd.Name.Name] {
			t.Errorf("nouvelle fonction publique %s : vérifie qu'elle ne rend pas le cookie, puis ajoute-la ici", fd.Name.Name)
		}
	}
	_, p := pontLocal(t, &fauxMac{})
	mu.Lock()
	avant := courant
	courant = p
	mu.Unlock()
	t.Cleanup(func() { mu.Lock(); courant = avant; mu.Unlock() })
	if Jeton() != p.jeton || AdresseAmorce("") == "" {
		t.Fatal("témoin : l'API doit voir CE pont")
	}
	for _, s := range []string{Etat(), Jeton(), Version(), AdresseAmorce(""), AdresseAmorce("/parler"), CodeDe(errPont(CodeInterne, "x", nil))} {
		if strings.Contains(s, p.cookie) {
			t.Fatalf("l'API rend la valeur du cookie : %q", s)
		}
	}
}
