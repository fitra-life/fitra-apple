#!/bin/bash
set -u
ICI="$(cd "$(dirname "$0")/.." && pwd)"
MODELE="$ICI/Developpeur/Local.xcconfig.modele"
SORTIE="$ICI/Developpeur/Local.xcconfig"

aide() {
  cat <<'EOF'
La variante DÉVELOPPEUR de Fitra Life : écrit ios/Developpeur/Local.xcconfig (NON versionné) à partir de Local.xcconfig.modele.

  ios/scripts/configurer.sh --equipe <Team ID> --prefixe <préfixe> [--app-group <group.…>] [--trousseau <groupe>] [--remplacer]
  ios/scripts/configurer.sh --equipes        liste les Team ID de tes certificats « Apple Development » (trousseau de session)

  --equipe     ton Team ID : 10 caractères, lettres majuscules et chiffres (Xcode > Settings > Accounts)
  --prefixe    l'identifiant de TON appli iPhone (com.exemple.fitra) ; la montre en dérive (<préfixe>.watchkitapp)
  --app-group  ton App Group (par défaut : group.<préfixe>)
  --trousseau  ton groupe de trousseau (par défaut : <préfixe>.partage)
  --remplacer  réécrit un Local.xcconfig qui existe déjà

Rien n'est envoyé nulle part : le script n'écrit qu'un fichier, à côté du modèle. Il refuse un identifiant de Fitra (life.fitra…) : il est à nous,
ton compte ne pourrait pas l'enregistrer.
EOF
}

mourir() { echo "configurer : $*" >&2; exit 1; }

equipes() {
  local n=0 pem sujet ou
  pem="$(security find-certificate -a -c "Apple Development" -p 2>/dev/null)"
  [ -n "$pem" ] || { echo "aucun certificat « Apple Development » : ouvre Xcode > Settings > Accounts, ajoute ton compte Apple, puis « Manage Certificates »."; return 1; }
  echo "$pem" | awk '/-----BEGIN CERTIFICATE-----/{c++} {print > ("/dev/stdout")}' >/dev/null
  while IFS= read -r ligne; do
    if [ "$ligne" = "-----BEGIN CERTIFICATE-----" ]; then bloc="$ligne"; continue; fi
    bloc="$bloc
$ligne"
    if [ "$ligne" = "-----END CERTIFICATE-----" ]; then
      sujet="$(echo "$bloc" | openssl x509 -noout -subject -nameopt multiline 2>/dev/null)"
      ou="$(echo "$sujet" | sed -n 's/^ *organizationalUnitName *= *//p')"
      [ -n "$ou" ] && { echo "$ou  ($(echo "$sujet" | sed -n 's/^ *commonName *= *//p'))"; n=$((n+1)); }
    fi
  done <<EOF
$pem
EOF
  [ "$n" -gt 0 ]
}

EQUIPE=""; PREFIXE=""; GROUPE=""; TROUSSEAU=""; REMPLACER=0
while [ $# -gt 0 ]; do
  case "$1" in
    --equipes) equipes; exit $? ;;
    --equipe) EQUIPE="${2:-}"; shift 2 ;;
    --prefixe) PREFIXE="${2:-}"; shift 2 ;;
    --app-group) GROUPE="${2:-}"; shift 2 ;;
    --trousseau) TROUSSEAU="${2:-}"; shift 2 ;;
    --remplacer) REMPLACER=1; shift ;;
    -h|--help) aide; exit 0 ;;
    *) mourir "argument inconnu : $1 (voir --help)" ;;
  esac
done

[ -f "$MODELE" ] || mourir "modèle introuvable : $MODELE"
[ -n "$EQUIPE" ] && [ -n "$PREFIXE" ] || mourir "il faut --equipe et --prefixe (voir --help)"
echo "$EQUIPE" | grep -Eq '^[A-Z0-9]{10}$' || mourir "Team ID invalide : « $EQUIPE » (10 caractères, lettres majuscules et chiffres)"
domaine='^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$'
echo "$PREFIXE" | grep -Eq "$domaine" || mourir "préfixe invalide : « $PREFIXE » (par exemple com.exemple.fitra : lettres, chiffres, tirets, au moins un point)"
case "$(echo "$PREFIXE" | tr 'A-Z' 'a-z')" in
  life.fitra|life.fitra.*) mourir "« $PREFIXE » est un identifiant de Fitra : choisis le tien (com.ton-nom.fitra)" ;;
esac
[ -n "$GROUPE" ] || GROUPE="group.$PREFIXE"
[ -n "$TROUSSEAU" ] || TROUSSEAU="$PREFIXE.partage"
case "$GROUPE" in group.*) ;; *) mourir "un App Group commence par « group. » : « $GROUPE »" ;; esac
echo "${GROUPE#group.}" | grep -Eq "$domaine" || mourir "App Group invalide : « $GROUPE »"
echo "$TROUSSEAU" | grep -Eq "$domaine" || mourir "groupe de trousseau invalide : « $TROUSSEAU »"
if [ -e "$SORTIE" ] && [ "$REMPLACER" != 1 ]; then mourir "$SORTIE existe déjà : ajoute --remplacer pour le réécrire"; fi

if git -C "$ICI" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  git -C "$ICI" check-ignore -q "$SORTIE" || mourir "$SORTIE n'est pas ignoré par Git : ajoute « Local.xcconfig » au .gitignore de ios/Developpeur"
fi

tmp="$SORTIE.tmp.$$"
sed -e "s/@EQUIPE@/$EQUIPE/" -e "s/@PREFIXE@/$PREFIXE/" -e "s/@APP_GROUP@/$GROUPE/" -e "s/@TROUSSEAU@/$TROUSSEAU/" "$MODELE" > "$tmp" || { rm -f "$tmp"; mourir "écriture impossible"; }
grep -q '@[A-Z_]*@' "$tmp" && { rm -f "$tmp"; mourir "le modèle a une clé que ce script ne connaît pas"; }
mv -f "$tmp" "$SORTIE"
echo "écrit : $SORTIE"
echo "  équipe $EQUIPE ; iPhone $PREFIXE ; montre $PREFIXE.watchkitapp ; complications $PREFIXE.watchkitapp.complications"
echo "  App Group $GROUPE ; trousseau $TROUSSEAU"
echo "Ensuite : ouvre ios/Fitra.xcodeproj, choisis le schéma « Fitra-Developpeur » et ton iPhone, puis Run."
