# Tests en jeu de Dungeon Codex et sonde du « sonar de mobs »

Client : WoW Forever 1.60.1. Noter le build avant de commencer : `/dump GetBuildInfo()`.

Préparation :
- Copier le dossier `DungeonCodex` dans `<client>/Interface/AddOns/DungeonCodex/`.
- `/console scriptErrors 1`, puis `/reload`.
- Réglage d'interface « Rotation de la minicarte » désactivé.

Pour chaque case : cocher si OK. Sinon, coller le texte exact de l'erreur ou la sortie de `/dump`.

---

## 1. Cartes illustrées des donjons Forever (import Dungeon Journal)

- [ ] **Hall of Thanes.** Touche M : la carte illustrée s'affiche, avec les 4 épingles de boss.
- [ ] **Alcaz Prison, étage du haut.** Touche M : l'image 1 s'affiche avec Overseer Wrex et The Questioner.
- [ ] **Alcaz Prison, descente vers Blazeroar.** L'image passe seule à la vue 2, et l'épingle de Blazeroar apparaît.
- [ ] **Drowned City, entrée dans Ataal'Byzal.** L'image passe seule à « Atal'Byzal ».
- [ ] **Drowned City, retour.** Au retour dans la ville, l'image revient à « The Drowned City ».
- [ ] **Drowned City, Deathless Guardian.** Son épingle est sur l'image « The Drowned City ».
- [ ] **Excavation Site, Krol'dok, Ruins of Lordaeron.** La carte illustrée s'affiche. La flèche du joueur est au plus à 1 salle de sa vraie place (les cartes sont dessinées à la main).
- [ ] **Choix manuel de l'étage.** Le menu d'étage permet de passer d'une image à l'autre.
- [ ] **Option.** Décocher « Illustrated dungeon maps » dans les options : le plan dessiné revient. Recocher : l'image revient.
- [ ] **Blackmaw Hold, City of Dalaran, Shaper's Terrace.** Le plan dessiné s'affiche. C'est normal : ces donjons n'ont pas de carte illustrée.

## 2. Portraits et loot

- [ ] **Portraits.** Dans la liste de loot d'un donjon Forever, chaque boss a un portrait rond, dès la première ouverture.
- [ ] **Épingles.** Les épingles de boss sur la carte ont les mêmes portraits.
- [ ] **Nouveaux boss.** Ils sont présents dans la liste, avec leur loot et l'icône par défaut :
  - Scarlet Commander Mograine (Scarlet Monastery) ;
  - Sabella No-Eyes (Blackmaw Hold) ;
  - Gyth, Solakar Flamewreath, Goraluk Anvilcrack (Blackrock Spire) ;
  - Sergeant Bly (Zul'Farrak) ;
  - Sneed's Shredder (Deadmines) ;
  - Fel Steed / Shadow Charger, Arugal's Voidwalker (Shadowfang Keep) ;
  - Jarien and Sothos (Stratholme) ;
  - Death Knight Darkreaver (Scholomance).
- [ ] **Loot complété.** Balnazzar (Stratholme) a une table de loot. Elle était vide avant.
- [ ] **Objet manquant.** Shade of the Archmage (Dalaran) a l'objet 273103 dans sa liste.
- [ ] **Compteur.** La ligne d'état « N of M have a pin » compte aussi les boss épinglés sur l'image.

## 3. Minicarte, route et quêtes

- [ ] **Superposition sur la minicarte.** Dans un donjon cartographié, des crânes s'affichent pour les boss vivants proches. Le prochain boss clignote sur le bord de la minicarte quand il est loin.
- [ ] **Enregistrement.** `/codex record`, marcher, puis `/codex record` : la route s'affiche en bleu sur la minicarte et sur la carte M. La partie déjà parcourue est plus pâle.
- [ ] **Effacement.** `/codex clear` efface la route.
- [ ] **Désactivation.** `/codex route` coupe puis remet la superposition.
- [ ] **Avertissement.** Avec « Rotation de la minicarte » activée, un seul avertissement s'affiche dans le chat, et la superposition se coupe.
- [ ] **Quêtes.** Avec une quête de donjon dans le journal, le panneau « Quests » s'affiche à droite de la carte M, avec ses objectifs. Un clic ouvre la quête dans le journal.
- [ ] **Masquer les quêtes.** `/codex quests` masque puis réaffiche le panneau.

## 4. Raids (AtlasLoot)

- [ ] Dans un raid (Molten Core par exemple), la liste de loot affiche ses boss et leur loot.

## 5. Sonde du « sonar de mobs » (décide la suite du développement)

À faire dans un donjon, avec un mob hostile ciblé et sa barre de nom visible (touche V). Faire une fois **hors combat**, puis une fois **en combat** sur le même mob. Coller chaque sortie telle quelle.

```
/dump UnitPosition("player")
/dump UnitPosition("target")
/dump UnitPosition("nameplate1")
/dump UnitDistanceSquared("target")
/dump CheckInteractDistance("target", 4)
/run local p=C_NamePlate.GetNamePlateForUnit("nameplate1") print(p and p:GetCenter(), p and issecretvalue(p:GetCenter()))
/dump C_VignetteInfo.GetVignettes()
/dump C_Minimap.GetNumTrackingTypes()
```

| Commande | Hors combat | En combat |
|---|---|---|
| `UnitPosition("player")` | | |
| `UnitPosition("target")` | | |
| `UnitPosition("nameplate1")` | | |
| `UnitDistanceSquared("target")` | | |
| `CheckInteractDistance("target", 4)` | | |
| `GetCenter` de la barre de nom, et secret ? | | |
| `C_VignetteInfo.GetVignettes()` | | |
| `C_Minimap.GetNumTrackingTypes()` | | |

Lecture du résultat :
- **`UnitPosition("nameplate1")` rend des coordonnées.** Piste A, vrai sonar : chaque mob à barre de nom (environ 45 m) est placé à sa vraie position sur la minicarte.
- **Elle rend `nil`, mais `GetCenter` est lisible (pas secret).** Piste B, sonar estimé : la direction vient de la position de la barre de nom à l'écran, la distance de paliers de portée. Les points sont approximatifs.
- **Tout est `nil` ou secret.** Repli : position fixe des packs de trash relevée à l'avance, et compteur des ennemis proches.
