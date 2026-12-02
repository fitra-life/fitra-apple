#!/bin/bash
set -u
ICI="$(cd "$(dirname "$0")/.." && pwd)"
TAGS="$(sed -n 's/^TAGS = //p' "$ICI/Makefile")"

mourir() { echo "construire-ios : $*" >&2; exit 1; }

aide() {
  cat <<'EOF'
usage : scripts/construire-ios.sh <dossier de sortie>
  pose dans le dossier de sortie, qui doit exister :
    Fitramobile.xcframework   iPhone arm64 et simulateur arm64, iOS 17 et plus
    LICENCES-TIERCES.txt      les modules des autres, fabriqué avant le build
    LICENSE                   la Licence Fitra, copie de LICENSE à la racine du dépôt
  refuse si l'un d'eux existe déjà.
La source est recopiée dans un dossier à chemin fixe (/tmp/fitramobile-construction-ios, ou
FITRA_CONSTRUCTION_IOS, qui doit commencer par ce chemin), construite avec -trimpath, puis le dossier est effacé :
aucun chemin de cette machine ne reste dans le binaire, et le même arbre redonne les mêmes octets (dates des archives
mises à zéro, version des frameworks prise de VersionPont, bibliothèques du xcframework dans un ordre fixe).
Réglages : GOMOBILE_BIN (dossier de gomobile et gobind), GOCACHE, FITRA_DISQUE_MIN (Gio libres exigés, 15 par défaut).
Avant de construire : 15 Gio libres au moins par défaut, charge sous 20, pas déjà 2 gros calculs.
EOF
}

garde_machine() {
  local libre charge n min="${FITRA_DISQUE_MIN:-15}"
  case "$min" in ""|*[!0-9]*) mourir "FITRA_DISQUE_MIN doit être un nombre entier de Gio : $min" ;; esac
  libre=$(df -g /System/Volumes/Data | awk 'NR==2 {print $4}')
  [ "$libre" -ge "$min" ] || mourir "disque : $libre Gio libres, il en faut $min : je ne construis pas"
  charge=$(sysctl -n vm.loadavg | awk '{print int($2)}')
  [ "$charge" -lt 20 ] || mourir "charge $charge : il faut moins de 20"
  n=$(ps -axo comm | grep -cE '(^|/)(cargo|rustc|gomobile|gradle|xcodebuild|go)$')
  [ "$n" -lt 2 ] || mourir "déjà $n gros calculs"
  echo "machine : $libre Gio libres, charge $charge, $n gros calcul(s) en cours"
}

