# Installer Fitra sur ton iPhone et ta montre depuis le code

Ce guide explique comment compiler toi-même la variante Développeur de Fitra pour iPhone et Apple Watch, puis l'installer sur tes appareils avec Xcode et ton propre compte Apple.

## 1. À qui s'adresse ce guide

À toi si tu sais te servir d'un Mac, ouvrir le Terminal et taper une commande, et si tu veux compiler l'appli toi-même.

Tu n'as pas besoin de savoir programmer en Swift. Tu as besoin d'un peu de patience : la première installation prend du temps, surtout pour télécharger Xcode.

L'appli que tu compiles porte ton identifiant à toi. Elle s'installe à côté de toute autre appli Fitra, sans la remplacer.

## 2. Ce qu'il te faut

- **Un Mac avec une puce Apple** (M1 ou plus récent). Le projet n'est construit que sur ce type de Mac, et le pont réseau de Fitra n'a pas de version pour les Mac à processeur Intel.
- **Xcode 27.2 ou plus récent.** C'est la version avec laquelle le projet est construit. Il faut aussi un Xcode qui connaît la version d'iOS de ton iPhone et celle de watchOS de ta montre.
- **Un identifiant Apple.** Un compte gratuit suffit. Le programme payant d'Apple n'est pas obligatoire (voir la partie 8).
- **Un iPhone avec iOS 17 ou plus récent**, et son câble.
- **En option, une Apple Watch avec watchOS 10 ou plus récent**, jumelée à cet iPhone.
- **Homebrew et minisign**, pour vérifier le pont réseau (voir la partie 6).
- **Git**, pour récupérer le code. Il est installé avec les outils de Xcode.

## 3. Installer Xcode

1. Ouvre l'App Store sur ton Mac, cherche « Xcode » et installe-le. Le téléchargement est gros : compte plusieurs gigaoctets.
2. Ouvre Xcode une première fois. Accepte la licence et laisse-le installer ses composants. Choisis au moins la plateforme iOS, et watchOS si tu as une montre.
3. Ajoute ton identifiant Apple : menu **Xcode › Settings › Accounts**, bouton **+**, puis **Apple Account**.
4. Dans ce même écran, choisis ton compte puis **Manage Certificates**, et ajoute un certificat **Apple Development** avec le bouton **+**.
5. Note ton **Team ID** : 10 caractères, lettres majuscules et chiffres. Avec un compte gratuit, ton équipe s'appelle « Personal Team ».

## 4. Récupérer le code

Dans le Terminal :

```
git clone https://github.com/fitra-life/fitra-apple.git
cd fitra-apple
```

Toutes les commandes de ce guide se lancent depuis ce dossier `fitra-apple`.

## 5. Configurer ton équipe et ton préfixe

Ton appli a besoin de ton équipe et d'un identifiant qui t'appartient. La commande `ios/scripts/configurer.sh` les écrit dans le fichier `ios/Developpeur/Local.xcconfig`. Ce fichier reste chez toi : Git l'ignore, il ne part jamais dans le dépôt. Ne l'écris pas à la main.

Si tu ne connais pas ton Team ID, cette commande le lit dans tes certificats :

```
ios/scripts/configurer.sh --equipes
```

Puis lance la configuration, avec ton Team ID et ton préfixe :

```
ios/scripts/configurer.sh --equipe ABCDE12345 --prefixe com.exemple.fitra
```

- `--equipe` : ton Team ID.
- `--prefixe` : l'identifiant de ton appli iPhone, écrit comme un nom de domaine à l'envers, par exemple `com.ton-nom.fitra`. Il doit contenir au moins un point. Les identifiants qui commencent par `life.fitra` sont refusés : ce sont ceux de Fitra, et ton compte ne pourrait pas les enregistrer.

Deux options sont facultatives : `--app-group`, qui vaut `group.` suivi de ton préfixe par défaut, et `--trousseau`, qui vaut ton préfixe suivi de `.partage` par défaut. Pour réécrire un fichier déjà créé, ajoute `--remplacer`.

Le script refuse un Team ID mal formé, un préfixe invalide, et l'écrasement d'un fichier existant sans `--remplacer`.

