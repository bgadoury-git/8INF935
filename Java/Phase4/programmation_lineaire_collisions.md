# Détection de collisions par programmation linéaire dans `Phase4`

## Guide théorique et pratique

Ce document présente la version **programmation linéaire**, ou **LP**, de la phase restreinte.

Cette version remplace complètement le test SAT pour les collisions enveloppe contre enveloppe. Elle ne remplace ni la phase large, ni l'intégration du mouvement, ni le solveur d'impulsions.

Le document général [`detection_restrainte.md`](./detection_restrainte.md) décrit également la version SAT et compare les deux approches.

---

## 1. Résumé en une minute

Deux enveloppes convexes se touchent si elles possèdent au moins un point commun.

Le système LP transforme cette idée géométrique en un programme mathématique :

1. chaque face de A impose une limite;
2. chaque face de B impose une autre limite;
3. le programme cherche un point respectant **toutes** ces limites;
4. en plus de chercher un point commun, il maximise une marge \(r\) autour de ce point.

Le programme résout :

$$
\begin{aligned}
\max\;& r \\
\text{sous}&\ \vec n_i \cdot \vec p + r \le d_i
\end{aligned}
$$

pour chaque face des deux corps.

Si aucune solution n'existe, les corps sont séparés.  
Si une solution existe, les corps se chevauchent ou se touchent.

Le point optimal \(p\) devient le témoin spatial de la collision.
Le moteur ne conserve ensuite qu'un contact avec une pénétration strictement positive, afin d'éviter de résoudre indéfiniment un simple toucher exact.

---

## 2. Ce que signifie « programmation linéaire »

Un problème de programmation linéaire contient :

- des **variables** dont on cherche la valeur;
- des **contraintes linéaires** de la forme \(A x \le b\) ou \(A x = b\);
- une **fonction objectif linéaire** à minimiser ou maximiser.

« Linéaire » signifie que les variables ne sont :

- ni multipliées entre elles;
- ni élevées au carré;
- ni utilisées dans une fonction complexe.

Exemple simple :

$$
\max 3x+2y
$$

avec :

$$
x \ge 0,\quad y \ge 0,\quad x+y \le 10
$$

La solution est recherchée sur un domaine formé de plans et de demi-espaces.

---

## 3. Pourquoi une enveloppe convexe est pratique

Une enveloppe convexe représente chaque face par un demi-espace.

Pour une normale unitaire \(\vec n_i\), une face appartient au plan :

$$
\vec n_i \cdot \vec x = d_i
$$

L'intérieur de l'objet respecte :

$$
\vec n_i \cdot \vec x \le d_i
$$

Une boîte possède six faces. Son intérieur est donc l'intersection de six demi-espaces.

Deux corps ont un point commun si un même point respecte :

- les demi-espaces du premier objet;
- les demi-espaces du second objet.

Cette représentation est exactement celle attendue par un programme linéaire.

---

## 4. Pourquoi optimiser une marge ?

Trouver seulement un point commun suffirait pour détecter une collision. Cependant, un point choisi au hasard ne donne pas une bonne idée du centre du chevauchement.

Le programme ajoute la variable \(r\) :

$$
\vec n_i \cdot \vec p + r \le d_i
$$

Cette nouvelle contrainte force le point \(p\) à rester à au moins une distance \(r\) de chaque face.

Le programme maximise ensuite \(r\).

Le résultat est le **centre de la plus grande boule** contenue dans l'intersection des deux objets. Cette idée porte parfois le nom de centre de Chebyshev.

### Interprétation géométrique

- si \(r\) est grand, il existe une zone de chevauchement importante;
- si \(r\) est petit, le contact est localisé;
- si \(r=0\), les objets ne partagent qu'une surface, une arête ou un point.

Le point \(p\) est généralement plus stable qu'un sommet arbitraire de l'intersection.

---

## 5. Pourquoi cette méthode LP a été choisie

Plusieurs méthodes de résolution linéaire étaient possibles.

### 5.1 Fourier-Motzkin

