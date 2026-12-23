# Cadence — gestion des tâches d'équipe

Deux parties :

| Dossier | Rôle |
|---|---|
| `server/` | Le serveur « Tâches d'équipe » (Node + SQLite, Docker). Il garde les données, envoie les e-mails et sert aussi la version web d'origine. |
| `app/` | L'application Flutter multi-plateforme : Android, iOS, macOS, Windows, Linux et Web. Elle se connecte au serveur. |

L'application Flutter reprend tout ce que fait la version web : Ma journée, le tableau par statut (glisser-déposer), les projets et tâches quotidiennes, la charge de l'équipe, la fiche d'une tâche (statut, avancement, aide, pièces jointes, discussion, historique), les alertes et la gestion des membres par le responsable.

Elle ajoute :

- **Ajout rapide** en haut de « Ma journée » : `Vérifier le switch demain 2h !haute #alasora @rado`. Dates (`demain`, `vendredi`, `15/01`), durées (`2h`, `2h30`, `45min`, `1j`), priorité (`!urgente`, `!haute`, `!normale`, `!basse`), projet (`#` suivi du début du nom ou de l'un de ses mots) et, pour le responsable, membre (`@prénom`).
- **Gestes** sur « Ma journée » : glisser vers la droite pour terminer, vers la gauche pour reporter à demain.
- **Bande de couleur par priorité** : corail pour urgente, ambre pour haute, violet pour normale, gris pour basse.
- **Étapes (sous-tâches)** : l'avancement se calcule à partir des étapes cochées, et la tâche passe seule à « Terminée ».
- **Chronomètre du temps passé** : un seul à la fois par personne, avec un bandeau visible partout. On peut aussi ajouter du temps à la main. Le temps passé est comparé au temps prévu.
- **Photo** prise directement avec l'appareil (Android et iOS) et jointe à la tâche.
- **Rapport de la semaine** (Équipe > Rapport) : tâches terminées, temps passé, répartition **Run** (tâches ponctuelles et quotidiennes) et **Build** (tâches de projet), détail par membre et export CSV pour Excel.
- **Notifications push** sur Android et iOS (Firebase Cloud Messaging), en plus des alertes dans l'application et par e-mail.
- Sur grand écran, la fiche d'une tâche s'ouvre en **panneau latéral**, avec des onglets Étapes, Discussion, Fichiers, Temps et Historique.

La version web d'origine (dans `server/public`) continue de fonctionner, mais elle n'affiche ni les étapes, ni le chronomètre, ni le rapport.

## 1. Le serveur

L'installation est décrite dans [`server/README.md`](server/README.md). Par rapport à la version d'origine, deux ajouts permettent à l'application de s'y connecter :

- `/api/login` renvoie aussi un jeton, que l'application envoie dans l'en-tête `Authorization: Bearer …`. La version web continue d'utiliser le cookie.
- `CORS_ORIGINS` dans `.env` : les adresses autorisées pour l'application **Flutter Web** si elle est hébergée sur un autre domaine que le serveur. Inutile pour Android, iOS et le bureau.

En local, pour essayer :

```bash
cd server
ADMIN_EMAIL=chef@exemple.mg ADMIN_PASSWORD=motdepasse1 CORS_ORIGINS=http://localhost:5555 node server.js
```

Pour une démonstration avec une équipe et des tâches d'exemple, lancez un serveur **vide** avec `DATA_DIR=./demo-data ADMIN_NAME="Hery Rabe" ADMIN_EMAIL=chef@demo.mg ADMIN_PASSWORD=demo-cadence-1`, puis, dans un autre terminal, `node demo.js http://localhost:3000`. Les comptes créés sont listés en tête de `server/demo.js`. Ne le lancez jamais sur le serveur de production.

## 2. L'application

```bash
cd app
flutter pub get
flutter run -d macos                    # ou : chrome, windows, linux, un téléphone branché
flutter run -d chrome --web-port 5555   # version web (le port doit figurer dans CORS_ORIGINS)
```

Au premier lancement, saisissez l'adresse du serveur (par exemple `taches.exemple.mg`, ou `http://localhost:3000` en local), puis votre e-mail et votre mot de passe.

### Construire les versions à distribuer

```bash
flutter build apk --release        # Android (app/build/app/outputs/flutter-apk/)
flutter build ipa                  # iOS (compte Apple Developer requis)
flutter build macos --release      # macOS
flutter build windows --release    # Windows (à lancer sur un PC Windows)
flutter build linux --release      # Linux (à lancer sur Linux)
flutter build web --release        # Web (dossier app/build/web à héberger)
```

Sur iOS et macOS, les modules (Firebase, appareil photo, fichiers) passent par Swift Package Manager : CocoaPods n'est pas nécessaire, Xcode suffit. Les autorisations sont déjà déclarées : réseau, fichiers et Téléchargements sur macOS ; appareil photo et photos sur iOS ; notifications sur Android.

### Tests

```bash
cd app && flutter test
cd server && npm test
```

Ces tests tournent aussi automatiquement sur GitHub (Actions, workflow [`.github/workflows/tests.yml`](.github/workflows/tests.yml)) à chaque pull request vers `main` et après chaque fusion : `npm test` pour le serveur, puis `flutter analyze` et `flutter test` pour l'application.

## À savoir

- **Temps réel** : sur mobile et bureau, l'application reçoit les changements tout de suite (flux `/api/events`). Sur le web, elle se met à jour toutes les 15 secondes.
- **Connexion conservée** : le jeton de session est stocké sur l'appareil (préférences locales) pendant 30 jours. « Se déconnecter » l'efface.
- **Adresse HTTP** : en production, utilisez l'adresse HTTPS du serveur. Le `http://` n'est autorisé que dans les versions de développement (Android : `http://10.0.2.2:3000` depuis l'émulateur ; iOS : `http://localhost:3000` depuis le simulateur).

## Notifications push (facultatif)

Sans cette configuration, tout fonctionne, mais sans push. Il faut un projet Firebase (gratuit pour cet usage).

1. Dans la [console Firebase](https://console.firebase.google.com), créez un projet, puis ajoutez une application **Android** (nom de paquet `mg.igp.cadence`) et une application **iOS** (bundle `mg.igp.cadence`).
2. **Côté application** : copiez `app/firebase.example.json` en `app/firebase.json` et remplissez-le avec les valeurs de *Paramètres du projet > Vos applications*. Compilez ensuite avec `--dart-define-from-file=firebase.json`, par exemple `flutter build apk --release --dart-define-from-file=firebase.json`.
3. **Côté serveur** : dans *Paramètres du projet > Comptes de service*, générez une clé privée (fichier JSON). Copiez-la sur le serveur, montez-la dans le conteneur (par exemple `./fcm.json:/run/fcm.json:ro` dans `volumes`) et mettez `FCM_SERVICE_ACCOUNT=/run/fcm.json` dans `.env`.
4. **iOS uniquement** : dans Xcode (`app/ios/Runner.xcworkspace`), ajoutez les capacités *Push Notifications* et *Background Modes > Remote notifications*. Dans Firebase, ajoutez la clé APNs (`.p8`) de votre compte Apple Developer.

`firebase.json` et la clé du compte de service sont des secrets : ne les mettez pas dans git.
