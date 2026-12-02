#!/bin/bash
set -u
set -o pipefail
ICI="$(cd "$(dirname "$0")/.." && pwd)"
TAGS="$(sed -n 's/^TAGS = //p' "$ICI/Makefile")"
LICENCE_RE='^(licen[cs]e|copying)([._-][a-z0-9._-]*)?$'
AVIS_RE='^(notice|patents)([._-][a-z0-9._-]*)?$'
CODE_RE='(\.(go|s|c|h|m|mm|cc|cpp|py|js|ts|sh|mod|sum)|_test)$'

aide() {
  cat <<'EOF'
LICENCES-TIERCES.txt du pont mobile (fitramobile) : pour chaque module Go lié au binaire, son chemin, sa version et
le texte complet de ses fichiers de licence, lus dans le cache des modules Go. Sans réseau (GOPROXY=off,
-mod=readonly) et sans outil à installer.

  scripts/licences-tierces.sh modules <android|ios> [dossier du module]
      liste « chemin<TAB>version<TAB>dossier » des modules tiers liés (go list -deps, étiquettes du Makefile)
  scripts/licences-tierces.sh fabriquer <android|ios> <sortie.txt> [dossier du module]
      écrit le fichier ; refuse si <sortie.txt> existe ; ÉCHOUE si un module n'a pas de fichier de licence
  scripts/licences-tierces.sh verifier <LICENCES-TIERCES.txt> <fichier.aar | Fitramobile.xcframework>
      compare au binaire : l'AAR par ses infos de build (go version -m, égalité exacte) ; le xcframework par ses
      symboles (chaque module tiers qui y a du code doit être dans le fichier)

« Lié » : les paquets que go list -deps voit depuis le paquet mobile, golang.org/x/mobile/bind/seq, et
golang.org/x/mobile/bind/java (Android) ou bind/objc (iOS), que gomobile bind recopie dans le binaire.
Le dossier du module vaut mobile/ par défaut. Le module principal et le code propre de Fitra (fitra.life/…,
remplacé par ../) ne sont pas listés ici.
Un module tiers remplacé par un dossier local, sans version ou absent du cache fait aussi échouer le script.
EOF
}

mourir() { echo "licences-tierces : $*" >&2; exit 1; }

cible() {
  case "$1" in
    android) GOOS_CIBLE=android; LIAISON=golang.org/x/mobile/bind/java ;;
    ios) GOOS_CIBLE=ios; LIAISON=golang.org/x/mobile/bind/objc ;;
    *) mourir "cible inconnue : « $1 » (android ou ios)" ;;
  esac
}

sans_reseau() {
  local d="$1"; shift
  (cd "$d" && env GOFLAGS=-mod=readonly GOPROXY=off nice -n 10 "$@")
}

modules() {
  local brut
  cible "$1"
  [ -f "$2/go.mod" ] || mourir "pas de go.mod dans $2"
  brut="$(sans_reseau "$2" env GOOS="$GOOS_CIBLE" GOARCH=arm64 CGO_ENABLED=1 go list -deps -tags "$TAGS" \
    -f '{{with .Module}}{{.Path}}{{"\t"}}{{.Version}}{{"\t"}}{{.Dir}}{{"\t"}}{{.Main}}{{"\t"}}{{with .Replace}}{{.Path}}{{"\t"}}{{.Version}}{{end}}{{end}}' \
    . golang.org/x/mobile/bind/seq "$LIAISON")" || mourir "go list a échoué (cible $1, dossier $2)"
  printf '%s\n' "$brut" | LC_ALL=C sort -u | awk -F'\t' -v OFS='\t' '
    $1 == "" { next }
    $4 == "true" { next }
    $1 ~ /^fitra\.life\// { next }
    {
      p = $1; v = $2; d = $3
      if ($5 != "") {
        if ($6 == "") { print "licences-tierces : module tiers remplacé par un dossier local : " p " => " $5 > "/dev/stderr"; mauvais = 1; next }
        p = $5; v = $6
      }
      if (v == "") { print "licences-tierces : module sans version : " p > "/dev/stderr"; mauvais = 1; next }
      if (d == "") { print "licences-tierces : module absent du cache des modules : " p "@" v > "/dev/stderr"; mauvais = 1; next }
      print p, v, d
    }
    END { exit mauvais }' || mourir "liste des modules refusée"
}