Fourier-Motzkin élimine une variable après l'autre. Il correspond bien à une démonstration mathématique, mais le nombre d'inégalités peut augmenter très fortement.

Ce phénomène s'appelle une explosion du nombre de contraintes.

Les collisions sont calculées à chaque pas physique. Fourier-Motzkin est donc trop coûteux pour ce projet interactif.

### 5.2 Méthode des points intérieurs

Une méthode de points intérieurs suit une trajectoire à l'intérieur du domaine jusqu'à la solution.

Elle est efficace pour de très grands problèmes industriels, mais son initialisation et ses opérations sont plus lourdes que nécessaire ici.

### 5.3 Simplexe en deux phases

Le modèle du projet est petit :

- quatre variables conceptuelles : \(p_x,p_y,p_z,r\);
- quelques dizaines de contraintes au maximum;
- des normes unitaires;
- un objectif simple : maximiser \(r\).

Le simplexe est donc un compromis lisible et adapté.

La classe [`TwoPhaseSimplex`](./LinearProgramming.pde) implémente :

1. une **phase 1** qui cherche une solution faisable;
2. une **phase 2** qui optimise \(r\).

---

## 6. Problème mathématique exact

Soit une face \(i\) d'un corps :

- \(\vec n_i\) : normale unitaire tournée vers l'extérieur;
- \(d_i\) : distance du plan à l'origine du programme.

Une boule de centre \(p\) et de rayon \(r\), contenue dans le corps, doit respecter :

$$
\vec n_i \cdot p + r \le d_i
$$

Pour les deux corps, on obtient une contrainte par face.

Le problème final est :

$$
\begin{aligned}
\max\;& r \\
\text{sous}&\ \vec n_{A,i}\cdot p+r\le d_{A,i} \quad \forall i \\
&\ \vec n_{B,j}\cdot p+r\le d_{B,j} \quad \forall j \\
&\ r\ge 0
\end{aligned}
$$

Les coordonnées de \(p\) ne sont pas limitées à des valeurs positives. Cette liberté est nécessaire, car une collision peut se produire dans n'importe quel quadrant.

---

## 7. Conversion pour le simplexe

Le simplexe standard utilise des variables non négatives.

Une coordonnée pouvant être négative est donc séparée en deux variables :

$$
p_x=p_x^+-p_x^-
$$

avec :

$$
p_x^+\ge0,\quad p_x^-\ge0
$$

La même opération est appliquée à \(p_y\) et \(p_z\).

Le tableau final possède sept variables :

1. \(p_x^+\);
2. \(p_x^-\);
3. \(p_y^+\);
4. \(p_y^-\);
5. \(p_z^+\);
6. \(p_z^-\);
7. \(r\).

Une contrainte devient :

$$
n_xp_x^+-n_xp_x^-+
n_yp_y^+-n_yp_y^-+
n_zp_z^+-n_zp_z^-+
r \le d
$$

La fonction objectif est :

$$
\max r
$$

---

## 8. Pourquoi déplacer l'origine du programme

Les coordonnées de la scène peuvent atteindre plusieurs centaines d'unités.

Travailler directement avec ces grandes coordonnées réduit la précision des tableaux numériques.

Le code choisit donc une origine proche des objets :

$$
O=\frac{C_A+C_B}{2}
$$

où \(C_A\) et \(C_B\) sont les centres des sphères englobantes locales transformées dans le monde.

Chaque face utilise alors :

$$
d_i=\vec n_i\cdot(P_i-O)
$$

La solution relative est reconvertie à la fin :

$$
P=O+\vec p
$$

Cette translation ne change pas la géométrie, mais elle maintient les nombres plus petits.

---

## 9. Le tableau du simplexe

Le simplexe organise les contraintes dans un tableau.

Dans [`TwoPhaseSimplex`](./LinearProgramming.pde), les données suivantes sont conservées :

- `tableau` : coefficients de l'état courant;
- `basic` : variables de base;
- `nonBasic` : variables hors base;
- `rows` : nombre de contraintes;
- `cols` : nombre de variables du modèle.

À chaque pivot :

