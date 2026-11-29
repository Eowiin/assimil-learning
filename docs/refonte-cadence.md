# Refonte visuelle « Cadence »

La cible est la maquette `docs/design/cadence-maquette.html`, faite par Ethan avec
Gemini. Pour la voir, il suffit d'ouvrir le fichier dans un navigateur. Le bouton
« Copier la spec pour Claude » donne la spec SwiftUI complète : couleurs claires et
sombres, échelle typographique, grille.

Jusqu'ici, l'app gardait le bleu système et les boutons Liquid Glass
(`StudyStyle.swift`). Elle passe au papier chaud, au terracotta et à la typographie
éditoriale de la maquette.

## Décisions (Ethan, 2026-11-29)

1. **La maquette prime sur le style système.** On ne garde plus les composants système
   « tels quels » quand la maquette dit autre chose.
2. **Liquid Glass seulement là où iOS le met lui-même** : la barre d'onglets, les
   boutons de barre d'outils (« ✕ Quitter », réglages) et la barre basse flottante des
   séances (micro, « Écouter » / « Répéter »), posée sur le fond papier. Les boutons
   d'action principaux deviennent les pilules terracotta pleines de la maquette. Aucun
   verre décoratif. On essaie, et on garde ce qui rend mieux sur l'iPhone.
3. **Les 4 onglets de la maquette** : Aujourd'hui, Parcours, Révision, Progrès.
   L'onglet Leçons disparaît : le contenu Assimil était appelé à partir une fois l'app
   ultime faite. Les séances (dialogue, prononciation, séance adaptative) s'ouvrent en
   plein écran, sans barre d'onglets.
4. **Les réglages** passent derrière un bouton en haut à droite d'Aujourd'hui, l'écran
   ouvert chaque jour. La feuille garde son contenu actuel.
5. **Les écrans montrent les vraies données de l'app.** Les textes de la maquette
   (« En la farmacia », « Por vs Para ») ne sont que des exemples. Une mesure que l'app
   n'a pas ne s'invente pas : elle attend.

## Ce que chaque onglet montre

- **Aujourd'hui** : le bandeau terracotta « Séance du jour » (niveau, temps visé,
  bouton « Commencer » ou « Reprendre »), puis la liste « Au programme » : les 4 blocs
  de la séance adaptative (Chirurgie, Absorption, Automatisation, Conversation) avec
  leur temps et leur état, et la barre « Rythme du jour ». Le placement y reste tant
  qu'il n'est pas fait.
- **Parcours** : la frise des objectifs du référentiel par niveau (acquis en sauge, actif
  en terracotta, à venir en gris), le pourcentage du niveau en cours, et les « à
  réinjecter » signalés. Quand les unités du cadrage v3 existeront, elles prendront la
  place des objectifs.
- **Révision** : le seul bloc teinté de l'app, avec le nombre de cartes dues et nouvelles
  et le bouton « Lancer la révision » (la révision de vocabulaire actuelle). Sous le bloc,
  la liste par filets des familles de cartes : mots du lexique, mots cherchés, objectifs
  à réinjecter, sons faibles.
- **Progrès** : les 7 derniers jours (Swift Charts, barres fines), trois chiffres (série,
  temps total, mots actifs), puis les piliers que l'app mesure vraiment : vocabulaire
  (frontière et mots actifs), grammaire (objectifs acquis, fautes récurrentes),
  prononciation (sons et scores). Pour la compréhension, rien ne la mesure encore.

## Étapes

Une issue et une branche par étape, depuis `dev`. Chaque étape est installée sur
l'iPhone et validée avant la suivante.

1. **Le socle** : les couleurs claires et sombres dans `StudyStyle`, les trois polices
   embarquées (Fraunces, DM Sans, JetBrains Mono, licence OFL), les styles de texte
   (`display`, `title`, `headline`, `body`, `caption`, `ipaMetric`), le bouton pilule,
   la ligne à filet et l'intertitre. Les mises en page ne changent pas encore ; toute
   l'app passe déjà au terracotta et au papier chaud.
2. **Aujourd'hui et la navigation** : le bandeau et « Au programme », le bouton des
   réglages, les 4 onglets avec Révision déjà remplie (la révision de vocabulaire y
   déménage). L'onglet Leçons est retiré. Parcours et Progrès montrent un écran
   d'attente sobre jusqu'à leur étape.
3. **Les séances en plein écran** : la barre du haut (« ✕ Quitter », titre en Fraunces,
   compteur d'étapes en JetBrains Mono, barre de progression de 3 pt), les bulles de la
   conversation, le micro rond terracotta.
4. **La prononciation** : la phrase en Fraunces avec les mots soulignés selon la
   maîtrise, le panneau du mot touché (API, score, conseil, « Écouter » et « Répéter »).
   Cette étape doit aussi rendre l'essai de prononciation plus intuitif.
5. **Parcours** : la frise.
6. **Progrès** : le graphique, les chiffres, les piliers.

Le mode sombre se règle à chaque étape, pas à la fin.