sous_licences() {
  local brut
  cible "$1"
  brut="$(sans_reseau "$2" env GOOS="$GOOS_CIBLE" GOARCH=arm64 CGO_ENABLED=1 go list -deps -tags "$TAGS" \
    -f '{{with .Module}}{{.Path}}{{"\t"}}{{.Dir}}{{"\t"}}{{.Main}}{{"\t"}}{{end}}{{.Dir}}' \
    . golang.org/x/mobile/bind/seq "$LIAISON")" || mourir "go list (paquets) a échoué (cible $1, dossier $2)"
  printf '%s\n' "$brut" | awk -F'\t' 'NF == 4 && $3 != "true" && $1 !~ /^fitra\.life\// && $2 != "" && index($4, $2 "/") == 1 {
      d = $4
      while (d != $2 && index(d, $2 "/") == 1) { print $2 "\t" d; sub(/\/[^\/]*$/, "", d) }
    }' | LC_ALL=C sort -u | while IFS="$(printf '\t')" read -r racine dossier; do
      for f in $(fichiers_de "$dossier" "$LICENCE_RE") $(fichiers_de "$dossier" "$AVIS_RE"); do
        printf '%s\t%s\n' "$racine" "$f"
      done
    done | LC_ALL=C sort -u
}

fichiers_de() {
  local f n
  for f in "$1"/* "$1"/.[!.]*; do
    [ -f "$f" ] || continue
    n="$(basename "$f" | tr '[:upper:]' '[:lower:]')"
    printf '%s\n' "$n" | grep -qE "$2" || continue
    printf '%s\n' "$n" | grep -qE "$CODE_RE" && continue
    echo "$f"
  done | LC_ALL=C sort
}

section() {
  local t="$1" r="$2" f; shift 2
  echo "================================================================================"
  echo "$t"
  for f in "$@"; do
    echo "--- ${f#"$r"/}"
    cat "$f"
    [ -z "$(tail -c 1 "$f")" ] || echo
  done
  echo
}

texte() {
  local sous="$1" p v d lic avis plus mauvais=0 f
  while IFS="$(printf '\t')" read -r p v d; do
    [ -n "$p" ] || continue
    lic="$(fichiers_de "$d" "$LICENCE_RE")"
    if [ -z "$lic" ]; then
      echo "licences-tierces : AUCUN fichier de licence (LICENSE, LICENCE, COPYING) à la racine de $p@$v ($d)" >&2
      mauvais=1; continue
    fi
    for f in $lic; do
      [ -s "$f" ] || { echo "licences-tierces : fichier de licence vide : $f ($p@$v)" >&2; mauvais=1; }
    done
    avis="$(fichiers_de "$d" "$AVIS_RE")"
    plus="$(awk -F'\t' -v d="$d" '$1 == d {print $2}' "$sous")"
    section "Module : $p $v" "$d" $lic $avis $plus
  done
  return "$mauvais"
}

fabriquer() {
  local c="$1" sortie="$2" d="$3" lignes n goroot gov brouillon binaire sous
  [ ! -e "$sortie" ] || mourir "$sortie existe déjà : je n'écrase pas"
  [ -d "$(dirname "$sortie")" ] || mourir "le dossier de $sortie n'existe pas"
  cible "$c"
  lignes="$(modules "$c" "$d")" || exit 1
  n="$(printf '%s\n' "$lignes" | grep -c .)"
  [ "$n" -gt 0 ] || mourir "aucun module tiers : la liste est sûrement fausse"
  goroot="$(sans_reseau "$d" go env GOROOT)" || mourir "go env GOROOT a échoué"
  gov="$(sans_reseau "$d" go env GOVERSION)" || mourir "go env GOVERSION a échoué"
  [ -s "$goroot/LICENSE" ] || mourir "pas de LICENSE dans $goroot"
  case "$c" in android) binaire="l'AAR" ;; ios) binaire="le xcframework" ;; esac
  sous="$(mktemp "${TMPDIR:-/tmp}/licences-sous.XXXXXX")" || mourir "mktemp a échoué"
  sous_licences "$c" "$d" > "$sous" || mourir "licences des sous-paquets : échec"
  brouillon="$(mktemp "${TMPDIR:-/tmp}/licences-brouillon.XXXXXX")" || mourir "mktemp a échoué"
  {
    echo "LICENCES TIERCES : fitramobile (le pont mobile de Fitra), cible $c/arm64"
    echo "Third-party licenses: fitramobile (Fitra's mobile bridge), target $c/arm64"
    echo
    echo "Ce fichier accompagne $binaire. Pour chaque module Go lié au binaire, il donne son chemin, sa version et"
    echo "le texte complet de ses fichiers de licence (LICENSE, LICENCE, COPYING, et NOTICE ou PATENTS s'il y en a),"
    echo "lus dans le cache des modules Go : à la racine du module, et dans chaque dossier entre un paquet lié et"
    echo "cette racine (titrés par leur chemin dans le module). Le code propre de Fitra (fitra.life/...) est sous la"
    echo "Licence Fitra (le fichier LICENSE à côté) et n'est pas listé ici."
    echo
    echo "Fabriqué par scripts/licences-tierces.sh, sans réseau : go list -deps (GOOS=$GOOS_CIBLE GOARCH=arm64"
    echo "CGO_ENABLED=1, étiquettes du Makefile) du paquet mobile, de golang.org/x/mobile/bind/seq et de $LIAISON."
    echo "  $gov"
    echo "  go.mod  sha256 $(shasum -a 256 "$d/go.mod" | awk '{print $1}')"
    [ -f "$d/go.sum" ] && echo "  go.sum  sha256 $(shasum -a 256 "$d/go.sum" | awk '{print $1}')"
    echo "  étiquettes : $TAGS"
    echo
    echo "Modules tiers : $n, plus Go lui-même (la bibliothèque standard et le runtime)."
    printf '%s\n' "$lignes" | awk -F'\t' '{print "  " $1 " " $2}'
    echo
    section "Go : $gov (la bibliothèque standard et le runtime, The Go Authors)" "$goroot" "$goroot/LICENSE" "$goroot/PATENTS"
    printf '%s\n' "$lignes" | texte "$sous"
  } > "$brouillon" || mourir "fichier NON posé : une licence manque ou une lecture a échoué (le brouillon incomplet reste dans $brouillon)"
  chmod 644 "$brouillon" || mourir "chmod a échoué sur $brouillon"
  mv -n "$brouillon" "$sortie" || mourir "pose de $sortie impossible"
  [ -e "$brouillon" ] && mourir "$sortie est apparu pendant la fabrication : je n'écrase pas (le mien reste dans $brouillon)"
  echo "licences : $sortie ($n modules tiers + Go, $(shasum -a 256 "$sortie" | awk '{print $1}'))"
}

listes() {
  sed -n 's/^Module : //p' "$1" | LC_ALL=C sort -u
}

verifier() {
  local lic="$1" bin="$2" t f mauvais=0 tranche
  [ -f "$lic" ] || mourir "fichier de licences introuvable : $lic"
  [ -n "$(listes "$lic")" ] || mourir "aucun module dans $lic"
  t="$(mktemp -d "${TMPDIR:-/tmp}/licences-verif.XXXXXX")" || mourir "mktemp a échoué"
  case "$bin" in
    *.aar)
      unzip -q -o "$bin" 'jni/*/libgojni.so' -d "$t" || mourir "pas de libgojni.so dans $bin"
      for f in "$t"/jni/*/libgojni.so; do
        go version -m "$f" | awk -F'\t' '
          $2 == "dep" { if (p != "") print p " " v; p = $3; v = $4; next }
          $2 == "=>" { if ($4 == "(devel)") { v = "(local)" } else { p = $3; v = $4 }; next }
          END { if (p != "") print p " " v }' | grep -v '^fitra\.life/' | LC_ALL=C sort -u > "$t/binaire.txt" \
          || mourir "go version -m a échoué sur $f"
        [ -s "$t/binaire.txt" ] || mourir "aucune info de build dans $f"
        listes "$lic" > "$t/fichier.txt"
        if diff "$t/fichier.txt" "$t/binaire.txt" > "$t/ecart.txt"; then
          echo "verifier : $(basename "$(dirname "$f")")/libgojni.so : les $(grep -c . "$t/binaire.txt") modules du binaire = ceux du fichier"
        else
          echo "verifier : ÉCART entre $lic (<) et le binaire $f (>) :" >&2; cat "$t/ecart.txt" >&2; mauvais=1
        fi
      done ;;
    *.xcframework|*.xcframework/)
      for f in "$bin"/*/Fitramobile.framework/Fitramobile; do
        [ -f "$f" ] || mourir "pas de tranche dans $bin"
        tranche="$(basename "$(dirname "$(dirname "$f")")")"
        nm -arch arm64 "$f" | awk '{print $NF}' | sed 's/^_//' | awk -v liste="$(listes "$lic" | awk '{print $1}' | tr '\n' ' ')" '
          BEGIN { n = split(liste, m, " ") }
          {
            if (!match($0, /^[A-Za-z0-9._~\/-]+/)) next
            s = substr($0, 1, RLENGTH); dern = 0
            for (i = 1; i <= length(s); i++) if (substr(s, i, 1) == "/") dern = i
            if (dern == 0) next
            reste = substr(s, dern + 1); k = index(reste, ".")
            paquet = substr(s, 1, dern) (k ? substr(reste, 1, k - 1) : reste)
            premier = substr(paquet, 1, index(paquet, "/") - 1)
            if (premier !~ /\./ || paquet ~ /^fitra\.life\//) next
            for (j = 1; j <= n; j++) if (paquet == m[j] || index(paquet, m[j] "/") == 1) { vu[m[j]]++; next }
            inconnu[paquet]++
          }
          END {
            for (p in inconnu) { print "INCONNU " p; mauvais = 1 }
            for (j = 1; j <= n; j++) print "vu " m[j] " " (vu[m[j]] + 0)
            exit mauvais
          }' > "$t/$tranche.txt"
        if [ $? -eq 0 ]; then
          echo "verifier : $tranche : $(grep -c '^vu .* [1-9][0-9]*$' "$t/$tranche.txt") modules du fichier ont du code dans le binaire, aucun module inconnu"
        else
          echo "verifier : $tranche : des paquets tiers du binaire ne sont pas dans $lic :" >&2
          grep '^INCONNU' "$t/$tranche.txt" | LC_ALL=C sort >&2; mauvais=1
        fi
      done ;;
    *) mourir "binaire inconnu : $bin (un .aar ou un .xcframework)" ;;
  esac
  echo "verifier : détails dans $t"
  [ "$mauvais" = 0 ] || mourir "le fichier de licences ne couvre pas le binaire"
}

case "${1:-}" in
  modules) modules "${2:?android ou ios}" "${3:-$ICI/mobile}" ;;
  fabriquer) fabriquer "${2:?android ou ios}" "${3:?sortie.txt}" "${4:-$ICI/mobile}" ;;
  verifier) verifier "${2:?LICENCES-TIERCES.txt}" "${3:?fichier.aar ou .xcframework}" ;;
  *) aide; exit 2 ;;
esac