1. une variable entre dans la base;
2. une autre variable en sort;
3. les autres lignes sont mises à jour.

La règle de pivot choisit :

- une colonne pouvant améliorer l'objectif;
- la ligne limitant le plus cette amélioration.

---

## 10. Les deux phases du solveur

### 10.1 Phase 1 : trouver un point faisable

Certaines contraintes peuvent commencer avec une valeur négative à droite. Dans ce cas, le tableau initial ne représente pas encore directement une solution valide.

La phase 1 introduit un objectif artificiel puis utilise des pivots pour chercher une solution qui respecte toutes les contraintes.

Les résultats possibles sont :

- une solution faisable est trouvée;
- aucune solution ne peut exister.

Dans le second cas, les enveloppes sont séparées.

### 10.2 Phase 2 : maximiser la marge

Une fois le domaine faisable trouvé, la fonction artificielle est remplacée par l'objectif réel :

$$
\max r
$$

Les pivots continuent jusqu'à ce qu'aucune variable ne puisse augmenter \(r\).

Le résultat contient :

- `feasible` : l'existence d'une intersection;
- `x` : les sept variables optimales;
- `objective` : la valeur optimale de \(r\).

---

## 11. Lecture du résultat

Après le simplexe :

$$
\vec p =
\begin{pmatrix}
p_x^+-p_x^-\\
p_y^+-p_y^-\\
p_z^+-p_z^-
\end{pmatrix}
$$

Le rayon optimal est :

$$
r=x_6
$$

Le point de collision monde est :

$$
P=O+\vec p
$$

La détection LP ne parcourt aucun axe SAT. La décision de collision vient uniquement de la faisabilité du programme.

Même si le programme trouve une intersection de rayon nul, le code considère ce cas comme un simple contact sans profondeur et ne crée pas nécessairement de `Contact`.

---

## 12. Construire la normale depuis les contraintes actives

Une contrainte est active lorsqu'elle touche exactement la solution :

$$
\vec n_i\cdot\vec p+r=d_i
$$

Cela signifie que la boule optimale touche cette face.

Le programme recherche :

- une face active appartenant à A;
- une face active appartenant à B.

Ces faces indiquent quelles surfaces délimitent localement la zone d'intersection.

La normale finale est orientée dans la convention du moteur :

```text
de bodyB vers bodyA
```

Elle pousse donc A vers l'extérieur de B.

Le vecteur entre les centres est utilisé pour corriger le signe :

$$
\vec n\cdot(\vec C_A-\vec C_B)<0
$$

Dans ce cas, la normale est inversée.

---

## 13. Calcul de la pénétration

La normale a déjà été choisie par le LP. Le programme ne compare pas tous les axes possibles.

Il mesure simplement la translation nécessaire sur cette normale.

Pour tous les sommets de A :

$$
\min_A = \min_v(\vec n\cdot \vec v)
$$

Pour tous les sommets de B :

$$
\max_B = \max_v(\vec n\cdot \vec v)
$$

La profondeur utilisée est :

$$
\text{pénétration}=\max_B-\min_A
$$

Elle indique de combien A doit être déplacé dans le sens de la normale pour sortir de B.

Si cette mesure numérique est trop faible, \(2r\) sert de repli.

Cette projection est différente du SAT :

- le SAT parcourt de nombreux axes candidats;
- le LP a déjà fourni l'unique normale à mesurer.

---

## 14. Du résultat LP à un `Contact`

La classe [`LpCollisionResult`](./LinearProgramming.pde) rassemble :

- `collides`;
- `point`;
- `normal`;
- `penetration`.

[`hullAndHullLinearProgram`](./CollisionDetector.pde) convertit ensuite ce résultat en `Contact` :

```text
bodyA, bodyB
point LP
normale active
profondeur de translation
restitution
friction
```

À partir de ce point, la résolution est exactement la même que pour le SAT.

---

## 15. Ce que le LP remplace, et ce qu'il ne remplace pas

### Remplacé

Le LP remplace entièrement :

