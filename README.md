# Dungeon Codex

Plans des donjons et des raids pour WoW Forever (1.60.1), étage par étage, avec les boss, leur butin et la position du joueur. Anciennement AeonDungeonJournal ; la version 2.0 repart de Dungeon Maps Navigation (DungeonNav).

- Plan de chaque donjon et raid, niveau par niveau, avec la position du joueur.
- Cartes illustrées à la place du plan : celles de Blizzard, et celles de Dungeon Journal pour les donjons propres à Forever. Option « Illustrated dungeon maps ».
- Boss épinglés sur le plan avec leur portrait ; liste du butin par boss ; boss tués cochés.
- Raids : boss et butin repris d'AtlasLoot Classic.
- Superposition sur la minicarte : boss vivants proches, prochain boss au bord de la minicarte quand il est loin. Désactivée quand la minicarte tourne.
- Route enregistrée, affichée sur la minicarte et sur le plan.
- Panneau des quêtes du donjon présentes dans le journal de quêtes.

## Commandes

- `/codex` ou `/dungeoncodex` : ouvrir ou fermer le plan.
- `/codex record` : démarrer ou arrêter l'enregistrement de la route.
- `/codex clear` : effacer la route.
- `/codex route` : couper ou remettre la superposition sur la minicarte.
- `/codex quests` : masquer ou réafficher le panneau des quêtes.
- `/codex stats` : bilan du localisateur depuis le dernier `/reload`.

## Vérification

- Hors jeu : `luac5.1 -p *.lua`. La CI le lance avant chaque publication.
- En jeu : copier le dossier sans `tests/` dans `Interface/AddOns/DungeonCodex/`, puis `/reload`. Liste de contrôle : `tests/TEST-EN-JEU.md`.

## Publication

Pousser un tag (ex. `v2.0.0`) : le workflow `.github/workflows/release.yml` construit le zip avec le packager BigWigs et le publie en release GitHub, et sur CurseForge si le secret `CF_API_KEY` et `## X-Curse-Project-ID` dans le `.toc` sont présents.

## Licence

GPL-2.0 (texte complet dans `LICENSE`). Origine des données et crédits : `LICENSE.txt`.