ios() {
  local d="$1" xcf licences licence_fitra f etat n cons tmpc version
  cons="${FITRA_CONSTRUCTION_IOS:-/tmp/fitramobile-construction-ios}"
  case "$cons" in /tmp/fitramobile-construction-ios*|/private/tmp/fitramobile-construction-ios*) ;; *) mourir "FITRA_CONSTRUCTION_IOS doit commencer par /tmp/fitramobile-construction-ios : $cons" ;; esac
  case "$cons" in *..*) mourir "FITRA_CONSTRUCTION_IOS ne doit pas contenir .. : $cons" ;; esac
  tmpc="$cons-tmp"
  [ -d "$d" ] || mourir "le dossier de sortie n'existe pas : $d"
  d="$(cd "$d" && pwd)"
  xcf="$d/Fitramobile.xcframework"; licences="$d/LICENCES-TIERCES.txt"; licence_fitra="$d/LICENSE"
  [ ! -e "$xcf" ] || mourir "$xcf existe déjà : je n'écrase pas"
  [ ! -e "$licences" ] || mourir "$licences existe déjà : je n'écrase pas"
  [ ! -e "$licence_fitra" ] || mourir "$licence_fitra existe déjà : je n'écrase pas"
  LIC="$ICI/LICENSE"; [ -s "$LIC" ] || LIC="$ICI/../../LICENSE"
  [ -s "$LIC" ] || mourir "pas de LICENSE à la racine du dépôt (ni dans $ICI, ni deux dossiers au-dessus)"
  [ -n "$TAGS" ] || mourir "étiquettes du Makefile introuvables"
  etat="propre"; [ -z "$(git -C "$ICI" status --porcelain 2>/dev/null)" ] || etat="MODIFIÉ"
  echo "source : $(git -C "$ICI" rev-parse --short HEAD 2>/dev/null || echo '?'), arbre $etat"
  garde_machine
  [ ! -e "$cons" ] || rm -r -- "$cons" || mourir "impossible de vider $cons"
  [ ! -e "$tmpc" ] || rm -r -- "$tmpc" || mourir "impossible de vider $tmpc"
  mkdir -p "$cons" "$tmpc" || mourir "impossible de créer $cons"
  export TMPDIR="$tmpc"
  "$ICI/scripts/licences-tierces.sh" fabriquer ios "$licences" || mourir "licences tierces incomplètes : je ne construis pas"
  cp -n "$LIC" "$licence_fitra" && cmp -s "$LIC" "$licence_fitra" || mourir "pose de $licence_fitra impossible"
  export PATH="${GOMOBILE_BIN:-$HOME/Desktop/fitra-connecteur-outils/bin}:$PATH" GOFLAGS=-mod=mod ZERO_AR_DATE=1
  if [ -e "$ICI/.git" ]; then
    echo "source : arbre suivi par git (git archive HEAD) recopié dans $cons"
    git -C "$ICI" archive HEAD | tar -x -C "$cons" || mourir "recopie de l'arbre suivi par git impossible"
  else
    echo "source : pas de .git, dossier courant recopié (sans .DS_Store) dans $cons"
    tar -C "$ICI" --exclude .DS_Store -cf - . | tar -x -C "$cons" || mourir "recopie du dossier impossible"
  fi
  (cd "$cons/mobile" && nice -n 10 env GOMAXPROCS=4 gomobile bind -target=ios/arm64,iossimulator/arm64 -iosversion 17.0 \
     -tags "$TAGS" -trimpath -ldflags "-s -w" -o "$cons/Fitramobile.xcframework" .) || mourir "gomobile a échoué"
  cp -R "$cons/Fitramobile.xcframework" "$xcf" || mourir "copie du xcframework impossible"
  version="$(sed -n 's/^const VersionPont = "\([^"]*\)".*/\1/p' "$cons/mobile/fitramobile.go")"
  [ -n "$version" ] || mourir "VersionPont introuvable dans mobile/fitramobile.go"
  for f in "$xcf"/*/Fitramobile.framework/Info.plist; do
    [ -f "$f" ] || mourir "pas d'Info.plist de framework dans $xcf"
    plutil -replace CFBundleVersion -string "$version" "$f" && plutil -replace CFBundleShortVersionString -string "$version" "$f" \
      || mourir "version impossible à poser dans $f"
  done
  if [ "$(plutil -extract AvailableLibraries.0.LibraryIdentifier raw -o - "$xcf/Info.plist")" != "ios-arm64" ]; then
    plutil -extract AvailableLibraries.0 xml1 -o "$tmpc/premiere.xml" "$xcf/Info.plist" \
      && plutil -insert AvailableLibraries -xml "$(cat "$tmpc/premiere.xml")" -append "$xcf/Info.plist" \
      && plutil -remove AvailableLibraries.0 "$xcf/Info.plist" || mourir "ordre des bibliothèques impossible à fixer"
  fi
  plutil -convert xml1 "$xcf/Info.plist" || mourir "Info.plist du xcframework illisible"
  [ "$(plutil -extract AvailableLibraries.0.LibraryIdentifier raw -o - "$xcf/Info.plist")" = "ios-arm64" ] \
    && [ "$(plutil -extract AvailableLibraries.1.LibraryIdentifier raw -o - "$xcf/Info.plist")" = "ios-arm64-simulator" ] \
    || mourir "les bibliothèques du xcframework ne sont pas ios-arm64 puis ios-arm64-simulator"
  plutil -p "$xcf/Info.plist" | grep -E 'LibraryIdentifier|SupportedPlatformVariant'
  for f in "$xcf"/*/Fitramobile.framework/Fitramobile; do
    [ -f "$f" ] || mourir "pas de binaire dans $xcf"
    echo "== $(basename "$(dirname "$(dirname "$f")")") : $(lipo -archs "$f")"
    otool -arch arm64 -l "$f" | grep -A4 LC_BUILD_VERSION | grep -E 'platform|minos|sdk [0-9]' | sort -u
    n=$(strings -a "$f" | grep -c '/U[s]ers/')
    [ "$n" = 0 ] || mourir "$n chemin(s) de dossier personnel dans $f : un chemin de cette machine reste dans le binaire"
    echo "   aucun chemin de dossier personnel dans ce binaire"
  done
  "$ICI/scripts/licences-tierces.sh" verifier "$licences" "$xcf" || mourir "$licences ne couvre pas le xcframework"
  rm -r -- "$cons" "$tmpc" || mourir "impossible d'effacer $cons"
  echo "dossier de construction effacé : $cons"
}

case "${1:-}" in
  ""|-h|--help) aide; exit 2 ;;
  *) ios "$1" ;;
esac