Ce préfixe crée trois identifiants d'appli chez Apple : un pour l'iPhone, un pour la montre (ton préfixe suivi de `.watchkitapp`) et un pour les complications de la montre (ton préfixe suivi de `.watchkitapp.complications`). Avec un compte gratuit, tu as droit à 10 identifiants d'appli tous les 7 jours. Choisis donc ton préfixe une fois pour toutes, et évite d'en changer.

Si tu oublies cette étape, la compilation s'arrête sur ce message :

```
error: could not find included file 'Local.xcconfig' in search paths
```

## 6. Le pont réseau

Le pont réseau relie l'appli à ton ordinateur. C'est un module écrit en Go, `Fitramobile.xcframework`, d'environ 40 Mo. Il n'est pas dans le dépôt : la commande `ios/scripts/pont.sh` le télécharge, le vérifie, puis le pose dans `ios/Frameworks/`.

Installe d'abord minisign, l'outil qui vérifie la signature :

```
brew install minisign
```

Puis lance :

```
ios/scripts/pont.sh
```

Le script fait trois vérifications, dans cet ordre :

1. l'empreinte SHA256 de l'archive téléchargée correspond à la liste d'empreintes publiée avec elle ;
2. cette liste est signée avec la clé publique de Fitra, écrite dans `ios/scripts/pont.conf` ;
3. chaque fichier du pont a l'empreinte écrite dans `ios/Frameworks/SHA256SUMS`, et il n'y a aucun fichier en plus.

Si une seule vérification échoue, le script ne pose rien. Il ne saute jamais une vérification : sans minisign, il refuse de continuer.

Autres commandes utiles :

- `ios/scripts/pont.sh verifier` revérifie le pont déjà posé.
- `ios/scripts/pont.sh recette` explique comment reconstruire le pont toi-même depuis sa source Go, avec gomobile.
- `ios/scripts/pont.sh empreintes` écrit les empreintes de ton propre pont, si tu l'as reconstruit.

## 7. Compiler et installer

### 7.1 Activer le mode développeur

iOS et watchOS refusent les applis installées depuis Xcode tant que le mode développeur est coupé.

1. Branche ton iPhone à ton Mac avec le câble, déverrouille-le et touche **Se fier** si l'iPhone le demande.
2. Sur l'iPhone, ouvre **Réglages › Confidentialité et sécurité › Mode développeur** et active-le. Cet interrupteur n'apparaît qu'une fois l'iPhone jumelé à un Mac.
3. Touche **Redémarrer**. Après le redémarrage, glisse vers le haut, touche **Activer** et tape ton code.
4. Sur la montre, fais la même chose : **Réglages › Confidentialité et sécurité › Mode développeur**, puis redémarre et touche **Activer**. Si la montre demande de faire confiance au Mac, touche **Se fier** et tape ton code.

### 7.2 Installer sur l'iPhone

1. Ouvre le projet :

   ```
   open ios/Fitra.xcodeproj
   ```

2. En haut de la fenêtre de Xcode, choisis le schéma **Fitra-Developpeur**. Il utilise la configuration « Developpeur ».
3. À côté, choisis ton iPhone comme destination.
4. Lance avec **Product › Run**, ou ⌘R.

Ne prends pas les schémas **Fitra** et **FitraWatch** : ils servent à l'App Store et ne se signent pas avec ton compte.

Si Xcode affiche « Failed to register bundle identifier », ton préfixe est déjà pris chez Apple. Choisis-en un autre, relance `ios/scripts/configurer.sh` avec `--remplacer`, puis recompile.

### 7.3 Faire confiance à ton compte

Au premier lancement avec un compte gratuit, l'iPhone peut refuser d'ouvrir l'appli. Va dans **Réglages › Général › VPN et gestion de l'appareil**, touche la ligne **Apple Development** suivie de ton identifiant Apple, puis **Faire confiance**. Fais la même chose sur la montre si elle le demande.

Fitra te demande l'accès à l'appareil photo seulement au moment où tu t'en sers, par exemple pour scanner un code QR ou prendre une photo. iOS te demande l'accès au réseau local la première fois que Fitra se relie à ton ordinateur. Si tu le refuses, la liaison marche quand même, mais elle passe par des relais, donc plus lentement.

