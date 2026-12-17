# Rapports de durcissement

Rapports [kernel-hardening-checker](https://github.com/a13xp0p0v/kernel-hardening-checker) archivés, un fichier texte par variante : `docs/rapports/<variante>.txt`, produit par `make report VARIANT=<variante>` (voir [Scripts](../reference/scripts.md)).

- L'outil est figé sur le commit de la ligne `khc=` du fichier `TOOLCHAINS` (release v0.6.17.1) ; le script vérifie `git rev-parse HEAD` avant de le lancer.
- Il lit `build/<variante>/.config` en mode `show_fail` : seuls les contrôles en **échec** sont listés ; la dernière ligne donne le bilan `'OK' - <n> / 'FAIL' - <m>`.
- La première ligne du fichier rappelle le commit de l'outil, la variante et le tag du noyau.

Les rapports sont générés sur l'hôte et versionnés avec le dépôt ; le site les publie tels quels (fichiers texte statiques, hors navigation). Le tutoriel [Jalon 2 : durcissement GCC](../tutoriels/02-durcissement.md) compare `gcc-host-base` et `gcc-host-hardened`.
