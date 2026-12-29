# Cadence — gestion des tâches d'équipe

Deux parties :

| Dossier | Rôle |
|---|---|
| `server/` | Le serveur « Tâches d'équipe » (Node + SQLite, Docker). Il garde les données, envoie les e-mails et sert aussi la version web d'origine. |
| `app/` | L'application Flutter multi-plateforme : Android, iOS, macOS, Windows, Linux et Web. Elle se connecte au serveur. |

L'application Flutter reprend tout ce que fait la version web : Ma journée, le tableau par statut (glisser-déposer), les projets et tâches quotidiennes, la charge de l'équipe, la fiche d'une tâche (statut, avancement, aide, pièces jointes, discussion, historique), les alertes et la gestion des membres par le responsable.

Elle ajoute :

- **Accueil (tableau de bord)** : le premier écran montre l'essentiel d'un coup d'œil, en grandes tuiles. Les chiffres viennent des données déjà chargées et se mettent à jour en même temps que le reste.
  - En haut, sur un bandeau prune qui prolonge la barre : bonjour, la charge du jour, une demande d'aide qui vous attend et la personne de garde.
  - Quatre chiffres clés : à faire aujourd'hui, en retard (la tuile passe en corail s'il y en a), en cours (et bloquées), terminées sur 7 jours avec la tendance par rapport à la semaine d'avant.
  - En dessous : l'activité des 14 derniers jours, la charge restante de chaque membre (en corail au-delà de 8 h, avec l'alerte « trop de tâches en cours »), la part Run / Build des tâches terminées sur 7 jours, les tâches ouvertes par priorité, l'avancement des projets et le guichet.
  - Chaque tuile ouvre l'écran qui la détaille : Ma journée, le tableau (filtré sur un membre ou un projet), Équipe, le rapport ou le guichet.
  - Une colonne sur téléphone, deux sur tablette, trois sur grand écran. Sur téléphone, la barre du bas garde cinq onglets (Accueil, Journée, Tableau, Guichet, Équipe) ; les projets s'ouvrent depuis l'accueil ou Équipe › Projets et routines.
- **Design plat** : aplats de couleur, aucune ombre ni dégradé, mêmes coins (14 px pour les tuiles, 10 px pour les boutons et les champs) et mêmes espacements partout. Chaque membre a sa couleur de pastille. Le contraste du texte est d'au moins 4,5:1 en mode clair comme en mode sombre, vérifié par `app/test/theme_test.dart`. Toutes les pages suivent ce style : fiche d'une tâche, tableau, guichet, équipe, rapport, astreinte, supervision, parc, formulaires et fenêtres. Les encadrés (conseil, solution, code à copier) sont des aplats sans contour, et les titres sont alignés à gauche partout.

