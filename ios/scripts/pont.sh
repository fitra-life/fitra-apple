#!/bin/bash
set -u
ICI="$(cd "$(dirname "$0")/.." && pwd)"
CONF="${FITRA_PONT_CONF:-$ICI/scripts/pont.conf}"
FW="$ICI/Frameworks"
NOM="Fitramobile.xcframework"

mourir() { echo "pont : $*" >&2; exit 1; }

DOSSIER_DE_TRAVAIL=""
nettoyer() { if [ -n "$DOSSIER_DE_TRAVAIL" ]; then rm -rf "$DOSSIER_DE_TRAVAIL"; fi; }
trap nettoyer EXIT

lire_conf() {
  [ -f "$CONF" ] || mourir "réglages introuvables : $CONF"
  VERSION="$(sed -n 's/^VERSION=//p' "$CONF")"; SOURCE="$(sed -n 's/^SOURCE=//p' "$CONF")"
  ARCHIVE="$(sed -n 's/^ARCHIVE=//p' "$CONF")"; CLE="$(sed -n 's/^CLE=//p' "$CONF")"
  [ -n "$VERSION" ] && [ -n "$SOURCE" ] && [ -n "$ARCHIVE" ] || mourir "VERSION, SOURCE et ARCHIVE sont obligatoires dans $CONF"
  case "$SOURCE" in https://*|file://*) ;; *) mourir "SOURCE doit commencer par https:// (ou file:// pour un miroir local) : $SOURCE" ;; esac
  case "$ARCHIVE" in */*|*..*|"") mourir "ARCHIVE est un nom de fichier, sans dossier : $ARCHIVE" ;; esac
  echo "$CLE" | grep -Eq '^RW[A-Za-z0-9+/]{54}$' || mourir "la clé publique minisign de nos versions n'est pas posée dans $CONF (CLE=RW…) : je ne vérifie rien, donc je ne pose rien"
}

contenu_conforme() {
  local d="$1" sommes="$2" attendus vus
  [ -s "$sommes" ] || { echo "pont : liste d'empreintes vide ou absente : $sommes" >&2; return 1; }
  [ -d "$d/$NOM" ] || { echo "pont : pas de $NOM dans $d" >&2; return 1; }
  (cd "$d" && shasum -a 256 -c --quiet "$sommes") || { echo "pont : une empreinte ne correspond pas" >&2; return 1; }
  attendus="$(awk '{print $2}' "$sommes" | sed 's/^\*//' | LC_ALL=C sort)"
  vus="$(cd "$d" && find "$NOM" -type f | LC_ALL=C sort)"
  [ "$attendus" = "$vus" ] || { echo "pont : des fichiers en plus ou en moins :" >&2; diff <(echo "$attendus") <(echo "$vus") >&2; return 1; }
}

poser() {
  command -v minisign >/dev/null 2>&1 || mourir "minisign est introuvable (brew install minisign) : je ne saute pas la vérification de la signature"
  for o in curl shasum unzip; do command -v "$o" >/dev/null 2>&1 || mourir "$o est introuvable"; done
  lire_conf
  [ -s "$FW/SHA256SUMS" ] || mourir "ios/Frameworks/SHA256SUMS manque : c'est lui qui dit ce que doit contenir le pont"
  [ ! -e "$FW/$NOM" ] || mourir "$FW/$NOM existe déjà : « pont.sh verifier » le contrôle ; efface-le toi-même pour le reposer"
  local t; t="$(mktemp -d "${TMPDIR:-/tmp}/fitra-pont.XXXXXX")" || mourir "dossier temporaire impossible"
  DOSSIER_DE_TRAVAIL="$t"
  echo "pont $VERSION : téléchargement depuis $SOURCE"
  for f in "$ARCHIVE" SHA256SUMS SHA256SUMS.minisig; do
    curl -fsSL --proto '=https,file' --max-filesize 200000000 -o "$t/$f" "$SOURCE/$f" || mourir "téléchargement impossible : $SOURCE/$f"
  done
  local n; n="$(awk -v a="$ARCHIVE" '$2==a || $2=="*"a' "$t/SHA256SUMS" | wc -l | tr -d ' ')"
  [ "$n" = 1 ] || mourir "le SHA256SUMS de la Release n'a pas une ligne (et une seule) pour $ARCHIVE"
  (cd "$t" && awk -v a="$ARCHIVE" '$2==a || $2=="*"a' SHA256SUMS | shasum -a 256 -c --quiet -) || mourir "1. SHA256 : l'archive ne correspond pas au SHA256SUMS de la Release"
  echo "1. SHA256 de l'archive : bon"
  minisign -V -q -P "$CLE" -m "$t/SHA256SUMS" -x "$t/SHA256SUMS.minisig" || mourir "2. minisign : le SHA256SUMS de la Release n'est PAS signé par la clé de nos versions"
  echo "2. signature minisign : bonne"
  mkdir "$t/x" && (cd "$t/x" && unzip -q "../$ARCHIVE") || mourir "archive illisible"
  contenu_conforme "$t/x" "$FW/SHA256SUMS" || mourir "3. le contenu ne correspond pas à ios/Frameworks/SHA256SUMS"
  echo "3. contenu : chaque fichier à son empreinte, aucun en plus"
  mv "$t/x/$NOM" "$FW/$NOM" || mourir "pose impossible dans $FW"
  echo "posé : $FW/$NOM (pont $VERSION)"
}

