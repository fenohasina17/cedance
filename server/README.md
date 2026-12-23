# Tâches d'équipe

Application web de gestion des tâches de l'équipe IT. Un seul conteneur Docker, base SQLite incluse.

## Installation

Il faut Docker avec Compose, et un sous-domaine qui pointe vers le serveur.

```bash
cp .env.example .env
nano .env                      # APP_URL, compte responsable, SMTP
docker compose up -d --build
docker compose logs taches     # doit afficher « Compte responsable créé »
```

Au premier accès, connectez-vous avec `ADMIN_EMAIL` et `ADMIN_PASSWORD` : l'application demande un nouveau mot de passe. Effacez ensuite `ADMIN_PASSWORD` du fichier `.env`.

Ajoutez les membres dans **Équipe > Ajouter un membre**. Chacun reçoit de vous un mot de passe provisoire.

### HTTPS avec nginx

L'application écoute seulement sur `127.0.0.1:8090`. Avec `APP_URL` en `https://`, la connexion ne fonctionne que par l'adresse HTTPS.

```nginx
server {
    server_name taches.exemple.com;
    client_max_body_size 30m;
    location / {
        proxy_pass http://127.0.0.1:8090;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    }
}
```

Puis `certbot --nginx -d taches.exemple.com`.

### HTTPS avec Dokploy

Créez un service Compose, collez le contenu de `.env` dans l'onglet Environment, puis ajoutez le domaine sur le service `taches`, port `3000`. La section `ports` du fichier Compose peut être retirée.

## Qui peut faire quoi

| Action | Membre | Responsable |
|---|---|---|
| Voir toutes les tâches, écrire, joindre un fichier | Oui | Oui |
| Créer une tâche pour soi, créer un projet | Oui | Oui |
| Assigner une tâche à quelqu'un d'autre | Non | Oui |
| Changer le statut et l'avancement | Ses tâches, et celles où il aide | Oui |
| Changer priorité, durée, échéance, supprimer | Les tâches qu'il a créées | Oui |
| Demander de l'aide | Sur ses tâches | Oui |
| Gérer les membres | Non | Oui |
| Guichet : prendre une demande (« Je m'en occupe »), fixer l'heure | Oui | Oui |
| Guichet : attribuer une demande à quelqu'un, la clore sans suite | Non | Oui |

La page publique `/guichet` permet aux collègues sans compte d'envoyer une demande et de la suivre. Les réglages `GUICHET_*` sont dans `.env.example`, et le fonctionnement est expliqué dans le README principal.

## Sauvegarde

La base est copiée chaque jour dans `/data/backups` (14 jours conservés). Cette copie reste sur le même serveur et ne contient pas les pièces jointes. Pour une vraie sauvegarde, copiez régulièrement le tout ailleurs :

```bash
docker compose cp taches:/data/backups ./sauvegarde-base
docker compose cp taches:/data/uploads ./sauvegarde-fichiers
```

Restauration, avec le nom de la copie à remettre :

```bash
docker compose stop taches
docker compose run --rm --no-deps -v "$PWD:/r" taches sh -c \
  'rm -f /data/taches.db-wal /data/taches.db-shm && cp /r/sauvegarde-base/taches-AAAA-MM-JJ.db /data/taches.db && cp -r /r/sauvegarde-fichiers/. /data/uploads/'
docker compose start taches
```

## Mise à jour

Remplacez les fichiers, gardez `.env`, puis `docker compose up -d --build`. Les données restent dans le volume `taches-data`. Ne lancez jamais `docker compose down -v` : l'option `-v` efface ce volume.

## Développement

`npm install`, puis `npm test` (Node 22.13 ou plus récent).