- **Ajout rapide** en haut de « Ma journée » : `Vérifier le switch demain 2h !haute #alasora @rado`. Dates (`demain`, `vendredi`, `15/01`), durées (`2h`, `2h30`, `45min`, `1j`), priorité (`!urgente`, `!haute`, `!normale`, `!basse`), projet (`#` suivi du début du nom ou de l'un de ses mots) et, pour le responsable, membre (`@prénom`).
- **Gestes** sur « Ma journée » : glisser vers la droite pour terminer, vers la gauche pour reporter à demain.
- **Bande de couleur par priorité** : corail pour urgente, ambre pour haute, violet pour normale, gris pour basse.
- **Étapes (sous-tâches)** : l'avancement se calcule à partir des étapes cochées, et la tâche passe seule à « Terminée ».
- **Chronomètre du temps passé** : un seul à la fois par personne, avec un bandeau visible partout. On peut aussi ajouter du temps à la main. Le temps passé est comparé au temps prévu.
- **Photo** prise directement avec l'appareil (Android et iOS) et jointe à la tâche.
- **Rapport de la semaine** (Équipe > Rapport) : tâches terminées, temps passé, répartition **Run** (tâches ponctuelles et quotidiennes) et **Build** (tâches de projet), détail par membre et export CSV pour Excel.
- **Objectif Build** : garder au moins 30 % du temps pour les projets, pour que le Run ne prenne pas toute la semaine.
  - Le rapport marque l'objectif sur la barre Run / Build et dit s'il est atteint.
  - Sinon, il dit combien de temps il aurait fallu de plus sur les projets.
  - La part Build de chaque membre est indiquée, et l'export Excel reprend l'objectif.
  - Réglage : `OBJECTIF_BUILD` dans `server/.env` (30 par défaut, `0` pour ne pas avoir d'objectif).
- **Notifications push** sur Android et iOS (Firebase Cloud Messaging), en plus des alertes dans l'application et par e-mail.
- Sur grand écran, la fiche d'une tâche s'ouvre en **panneau latéral**, avec des onglets Étapes, Discussion, Fichiers, Temps et Historique.
- **Guichet des demandes** : une page publique où les collègues signalent un problème sans compte, et suivent qui s'en occupe et quand (voir plus bas).
- **Modèles de procédures** : une tâche type avec ses étapes déjà prêtes, créée en un clic (voir plus bas).
- **Parc informatique** : postes, imprimantes, caisses, switchs et onduleurs, avec l'historique des pannes de chaque matériel et une alerte avant la fin des garanties (voir plus bas).

Aperçu de l'accueil, sur grand écran et sur téléphone :

| Grand écran | Téléphone | Mode sombre |
|---|---|---|
| ![Accueil sur grand écran](docs/captures/accueil-ordinateur.jpg) | ![Accueil sur téléphone](docs/captures/accueil-telephone.jpg) | ![Accueil en mode sombre](docs/captures/accueil-telephone-sombre.jpg) |

Et les autres pages, dans le même design plat :

| Fiche d'une tâche | Équipe | Rapport (sombre) | Astreinte (sombre) |
|---|---|---|---|
| ![Fiche d'une tâche](docs/captures/fiche-tache-ordinateur.jpg) | ![Équipe](docs/captures/equipe-ordinateur.jpg) | ![Rapport de la semaine en mode sombre](docs/captures/rapport-ordinateur-sombre.jpg) | ![Astreinte en mode sombre](docs/captures/astreinte-ordinateur-sombre.jpg) |

La version web d'origine (dans `server/public`) continue de fonctionner, mais elle n'affiche ni les étapes, ni le chronomètre, ni le rapport. Elle n'affiche pas non plus l'onglet Guichet, ni les modèles, ni le parc. La page `/guichet` des demandeurs, elle, est servie par le serveur.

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

### Depuis VS Code

Ouvrez le dossier du dépôt dans VS Code, avec les extensions Dart et Flutter. En bas à droite, choisissez l'appareil : « Start iOS Simulator », un émulateur Android, Chrome ou macOS. Appuyez ensuite sur F5 : la configuration « Cadence (app) » ([`.vscode/launch.json`](.vscode/launch.json)) lance l'application du dossier `app`. Un fichier enregistré pendant que l'application tourne s'applique tout de suite, sans la relancer. Le simulateur iOS et l'émulateur Android atteignent le serveur local différemment :
- le simulateur iOS voit le Mac en `http://localhost:3000` ;
- l'émulateur Android le voit en `http://10.0.2.2:3000`.

Pour comparer le rendu iOS et Android côte à côte, ouvrez un simulateur iPhone et un émulateur Android (un seul de chaque), par exemple :

```bash
open -a Simulator
flutter emulators --launch Pixel_10_Pro_XL   # « flutter emulators » liste les émulateurs installés
```

Dans l'onglet Exécuter et déboguer (⇧⌘D), choisissez ensuite « Cadence (iPhone + Android) » et appuyez sur F5. L'application se lance sur les deux appareils. Un fichier enregistré met à jour les deux, et le bouton Arrêter les arrête ensemble. Pour un seul appareil, il y a aussi « Cadence (iPhone) » et « Cadence (Android) ».

Si VS Code ne propose aucun appareil alors qu'un simulateur est ouvert, rechargez la fenêtre : ⇧⌘P, puis « Developer: Reload Window ». La toute première compilation Android télécharge le NDK et peut prendre une demi-heure. Les suivantes ne prennent qu'une à deux minutes.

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

## Limite de tâches en cours

Finir avant de commencer : une personne qui mène trois tâches à la fois les termine toutes plus tard. Cadence prévient au-delà de 3 tâches « En cours » par personne, sans rien bloquer.

- **Sur le tableau**, une alerte « Trop de tâches en cours » nomme les personnes au-dessus de la limite, avec leur nombre de tâches. Toucher un nom affiche ses tâches : on voit ce qui peut être terminé, ou remis « À faire ».
- **En commençant une tâche de trop**, un message le dit tout de suite. Une tâche commence quand on la déplace sur « En cours », qu'on lance son chronomètre, qu'on coche une de ses étapes ou qu'on règle son avancement. Si le responsable confie une tâche en cours à quelqu'un, c'est la charge de la personne qui la reçoit qui compte.
- **Réglage** : `LIMITE_EN_COURS` dans `server/.env` (3 par défaut, `0` pour ne pas avoir de limite).

## Étiquettes et « bloquée par… »

- **Étiquettes** : Réseau, ERP, Support, Matériel, Sécurité… On les choisit en créant une tâche, ou plus tard sur sa fiche (« Ajouter une étiquette »).
  - On peut aussi en créer de nouvelles, jusqu'à 6 par tâche.
  - L'orthographe déjà utilisée est reprise : `réseau` devient « Réseau ». On a donc une seule étiquette par sujet.
  - Sur le tableau, chaque étiquette se voit sur la carte (`#Réseau`). Le filtre « Étiquette » n'affiche que ces tâches, et la recherche trouve aussi les étiquettes.
- **Une tâche qui en attend une autre** : sur la fiche, « Attendre une tâche » relie par exemple « Installer le switch » à « Commander le switch ».
  - **Sur les fiches** : la première montre « Attend : … », avec qui s'en occupe. La seconde montre « Bloque : … ». Toucher une tâche l'ouvre.
  - **Sur le tableau**, la carte indique « Attend une tâche » tant que l'autre n'est pas terminée.
  - **Alertes** : la personne qui s'occupe de la tâche attendue est prévenue. Quand toutes les tâches attendues sont terminées, la personne assignée reçoit « … est terminée : … peut commencer ».
  - **Rien n'est bloqué** : on peut commencer quand même, et l'application rappelle ce que la tâche attend encore.
  - Une boucle est refusée : si A attend B, B ne peut pas attendre A. Supprimer une tâche retire aussi ses liens.

## Tâches répétées et rappel la veille

- **Répéter une tâche** : dans « Nouvelle tâche », choisissez « Répétée », puis :
  - **Chaque semaine** : les jours choisis, par exemple du lundi au vendredi pour le contrôle des sauvegardes de la nuit.
  - **Chaque mois** : le même jour, par exemple le 5 pour le test de restauration ou la vérification des licences. Le 29, le 30 ou le 31 devient le dernier jour d'un mois plus court.
- La tâche se recrée toute seule, une fois par jour prévu. Après la création, l'application dit quand arrive la première. Projets › Tâches répétées montre quand chacune revient ; l'auteur ou le responsable peut l'arrêter. Une tâche du mois porte l'étiquette « Mensuelle ».
- **Rappel la veille de l'échéance** : la personne assignée reçoit « Rappel : « … » est à faire pour demain » (application, push et e-mail).
  - Il part pendant les heures de bureau du dernier jour de bureau avant l'échéance : la veille, ou le vendredi pour une tâche à rendre le lundi. Les jours de bureau sont ceux de l'astreinte (`BUREAU_JOURS`, sinon ceux du guichet).
  - Un seul rappel par échéance, et un seul message quand plusieurs tâches tombent le même jour. Changer l'échéance permet un nouveau rappel.
  - Pas de rappel pour une tâche déjà terminée, ni pour une tâche créée le jour même : on vient d'en parler.
  - `RAPPEL_VEILLE=0` arrête les rappels.

## Mentions @Prénom

Dans la discussion d'une tâche, `@Lova` prévient Lova, même si elle ne suit pas encore la tâche.

- **Pour mentionner** : tapez `@`, ou touchez le bouton @ à côté du champ (pratique sur téléphone), puis choisissez la personne dans les suggestions. Le prénom suffit. Si deux membres ont le même prénom, l'application écrit le nom complet (`@Hery Rabe`).
- **La personne mentionnée** reçoit sa propre alerte, « Hery vous mentionne dans … », dans l'application, en notification push et par e-mail. Ensuite, elle suit la discussion comme si elle y avait écrit.
- **Dans les messages**, les mentions sont en couleur, et celles qui vous visent ressortent davantage. Après l'envoi, l'application dit qui recevra une alerte.
- Ni les majuscules ni les accents ne comptent (`@eric` vise Éric). Une adresse e-mail (`lova@exemple.mg`) n'est pas une mention, et un membre désactivé n'est pas prévenu.

## Point du matin

Un point de 10 minutes chaque matin, debout devant le tableau : chacun dit ce qu'il a fait, ce qu'il fait aujourd'hui et ce qui le bloque. Équipe › Point du matin affiche le résumé à lire ensemble.

- **Pour chaque membre**, trois parties :
  - **Hier** : les tâches terminées, et le temps passé. Le lundi, c'est « Depuis vendredi » : la partie couvre depuis le dernier jour de bureau.
  - **Aujourd'hui** : les tâches en cours, puis celles à faire pour aujourd'hui ou en retard.
  - **Ce qui bloque** : les tâches bloquées, et les demandes d'aide encore ouvertes (« aide demandée à Lova »).
- **Les demandes du guichet à trier** sont rappelées en haut : le point est le bon moment pour les répartir.
- Toucher une tâche ouvre sa fiche. Les jours de bureau sont ceux de l'astreinte (`BUREAU_JOURS`, sinon ceux du guichet).

## Guichet des demandes

Les collègues hors de l'équipe IT ouvrent `https://<votre serveur>/guichet` (le lien se copie depuis l'onglet **Guichet** de l'application). Ils n'ont pas de compte.

**Côté demandeur** :

1. Ils choisissent une catégorie (imprimante, réseau, logiciel, compte et mot de passe…), décrivent le problème et indiquent l'urgence. Ils peuvent joindre une capture : elle se colle directement (Ctrl+V) ou se glisse dans la zone. Ils donnent aussi leur nom et leur e-mail.
2. Dans **Mes demandes**, ils voient :
   - l'étape de leur demande (Reçue, Prise en charge, En cours, Réglée) ;
   - **qui s'en occupe** ;
   - **combien de demandes cette personne doit régler avant la leur** ;
   - l'**heure prévue**.
   La page se met à jour toute seule.
3. Quand la tâche passe à « Terminée », ils reçoivent un **accusé de règlement** par e-mail et sur la page. Ils répondent alors à deux questions : « Le problème est-il résolu ? » et une note de 😞 à 😄, avec un commentaire.
   - Si ce n'est pas résolu, le commentaire est obligatoire. La demande est **rouverte** : elle repasse « À faire » chez le même technicien, et celui-ci est prévenu.

Les demandes sont retrouvées sur le même appareil sans compte. Sur un autre appareil, deux moyens :
- le lien de suivi reçu par e-mail ;
- « Vous ne retrouvez pas une demande ? », qui envoie un lien par e-mail.

**Côté équipe**, dans l'onglet **Guichet** de l'application :

- **À trier** : les nouvelles demandes.
  - Le responsable peut « Attribuer… » à un technicien : il voit la taille de sa file, puis règle la priorité et la durée.
  - Chacun peut aussi « Je m'en occupe ».
  - Le responsable peut « Clore sans suite », avec un mot au demandeur.
  - Une demande attribuée devient une tâche normale (étapes, chronomètre, discussion). Le badge « Guichet » sur la tâche y renvoie.
- **Files d'attente** : pour chaque technicien, ses demandes dans l'ordre où il les traitera, avec l'heure prévue de chacune.
- **Avis des demandeurs** : la satisfaction moyenne et les derniers commentaires. Le rapport de la semaine reprend ces chiffres, aussi dans l'export CSV.

**Comment l'heure prévue est calculée** :

- La file d'un technicien est rangée ainsi :
  - d'abord les tâches « En cours » ;
  - puis celles « À faire », de la plus urgente à la moins urgente, puis de la plus ancienne à la plus récente ;
  - « Bloquée » en dernier.
- Chaque tâche compte pour sa durée prévue, moins l'avancement déjà fait.
- Le calcul suit les heures d'ouverture (`GUICHET_HEURES`, `GUICHET_JOURS`). Une demande arrivée la nuit est donc prévue le matin.
- Si un technicien fixe lui-même un rendez-vous (« Fixer l’heure d’intervention » dans la fiche de la tâche), c'est cette heure qui est affichée.

**Délais de traitement (SLA)** :

Chaque demande a deux délais, selon sa priorité : un pour être **prise en charge**, un pour être **réglée**. Ils sont comptés en heures ouvrées depuis l'arrivée de la demande.

| Priorité | Prise en charge | Réglée |
|---|---|---|
| Urgente | 1 h | 4 h |
| Haute | 4 h | 1 jour |
| Normale | 1 jour | 3 jours |
| Basse | 2 jours | 5 jours |

- La priorité est celle de la tâche. Tant que la demande n'est pas attribuée, c'est l'urgence choisie par le demandeur.
- Dans l'onglet **Guichet**, un badge montre l'échéance (« À prendre avant 10 h », « À régler avant 14 h »). Il passe en ambre quand il reste moins d'un quart du délai, et en corail avec « Délai dépassé » ensuite. À côté du titre de chaque section, l'onglet compte les demandes en retard.
- **« Prévue hors délai »** signale une demande que la file d'attente de son technicien ne lui permettra pas de régler à temps. Il faut la confier à quelqu'un d'autre ou l'avancer.
- Sur le tableau et dans « Ma journée », la tâche porte le badge quand le délai presse ou qu'il est dépassé. Sa fiche donne les deux échéances et dit si elles sont tenues.
- **Alertes** : quand un délai est dépassé, le responsable reçoit une notification (dans l'app, par e-mail et en push). Pour la résolution, le technicien la reçoit aussi. Chaque alerte n'est envoyée qu'une fois.
- Le **rapport de la semaine** donne le pourcentage de demandes prises en charge à temps et réglées à temps. L'export CSV le reprend.
- Une demande rouverte garde ses délais d'origine : elle compte en retard si le problème n'a pas été réglé à temps.
- Les jours fériés ne sont pas connus : seuls `GUICHET_JOURS` et `GUICHET_HEURES` comptent.

**Réglages** dans `server/.env` (voir `server/.env.example`) :

| Variable | Rôle |
|---|---|
| `GUICHET_NOM` | Nom affiché en haut de la page (par défaut « Service informatique ») |
| `GUICHET_HEURES` | Heures d'ouverture, par défaut `08:00-12:00,13:00-17:00` |
| `GUICHET_JOURS` | Jours ouvrés, par défaut `12345` (lundi à vendredi ; 0 = dimanche) |
| `GUICHET_DOMAINES` | Domaines d'e-mail acceptés, par exemple `exemple.mg`. Vide = tous |
| `GUICHET_DELAIS` | Délais par priorité, de l'urgente à la basse, au format `prise en charge/résolution` : par défaut `1h/4h,4h/1j,1j/3j,2j/5j`. Unités : `min`, `h`, `j` (une journée de travail) |
| `APP_URL` | Adresse publique, utilisée dans les liens de suivi envoyés par e-mail |

**Limites et protections** :

- au plus 5 fichiers de 10 Mo par demande, et seulement des formats courants (images, PDF, texte et fichiers journaux) ;
- un nombre limité de demandes par adresse et par heure ;
- un champ piège contre les robots ;
- les e-mails partent seulement si le SMTP est configuré. Sans SMTP, le suivi fonctionne quand même sur l'appareil du demandeur.

**Sur téléphone**, la barre du bas a cinq onglets : Journée, Tableau, Guichet, Projets, Équipe. « Mon compte » s'ouvre depuis l'avatar en haut à droite.

## Modèles de procédures

Pour les travaux qui reviennent (arrivée d'un employé, installation d'une caisse…), un modèle crée la tâche avec toutes ses étapes en un clic. Personne n'oublie une étape, et la façon de faire ne dépend plus d'une seule personne.

- **Où** : Projets > Modèles de procédures. Au début, un bouton propose quatre modèles prêts à adapter :
  - « Arrivée d'un employé » : compte et e-mail, poste, accès Odoo, dossiers partagés, matériel, explications ;
  - « Départ d'un employé » : désactiver les comptes, transférer les e-mails, changer les mots de passe partagés, récupérer le matériel ;
  - « Installation d'une caisse » : matériel, point de vente Odoo, tests d'impression et de tiroir, vente de test, formation ;
  - « Contrôle des sauvegardes » : sauvegarde de la nuit, restauration d'un fichier au hasard, copie hors site.
- **Utiliser** : depuis la liste (« Utiliser »), ou dans « Nouvelle tâche » avec le champ « Partir d'un modèle ». Le modèle remplit le titre, la description, la priorité, la durée et les étapes. On peut retirer une étape avant de créer la tâche. L'historique de la tâche indique le modèle utilisé.
- **Créer un modèle** : « Nouveau modèle » (une étape par ligne), ou depuis une tâche déjà bien faite, avec le bouton « Enregistrer comme modèle » de sa fiche.
- **Droits** : chaque membre peut créer un modèle. Seuls son auteur et le responsable peuvent le modifier ou le supprimer. Supprimer un modèle ne touche pas aux tâches déjà créées.
- Les étapes ne s'appliquent pas aux tâches répétées.

## Parc informatique

L'inventaire du matériel de l'équipe : où il est, qui s'en sert, son numéro de série et sa fin de garantie. Chaque tâche peut être rattachée à un matériel, ce qui donne l'historique de ses pannes.

- **Où** : l'onglet « Parc » sur grand écran. Sur téléphone : Équipe › Parc informatique.
- **Pour chaque matériel** : numéro d'inventaire (unique), type, modèle, n° de série, utilisateur, lieu, état, date d'achat, fin de garantie et notes. Il y a dix types : poste fixe, portable, écran, imprimante, caisse, réseau, onduleur, serveur, téléphone, autre. L'état est « En service », « En stock », « En réparation » ou « Retiré ».
- **La liste** : une recherche (numéro, modèle, utilisateur, lieu, n° de série) et un filtre par type. Le filtre « Garantie à surveiller » montre les garanties finies ou qui finissent dans les 30 jours. Le matériel retiré est caché, et le filtre « Retirés » permet de le retrouver.
- **Badges** :
  - en ambre : « En réparation », « Garantie jusqu'au… » (dans les 30 jours) ;
  - en corail : « Garantie finie » ;
  - en gris : « En stock » ;
  - en violet : le nombre d'interventions en cours.
- **La fiche d'un matériel** montre ses interventions (les tâches rattachées). Le bouton « Nouvelle intervention » crée une tâche déjà rattachée au matériel.
- **Sur une tâche** :
  - le champ « Matériel concerné » de « Nouvelle tâche » ;
  - le bouton « Rattacher un matériel » de sa fiche.
  
  Pour une demande du guichet, le matériel du demandeur est proposé en premier, d'après le nom de l'utilisateur. L'historique de la tâche garde la trace du matériel rattaché ou retiré.
- **Alerte de garantie** : le responsable reçoit une alerte dans l'application, par e-mail et en push, 30 jours avant la fin d'une garantie. Il n'y a qu'une alerte par garantie, et les garanties qui finissent en même temps sont regroupées dans une seule alerte. Rien n'est envoyé pour le matériel retiré ou déjà hors garantie. Si on change la date de garantie, l'alerte pourra repartir.
- **Excel** : le menu ⋮ propose deux actions.
  - **« Exporter pour Excel »** crée un fichier CSV (séparateur « ; », dates JJ/MM/AAAA).
  - **« Importer un fichier CSV »** ajoute le matériel nouveau et met à jour le matériel existant, en le reconnaissant à son numéro.
  
  Le fichier exporté peut être modifié puis réimporté. Un fichier Excel déjà tenu à la main fonctionne aussi, si ses colonnes ont des noms proches. La colonne « Numéro » (ou « N° inventaire ») est obligatoire. Ces colonnes sont reconnues :
  - Type, Modèle ou Désignation ;
  - N° de série ;
  - Utilisateur ;
  - Lieu ou Emplacement ;
  - État ;
  - Achat ;
  - Fin de garantie ;
  - Notes.
  
  Les types et les états écrits librement sont compris (« PC fixe », « Switch », « En panne »…). Les lignes refusées sont listées avec leur raison. Une colonne absente du fichier ne change rien au matériel déjà enregistré. Un import compte 1 500 lignes environ au plus.
- **Droits** : chaque membre ajoute et modifie le matériel. Seul le responsable peut le supprimer, et les tâches rattachées restent alors, sans matériel. Pour garder l'historique d'un matériel, mieux vaut le marquer « Retiré ».

## Base de connaissances

Quand une tâche est terminée, on note en une ligne comment on l'a résolue. La prochaine fois que la même panne revient (« licence Odoo bloquée », « bourrage imprimante »…), la solution est déjà là.

- **Noter la solution** : sur la fiche d'une tâche terminée, la question « Comment l'avez-vous résolue ? » apparaît sous le statut. On peut aussi cocher la tâche dans une liste : le message « Tâche terminée » propose alors « Noter la solution ». C'est facultatif. Rien n'est demandé pour les tâches qui se répètent.
- **Qui** : la personne assignée, ses aides et le responsable notent, modifient ou retirent la solution. L'historique de la tâche en garde la trace.
- **Déjà résolu** : sur une tâche en cours, l'application montre jusqu'à trois solutions de problèmes proches, juste sous la description. Il faut au moins deux mots du titre en commun (un seul si le titre n'a qu'un mot utile). Le même matériel du parc compte pour un mot. Les petits mots (« le », « sur », « de »…), les accents et les pluriels ne comptent pas.
- **Rechercher** : Équipe › Base de connaissances. La recherche porte sur le titre, la solution, la description et le matériel (numéro et modèle). Chaque mot cherché doit s'y trouver, même tapé à moitié : « licen odoo » trouve « Licence Odoo refusée sur la caisse 1 ». Sans recherche, les 30 solutions les plus récentes s'affichent. Toucher une solution ouvre sa tâche.

## Supervision

Une alerte d'un outil de supervision, ou un e-mail d'échec de sauvegarde, crée toute seule une tâche urgente. Personne n'a besoin de la saisir, et la personne choisie est prévenue (cloche, push, e-mail).

- **Où** : Équipe › Supervision, pour le responsable seulement. « Brancher un outil » crée une **adresse secrète** à coller dans l'outil. On choisit aussi qui reçoit les tâches : une personne de l'équipe, ou le responsable.
- **Une nouvelle alerte** crée une tâche :
  - échéance aujourd'hui, 30 min prévues, badge « Supervision » ;
  - la priorité suit la gravité donnée par l'outil : urgente par défaut, haute pour un avertissement (« warning », « average »), normale pour une information ;
  - la description contient le message de l'outil, et l'historique note que la supervision a créé la tâche.
- **La même alerte qui revient** pendant que la tâche est ouverte ne crée pas de deuxième tâche. L'historique compte les répétitions.
- **Rétabli** : quand l'outil annonce que c'est rétabli, la personne est prévenue et le badge devient « Rétabli ». La tâche reste à terminer : c'est le moment de noter la cause dans la base de connaissances. Si l'alerte revient avant, elle reprend la même tâche.
- **Après la tâche terminée**, une nouvelle panne ouvre une nouvelle tâche.
- **La nuit et le week-end**, avec une astreinte, une alerte urgente va à la personne de garde (voir [Astreinte](#astreinte)).
- **Garde-fou** : 20 nouvelles tâches par heure et par source au plus. Au-delà, l'alerte est notée sur la source, sans tâche.
- **Messages d'essai** : le bouton « Tester » des outils ne crée rien. La source affiche « Message de test reçu ».
- **Sécurité** : l'adresse sert de mot de passe. « Changer l'adresse » en crée une nouvelle et l'ancienne cesse de marcher. « Mettre en pause » refuse les alertes sans supprimer la source.

### Brancher chaque outil

- **Uptime Kuma** : Paramètres › Notifications › Configurer une notification. Type « Webhook », URL : l'adresse de la source, corps « application/json ». Cochez « Appliquer sur toutes les sondes existantes ». Une sonde en panne crée une tâche, et la même sonde de nouveau joignable la marque « Rétabli ».
- **Grafana** : Alertes › Points de contact › Ajouter, intégration « Webhook », URL : l'adresse de la source. **Prometheus Alertmanager** : un `receiver` avec `webhook_configs: [{ url: '<adresse>' }]`. Chaque alerte du message devient une tâche, et l'étiquette `severity` donne la priorité.
- **Zabbix** : Alertes › Types de média › Créer un type de média « Webhook ».
  - Paramètres : `url` = l'adresse de la source, `event_id` = `{EVENT.ID}`, `status` = `{EVENT.STATUS}`, `severity` = `{EVENT.SEVERITY}`, `host` = `{HOST.NAME}`, `subject` = `{ALERT.SUBJECT}`, `message` = `{ALERT.MESSAGE}`.
  - Script :

    ```js
    var p = JSON.parse(value), req = new HttpRequest();
    req.addHeader('Content-Type: application/json');
    var r = req.post(p.url, JSON.stringify({ id: p.event_id, status: p.status, severity: p.severity, host: p.host, title: p.subject, message: p.message }));
    if (req.getStatus() >= 300) throw 'Cadence a répondu ' + req.getStatus() + ' : ' + r;
    return 'OK';
    ```

  - Donnez ce média à l'utilisateur Zabbix qui reçoit les alertes. Dans l'action, gardez les messages de problème et de rétablissement : le même `{EVENT.ID}` relie les deux.
- **Autre outil** : une requête `POST` en JSON à l'adresse de la source. Seul le titre ou le message est obligatoire. La même valeur de `id` relie l'alerte à son rétablissement (`"status": "resolved"`).

  ```bash
  curl -X POST -H 'Content-Type: application/json' \
    -d '{"id": "nas-disque", "title": "Disque du NAS presque plein", "message": "Volume 1 à 95 %", "severity": "warning"}' \
    https://cadence.exemple.mg/api/hooks/<clé>
  ```

- **E-mails des sauvegardes** (Synology Hyper Backup, Veeam, Proxmox, Windows…) :
  - Ajoutez `SUPERVISION_SMTP_PORT=2525` dans `server/.env`. Le serveur reçoit alors les e-mails sur ce port, sans chiffrement. Avec Docker, publiez aussi le port dans `docker-compose.yml`.
  - Dans l'outil de sauvegarde, réglez l'envoi des e-mails : serveur SMTP = le serveur Cadence, port 2525, sans chiffrement. Si un identifiant est exigé, n'importe lequel convient. Destinataire : l'adresse e-mail de la source.
  - **Le sujet décide**, puis le début du texte si le sujet ne dit rien :
    - « échec », « failed », « error », « erreur »… crée une tâche urgente ;
    - « warning » ou « avertissement » crée une tâche haute ;
    - « réussi », « success » ou « OK » marque comme rétablie l'alerte de la même sauvegarde (même sujet, sans les mots d'état ni les dates) ;
    - un e-mail qui ne dit rien de tout ça crée une tâche urgente, par prudence.
  - Ce port ne doit être joignable que depuis le réseau interne.

## Astreinte

Hors des heures de bureau, seule la personne de garde est dérangée, et seulement pour l'urgent. Le reste attend le matin, dans la cloche.

- **Où** : Équipe › Astreinte. Toute l'équipe voit qui est de garde et les semaines à venir. Le responsable organise le tour et les remplacements. La personne de garde le voit aussi en haut de « Ma journée ».
- **Le tour** : une semaine chacun, dans l'ordre choisi. La relève a lieu au jour et à l'heure choisis, par défaut le lundi à 8 h. À chaque relève, la nouvelle personne de garde reçoit une notification.
- **Remplacements** : pour un congé ou un échange, une autre personne prend la garde du premier au dernier jour choisis, de la relève du premier jour à celle du lendemain du dernier. Le remplaçant et la personne remplacée sont prévenus. Toucher une semaine du tour propose de la faire remplacer en entier.
- **Hors des heures de bureau**, quand quelqu'un est de garde :
  - une alerte **urgente** de la supervision crée sa tâche pour la personne de garde, qui reçoit push et e-mail (« Astreinte — … »). La description et l'historique le notent ;
  - si l'alerte revient ou se rétablit, la personne de garde est prévenue aussi ;
  - une demande du guichet « Plusieurs personnes bloquées » réveille la personne de garde ;
  - tout le reste (alertes moins graves, demandes ordinaires, rétablissements des autres tâches) arrive dans la cloche, sans push ni e-mail ;
  - une source dont les alertes peuvent attendre, souvent les sauvegardes, se règle dans Supervision : décochez « confier les alertes urgentes à la personne d'astreinte ». Sa tâche va alors à la personne choisie, sans réveiller personne. C'est le réglage par défaut des sources par e-mail.
- **Heures de bureau** : par défaut celles du guichet, de la première arrivée au dernier départ. La pause de midi compte comme heure de bureau.
- **Sans tour ni remplacement**, rien ne change : tout le monde est prévenu comme avant, jour et nuit.

**Réglages** dans `server/.env`, si les heures de bureau ne sont pas celles du guichet :

| Variable | Rôle |
|---|---|
| `BUREAU_HEURES` | Heures de bureau, par exemple `07:30-18:00`. Par défaut, celles de `GUICHET_HEURES` |
| `BUREAU_JOURS` | Jours de bureau, par exemple `123456`. Par défaut, ceux de `GUICHET_JOURS` |

## Mots de passe

Toute l'équipe lit une tâche, son historique garde tout, et les messages partent aussi par e-mail. Les mots de passe ont leur place dans le gestionnaire de mots de passe de l'équipe (Bitwarden, KeePass…), pas dans une tâche. Cadence prévient donc quand un texte ou un fichier semble en contenir un.

- **Ce qui est vérifié** : les messages de la discussion, le titre et la description d'une tâche, la solution, la demande d'aide, les notes du parc.
- **Ce qui est repéré** :
  - un libellé suivi de sa valeur, comme « mot de passe : … », « mdp = … », « clé wifi : … », « code PIN … », « token = … » ;
  - une adresse avec identifiants (`smb://admin:…@nas`), un `mysql -p…`, un en-tête `Bearer …` ;
  - les clés privées et les clés d'accès connues (AWS, GitHub, Slack, Google, Stripe…).
- **Ce qui n'est pas repéré** : parler d'un mot de passe sans le donner (« mot de passe expiré », « mot de passe : voir le coffre », « mot de passe : ****** »).
- **L'avertissement** montre l'extrait masqué. Trois choix :
  - **Masquer et envoyer** remplace le mot de passe par `••••••` ;
  - **Modifier** revient au texte, sans rien envoyer ;
  - **Envoyer quand même** garde le texte tel quel.
  
  Rien n'est écrit ni notifié tant que la personne n'a pas choisi.
- **Fichiers** : une base de mots de passe (`.kdbx`…), une clé privée (`id_rsa`, `.pem`, `.pfx`…), un fichier nommé « mots de passe… » ou un fichier texte qui en contient demande confirmation avant d'être joint : « Ne pas l'envoyer » ou « Envoyer quand même ».
- **Le guichet** ne demande rien au demandeur : ce qui ressemble à un mot de passe est masqué d'office, et le formulaire rappelle que l'équipe n'en a jamais besoin.
- **La supervision** fait de même : une alerte qui cite un mot de passe, par exemple dans une ligne de commande de sauvegarde, arrive masquée.

## Notifications push (facultatif)

Sans cette configuration, tout fonctionne, mais sans push. Il faut un projet Firebase (gratuit pour cet usage).

1. Dans la [console Firebase](https://console.firebase.google.com), créez un projet, puis ajoutez une application **Android** (nom de paquet `mg.igp.cadence`) et une application **iOS** (bundle `mg.igp.cadence`).
2. **Côté application** : copiez `app/firebase.example.json` en `app/firebase.json` et remplissez-le avec les valeurs de *Paramètres du projet > Vos applications*. Compilez ensuite avec `--dart-define-from-file=firebase.json`, par exemple `flutter build apk --release --dart-define-from-file=firebase.json`.
3. **Côté serveur** : dans *Paramètres du projet > Comptes de service*, générez une clé privée (fichier JSON). Copiez-la sur le serveur, montez-la dans le conteneur (par exemple `./fcm.json:/run/fcm.json:ro` dans `volumes`) et mettez `FCM_SERVICE_ACCOUNT=/run/fcm.json` dans `.env`.
4. **iOS uniquement** : dans Xcode (`app/ios/Runner.xcworkspace`), ajoutez les capacités *Push Notifications* et *Background Modes > Remote notifications*. Dans Firebase, ajoutez la clé APNs (`.p8`) de votre compte Apple Developer.

`firebase.json` et la clé du compte de service sont des secrets : ne les mettez pas dans git.