recette() {
  cat <<'EOF'
Reconstruire le pont soi-même (la recette de nos versions, de la 1.0.1 à la 1.0.4 : scripts/construire-ios.sh de la source de fitramobile) :
  1. Go 1.27.4, et gomobile à la version de nos builds :
       go install golang.org/x/mobile/cmd/gomobile@v0.0.0-20261117202452-47699113848a
       go install golang.org/x/mobile/cmd/gobind@v0.0.0-20261117202452-47699113848a
       gomobile init
  2. Dans le dossier mobile/ de la source de fitramobile, avec les étiquettes TAGS de son Makefile :
       GOFLAGS=-mod=mod gomobile bind -target=ios/arm64,iossimulator/arm64 -iosversion 17.0 -tags "$TAGS" -trimpath -ldflags "-s -w" -o Fitramobile.xcframework .
     (arm64 seulement : pas de simulateur Intel. Le projet l'exclut déjà.)
  3. Pose-le dans ios/Frameworks/. Ton build n'aura PAS nos empreintes (le compilateur C d'Xcode n'est pas le même) : remplace la liste par la tienne,
       ios/scripts/pont.sh empreintes > ios/Frameworks/SHA256SUMS
     Le test d'empreinte de l'appli vérifiera alors TON pont. Les licences tierces de ton pont : scripts/licences-tierces.sh de la même source.
EOF
}

aide() {
  cat <<'EOF'
Le pont réseau de Fitra (Fitramobile.xcframework, environ 40 Mo, écrit en Go : tsnet) n'est PAS dans le dépôt. Ce script le télécharge depuis une
Release de nos versions, le VÉRIFIE, puis le pose dans ios/Frameworks/.

  ios/scripts/pont.sh                 télécharge, vérifie, pose ios/Frameworks/Fitramobile.xcframework
  ios/scripts/pont.sh verifier        vérifie le xcframework déjà posé contre ios/Frameworks/SHA256SUMS
  ios/scripts/pont.sh empreintes      écrit sur la sortie les empreintes du xcframework posé (pour TON propre build)
  ios/scripts/pont.sh recette         comment le reconstruire soi-même avec gomobile

Les vérifications, dans l'ordre ; une seule qui échoue et RIEN n'est posé :
  1. SHA256 : l'archive téléchargée a l'empreinte écrite dans le SHA256SUMS de la Release ;
  2. minisign : ce SHA256SUMS est signé par la clé publique de nos versions (CLE, dans scripts/pont.conf) ;
  3. le contenu : chaque fichier de l'archive a l'empreinte écrite dans ios/Frameworks/SHA256SUMS (versionné), et il n'y a aucun fichier en plus.
Il faut curl, shasum, unzip et minisign (brew install minisign). Sans minisign, le script refuse : il ne saute jamais une vérification.
Réglages : scripts/pont.conf (VERSION, SOURCE, ARCHIVE, CLE). FITRA_PONT_CONF=<fichier> en lit un autre (un miroir à toi, ou les tests).
EOF
}

case "${1:-}" in
  "") poser ;;
  verifier) contenu_conforme "$FW" "$FW/SHA256SUMS" && echo "le pont posé correspond à ios/Frameworks/SHA256SUMS" ;;
  empreintes) [ -d "$FW/$NOM" ] || mourir "pas de $FW/$NOM"; (cd "$FW" && find "$NOM" -type f | LC_ALL=C sort | while IFS= read -r f; do shasum -a 256 "$f"; done) ;;
  recette) recette ;;
  -h|--help) aide ;;
  *) mourir "commande inconnue : $1 (voir --help)" ;;
esac