- l'énumération des normales de faces comme axes;
- l'énumération des produits vectoriels d'arêtes;
- les tests de chevauchement de tous les intervalles SAT;
- le choix de l'axe de pénétration minimale par SAT.

### Conservé

Le reste du moteur reste identique :

- phase large avec sphères et arbre k-d;
- détection objet-plan;
- matériaux;
- `ContactResolver`;
- impulsions linéaires;
- impulsions angulaires;
- frottement de Coulomb;
- correction de position.

Cette séparation rend le benchmark équitable : seule la méthode de collision objet-objet change.

---

## 16. Exemple : deux boîtes

Supposons deux boîtes de taille 20 :

- A est centrée en \(x=0\);
- B est centrée en \(x=16\).

La zone commune existe entre :

$$
x=6 \quad \text{et} \quad x=10
$$

Son épaisseur horizontale est 4.

Le programme trouve une boule dont le rayon maximal est 2 dans cette direction.

La normale choisie pointe de B vers A, donc ici vers \(-X\).

Le calcul de profondeur sur cette normale donne :

$$
\text{pénétration}=4
$$

Le `ContactResolver` pousse donc A dans la direction \(-X\).

---

## 17. Parcours complet dans le code

```text
BroadPhase
   |
   | PotentialContact(A, B)
   v
CollisionDetector.narrowPhase(...)
   |
   | méthode == LINEAR_PROGRAMMING
   v
hullAndHullLinearProgram(...)
   |
   v
ConvexHullLinearProgram.solve(...)
   |
   +-- faces A vers contraintes
   +-- faces B vers contraintes
   +-- simplexe phase 1
   +-- simplexe phase 2
   +-- point p
   +-- faces actives
   +-- normale
   +-- pénétration
   |
   v
Contact
   |
   v
ContactResolver
   |
   +-- impulsion normale
   +-- impulsion tangentielle
   +-- rotation
   +-- correction de position
```

---

## 18. Le benchmark SAT contre LP

[`CollisionBenchmark.pde`](./CollisionBenchmark.pde) crée deux mondes déterministes.

Ils utilisent :

- les mêmes positions initiales;
- les mêmes orientations;
- les mêmes vitesses;
- les mêmes matériaux;
- la même phase large;
- le même solveur physique.

Seule la valeur de `CollisionMethod` diffère :

- `CollisionMethod.SAT`;
- `CollisionMethod.LINEAR_PROGRAMMING`.

L'ordre d'exécution est alterné à chaque étape pour réduire le biais de cache et d'échauffement.

### Mesures affichées

- temps moyen du narrow phase;
- nombre moyen de contacts;
- nombre de paires candidates;
- nombre d'échantillons;
- rapport `LP / SAT`.

Le temps affiché est destiné à comparer les deux chemins dans les mêmes conditions. Il varie selon :

- la machine;
- le nombre de contacts;
- l'échauffement de la JVM;
- les allocations;
- les formes présentes;
- la densité de l'arène.

Il est normal que le FPS global change moins que le temps du narrow phase, car le rendu, l'intégration, l'arbre k-d et le solveur de contacts consomment aussi du temps.

---

## 19. Interpréter les résultats de performance

Une méthode LP peut être plus lente sans rendre le programme inutilisable.

Exemple :

```text
SAT : 10 µs
LP  : 35 µs
```

La différence est réelle :

$$
\frac{35}{10}=3{,}5
$$

Mais 25 microsecondes supplémentaires représentent seulement :

$$
0{,}025\ \text{ms}
$$

Pour une image de 16,67 ms, cette différence est souvent invisible dans le FPS si le reste du travail domine.

La bonne mesure expérimentale est donc :

1. comparer la valeur `Narrow` de la scène;
2. comparer `LP / SAT` dans le benchmark;
3. regarder ensuite le FPS global.

---

## 20. Limites de l'implémentation LP

La méthode est volontairement pédagogique.

Ses limites principales sont :

