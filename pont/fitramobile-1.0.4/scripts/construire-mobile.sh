#!/bin/bash
set -u
ICI="$(cd "$(dirname "$0")/.." && pwd)"
NDK="${NDK:-$HOME/Library/Android/sdk/ndk/27.1.12297006}"
READELF="$NDK/toolchains/llvm/prebuilt/darwin-x86_64/bin/llvm-readelf"
TAGS="$(sed -n 's/^TAGS = //p' "$ICI/Makefile")"
PAGE=16384

mourir() { echo "construire-mobile : $*" >&2; exit 1; }

verifier() {
  local aar="$1" d so n bon=0 mauvais=0
  [ -f "$aar" ] || mourir "AAR introuvable : $aar"
  [ -x "$READELF" ] || mourir "llvm-readelf introuvable : $READELF"
  d="$(mktemp -d "${TMPDIR:-/tmp}/aar.XXXXXX")"
  unzip -o -q "$aar" 'jni/*/libgojni.so' -d "$d" || mourir "pas de libgojni.so dans $aar"
  for so in "$d"/jni/*/libgojni.so; do
    echo "== $(basename "$(dirname "$so")")/libgojni.so"
    "$READELF" -lW "$so" | grep -E '^ +(Type|LOAD) '
    n=0
    for al in $("$READELF" -lW "$so" | awk '$1=="LOAD" {print $NF}'); do
      v=$((16#${al#0x}))
      if [ "$v" -lt "$PAGE" ] || [ $((v % PAGE)) -ne 0 ]; then n=$((n+1)); fi
    done
    if [ "$n" = "0" ]; then bon=$((bon+1)); echo "   -> chaque LOAD aligné sur 16 Ko"; else mauvais=$((mauvais+1)); echo "   -> $n segment(s) LOAD sous 16 Ko"; fi
  done
  echo "verdict : $bon lib(s) alignée(s), $mauvais non"
  [ "$mauvais" = "0" ] && [ "$bon" -gt 0 ]
}

garde_machine() {
  local libre charge n
  libre=$(df -g /System/Volumes/Data | awk 'NR==2 {print $4}')
  [ "$libre" -ge 15 ] || mourir "disque : $libre Gio libres, il en faut 15 : je ne construis pas"
  charge=$(sysctl -n vm.loadavg | awk '{print int($2)}')
  [ "$charge" -lt 20 ] || mourir "charge $charge : il faut moins de 20"
  n=$(ps -axo comm | grep -cE '(^|/)(cargo|rustc|gomobile|gradle|xcodebuild|go)$')
  [ "$n" -lt 2 ] || mourir "déjà $n gros calculs"
  echo "machine : $libre Gio libres, charge $charge, $n gros calcul(s) en cours"
}

android() {
  local sortie="$1" cons="${FITRA_CONSTRUCTION:-/tmp/fitramobile-construction}" licences licence_fitra
  case "$sortie" in /*) ;; *) sortie="$PWD/$sortie" ;; esac
  case "$cons" in /tmp/fitramobile-construction*|/private/tmp/fitramobile-construction*) ;; *) mourir "FITRA_CONSTRUCTION doit commencer par /tmp/fitramobile-construction : $cons" ;; esac
  case "$sortie" in *.aar) ;; *) mourir "la sortie doit finir par .aar : $sortie" ;; esac
  licences="${sortie%.aar}-LICENCES-TIERCES.txt"; licence_fitra="${sortie%.aar}-LICENSE.txt"
  LIC="$ICI/LICENSE"; [ -s "$LIC" ] || LIC="$ICI/../../LICENSE"
  [ -s "$LIC" ] || mourir "pas de LICENSE à la racine du dépôt (ni dans $ICI, ni deux dossiers au-dessus)"
  [ ! -e "$licence_fitra" ] || mourir "$licence_fitra existe déjà : je n'écrase pas"
  garde_machine
  "$ICI/scripts/licences-tierces.sh" fabriquer android "$licences" || mourir "licences tierces incomplètes : je ne construis pas"
  cp -n "$LIC" "$licence_fitra" && cmp -s "$LIC" "$licence_fitra" || mourir "pose de $licence_fitra impossible"
  export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}" ANDROID_NDK_HOME="$NDK"
  export JAVA_HOME="${JAVA_HOME:-/Applications/Android Studio.app/Contents/jbr/Contents/Home}"
  export PATH="${GOMOBILE_BIN:-$HOME/Desktop/fitra-connecteur-outils/bin}:$PATH" GOFLAGS=-mod=mod
  [ ! -e "$cons" ] || rm -r -- "$cons" || mourir "impossible de vider $cons"
  mkdir -p "$cons" || mourir "impossible de créer $cons"
  if [ -e "$ICI/.git" ]; then
    echo "source : arbre suivi par git (git archive HEAD) recopié dans $cons"
    git -C "$ICI" archive HEAD | tar -x -C "$cons" || mourir "recopie de l'arbre suivi par git impossible"
  else
    echo "source : pas de .git, dossier courant recopié (sans .DS_Store) dans $cons"
    tar -C "$ICI" --exclude .DS_Store -cf - . | tar -x -C "$cons" || mourir "recopie du dossier impossible"
  fi
  (cd "$cons/mobile" && nice -n 10 env GOMAXPROCS=4 gomobile bind -target=android/arm64 -androidapi 28 -javapkg life.fitra -tags "$TAGS" -trimpath \
     -ldflags "-s -w -extldflags=-Wl,-z,max-page-size=$PAGE" -o "$cons/sortie.aar" .) || mourir "gomobile a échoué"
  cp "$cons/sortie.aar" "$sortie" || mourir "copie de l'AAR impossible"
  verifier "$sortie" || mourir "l'AAR n'est pas alignée sur 16 Ko"
  "$ICI/scripts/licences-tierces.sh" verifier "$licences" "$sortie" || mourir "$licences ne couvre pas l'AAR"
}

case "${1:-}" in
  verifier) verifier "${2:?fichier.aar}" ;;
  android) android "${2:?sortie.aar}" ;;
  *) echo "usage : construire-mobile.sh verifier <fichier.aar> | android <sortie.aar>" >&2; exit 2 ;;
esac
