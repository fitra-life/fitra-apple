# Étiquettes de construction : retirent de tailscale.com tout ce qui n'est pas utile au connecteur ET, surtout,
# le « PeerAPI » (Taildrop, ping de diagnostic) qui, en mode userspace, écoute en TCP sur TOUTES les interfaces
# du système (constaté : *:58436, port dérivé de l'adresse du réseau privé). Sans ces étiquettes,
# TestEcouteTCPSeulementBoucle ÉCHOUE : c'est son témoin.
TAGS = ts_omit_peerapiserver,ts_omit_peerapiclient,ts_omit_taildrop,ts_omit_logtail,ts_omit_clientupdate,ts_omit_c2n,ts_omit_drive,ts_omit_ssh,ts_omit_webclient,ts_omit_aws,ts_omit_bird,ts_omit_appconnectors,ts_omit_capture,ts_omit_debug,ts_omit_captiveportal,ts_omit_portmapper,ts_omit_acme,ts_omit_syspolicy,ts_omit_tpm,ts_omit_useexitnode,ts_omit_advertiseexitnode,ts_omit_advertiseroutes,ts_omit_relayserver,ts_omit_serve,ts_omit_tailnetlock,ts_omit_wakeonlan,ts_omit_posture,ts_omit_kube,ts_omit_systray,ts_omit_doctor,ts_omit_webbrowser

build:
	nice -n 10 go build -tags $(TAGS) -trimpath -ldflags "-s -w" -o bin/fitra-connect ./cmd/fitra-connect
	nice -n 10 go build -tags $(TAGS) -trimpath -ldflags "-s -w" -o bin/fitra-compte-local ./cmd/fitra-compte-local

# FITRA_TMP : dossier de travail à chemin COURT (limite des sockets Unix), à fournir par l'appelant.
# TS_DEBUG_USE_DERP_HTTP : ESSAI LOCAL SEULEMENT (le relais du Headscale local parle en clair sur 127.0.0.1) ;
# lue au démarrage du processus, donc posée ici et non dans le code. Jamais en production.
test:
	TS_DEBUG_USE_DERP_HTTP=1 nice -n 10 go test -count=1 -tags $(TAGS) ./...