### 7.4 Installer sur la montre

L'appli de la montre est incluse dans l'appli de l'iPhone. Avec la montre jumelée, déverrouillée et près de l'iPhone :

- soit elle s'installe toute seule après l'iPhone, si l'installation automatique est activée dans l'appli **Watch** de l'iPhone ;
- soit tu l'installes depuis l'appli **Watch** de l'iPhone : cherche Fitra dans la liste et touche **Installer** ;
- soit tu la lances directement depuis Xcode : schéma **FitraWatch-Developpeur**, ta montre comme destination, puis **Product › Run**.

## 8. Combien de temps l'appli marche

**Avec un compte gratuit**, l'appli marche 7 jours. Ensuite, elle ne s'ouvre plus : rebranche ton iPhone, ouvre le projet et relance **Product › Run**. Xcode recompile et réinstalle l'appli pour 7 nouveaux jours. Fais de même pour la montre si besoin.

Le compte gratuit a d'autres limites, fixées par Apple :

- 3 appareils au plus (l'iPhone et la montre en font 2) ;
- 3 applis au plus par appareil, installées de cette façon ;
- 10 identifiants d'appli tous les 7 jours (la variante en utilise 3).

La variante se signe avec un compte gratuit : elle ne demande aucune capacité réservée au programme payant.

**Avec le programme payant d'Apple** (Apple Developer Program), l'appli marche environ un an avant de devoir être réinstallée. Apple annonce ce programme à 99 USD par an, et affiche le prix dans ta monnaie pendant l'inscription. En Suisse, il est affiché à 109 CHF par an, prix final. Le prix peut changer : celui qui compte est celui qu'Apple t'affiche quand tu t'inscris.

## 9. Ce qu'iOS interdit à toutes les applis

Compiler l'appli toi-même ne lui donne pas plus de droits qu'iOS n'en donne à n'importe quelle appli. Ces interdits valent pour toutes :

- lire tes SMS, tes iMessage ou ton journal d'appels ;
- écouter ou enregistrer un appel téléphonique ;
- lire l'écran ou les notifications des autres applis, ou agir à ta place dans une autre appli ;
- tourner sans fin en arrière-plan : quand Fitra passe en arrière-plan, iOS la suspend. La liaison avec ton ordinateur se ferme alors, et Fitra ne parle pas écran éteint ;
- s'installer autrement que par Xcode, TestFlight ou une boutique d'applis, ou sous le compte d'une autre personne.

## 10. La limite connue

Cette variante n'a jamais été lancée sur un vrai iPhone ni sur une vraie Apple Watch : elle a seulement été construite et testée sur Mac. La signature par la Secure Enclave, Face ID et le cookie du verrou du cockpit sont donc plausibles mais pas prouvés. Si l'un d'eux échoue chez toi, dis-le-nous.

Pour nous le dire, suis la partie 12.

## 11. Désinstaller

1. Sur l'iPhone, garde le doigt sur l'icône de Fitra, puis touche **Supprimer l'app**.
2. Sur la montre, si l'appli reste, ouvre la liste des applis, garde le doigt sur Fitra, puis supprime-la. Tu peux aussi le faire depuis l'appli **Watch** de l'iPhone.
3. Si tu n'en as plus besoin, coupe le mode développeur : **Réglages › Confidentialité et sécurité › Mode développeur**, puis redémarre. Sans lui, Xcode ne peut plus installer d'appli sur l'appareil.
4. Sur ton Mac, efface le dossier `fitra-apple`. Ton fichier `Local.xcconfig` part avec lui.

Avec un compte gratuit, les identifiants d'appli créés par ton préfixe expirent seuls après 7 jours.

## 12. Où trouver de l'aide

- Pour un problème avec Fitra, ou pour nous dire ce qui marche ou non sur ton appareil : ouvre un ticket dans l'onglet **Issues** du dépôt, sur https://github.com/fitra-life/fitra-apple
- Dans ton ticket, donne tes versions d'iOS et de watchOS, ta version de Xcode, et le message d'erreur complet.
- N'écris jamais ton Team ID ni le contenu de ton fichier `Local.xcconfig` dans un ticket public.
- Pour le mode développeur et les comptes Apple, la documentation d'Apple : https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device