- un seul contact est produit par paire;
- le manifold de contact est moins détaillé qu'avec le découpage de polygones SAT;
- le simplexe utilise des nombres flottants et une tolérance de `1e-6`;
- une intersection très mince peut être sensible aux arrondis;
- le programme ajoute une allocation par paire testée;
- un LP doit être résolu même lorsqu'un SAT pourrait se séparer après un seul axe;
- la profondeur n'est pas évaluée sur plusieurs axes, mais sur la normale choisie par les contraintes actives.

Ces compromis rendent la scène utile pour comprendre et comparer les méthodes, tout en montrant pourquoi SAT reste généralement très compétitif pour des polyèdres 3D.

---

## 21. Tests associés

[`NarrowPhaseTests.pde`](./NarrowPhaseTests.pde) vérifie que :

- deux boîtes éloignées ne produisent aucun contact LP;
- deux boîtes qui se chevauchent de 4 unités donnent la bonne profondeur;
- la normale LP pointe de B vers A;
- une paire tournée est détectée;
- une forme `GraphBody` est reconnue;
- le solveur accepte le contact LP;
- les deux mondes du benchmark conservent des positions et vitesses finies.

Le benchmark lui-même est aussi un test de stabilité : si un solveur produit une valeur `NaN` ou infinie, les assertions échouent.

---

## 22. Trame suggérée pour présenter le LP

### 1. Le problème — 1 minute

Présenter le test :

> « Existe-t-il un point qui appartient aux deux objets ? »

### 2. La représentation par faces — 2 minutes

Montrer une forme comme une intersection de demi-espaces.

### 3. La boule inscrite — 2 minutes

Expliquer \(p\) et \(r\) avec deux rectangles qui se chevauchent.

### 4. Le simplexe — 4 minutes

- variables;
- contraintes;
- objectif;
- phase 1;
- phase 2;
- pivot.

### 5. Le contact physique — 2 minutes

Montrer comment les faces actives donnent une normale.

### 6. Comparaison avec SAT — 3 minutes

- SAT : plusieurs axes simples;
- LP : un programme global;
- SAT : plusieurs points de manifold;
- LP : un témoin central.

### 7. Démonstration — 3 minutes

1. ouvrir `Collision Arena`;
2. démarrer avec 512 corps;
3. observer les temps par sous-système;
4. utiliser `[L]` pour changer de méthode;
5. utiliser `[X]` pour comparer l'affichage détaillé et minimal sans changer la physique;
6. ouvrir `SAT vs LP Benchmark`;
7. comparer `LP / SAT`.

---

## 23. Glossaire LP

| Terme | Définition |
|---|---|
| **Contrainte** | Inégalité que toute solution valide doit respecter |
| **Fonction objectif** | Valeur que le solveur cherche à minimiser ou maximiser |
| **Variable de base** | Variable actuellement déterminée par une ligne du tableau |
| **Pivot** | Opération qui échange des variables et met le tableau à jour |
| **Solution faisable** | Solution qui respecte toutes les contraintes |
| **Simplexe** | Algorithme progressant entre des solutions de base |
| **Phase 1** | Recherche d'une première solution faisable |
| **Phase 2** | Optimisation de la véritable fonction objectif |
| **Demi-espace** | Région située d'un côté d'un plan |
| **Contrainte active** | Contrainte satisfaite exactement à la solution |
| **Boule inscrite** | Boule entièrement contenue dans une région |
| **Centre de Chebyshev** | Centre de la plus grande boule contenue dans une intersection |
| **JIT** | Compilation dynamique de la JVM qui réchauffe le code pendant les premières exécutions |

---

## 24. Résumé final

La version LP suit cette logique :

```text
faces A + faces B
       |
       v
contraintes linéaires
       |
       v
simplexe phase 1
       |
       v
simplexe phase 2 : maximiser r
       |
       v
point p + rayon r
       |
       v
faces actives + normale
       |
       v
profondeur + Contact
       |
       v
même solveur physique que SAT
```

Le point central à retenir est le suivant :

- **SAT essaie des directions pour trouver une séparation;**
- **LP cherche directement un point réalisable commun.**

Le benchmark existe précisément pour comparer ces deux façons différentes de résoudre le même problème géométrique dans un moteur physique identique.
