# Détection et résolution des collisions dans `Phase4`

## Guide de compréhension pour une présentation

Ce document explique à la fois :

- la théorie utilisée pour reconnaître une collision;
- la façon dont cette théorie est représentée dans le programme;
- le chemin suivi par une collision, depuis son apparition jusqu'au mouvement physique de réponse.

Le document associé [`11 Détection De Collisions Restreinte.pdf`](./11%20De%CC%81tection%20De%20Collisions%20Restreinte.pdf) fournit les bases mathématiques. Le présent fichier les relie directement au code de `Java/Phase4`.

La version par programmation linéaire possède aussi son propre guide détaillé : [`programmation_lineaire_collisions.md`](./programmation_lineaire_collisions.md).

## Plan du document

1. idée générale;
2. notions de base;
3. rôle de la phase large;
4. enveloppe convexe;
5. collision avec un plan;
6. SAT et alternative par programmation linéaire;
7. génération des points de contact;
8. résolution physique;
9. déroulement d'une image;
10. rôle des fichiers;
11. exemple complet;
12. choix des méthodes;
13. visualisation;
14. tests;
15. limites;
16. trame de présentation;
17. glossaire;
18. résumé final.

---

## 1. L'idée générale en une minute

Une simulation physique doit répondre à deux questions différentes :

1. **Est-ce que deux objets se touchent ou se pénètrent ?**
2. **Comment modifier leur mouvement pour qu'ils réagissent correctement ?**

La première question concerne la **détection de collision**.  
La deuxième concerne la **résolution de collision**.

Pour rester rapide, `Phase4` procède en trois grandes étapes :

1. la **phase large** élimine rapidement les paires d'objets qui sont très éloignées;
2. la **phase restreinte** teste précisément les candidats;
3. le **solveur de contacts** applique les impulsions, le frottement et la correction de pénétration.

```text
Forces et intégration du mouvement
                |
                v
       Sphères englobantes
       + arbre k-d
       (phase large)
                |
       paires candidates
                v
       Enveloppes convexes
       + SAT ou programmation linéaire
       (phase restreinte)
                |
            contacts
                v
       Impulsions + friction
       + correction de position
```

Le projet conserve deux méthodes comparables pour la phase restreinte :

1. le **SAT**, ou *Separating Axis Theorem* : théorème des axes séparateurs;
2. un programme linéaire résolu par un **simplexe en deux phases**.

Les deux branches produisent des `Contact` compatibles avec le même solveur physique. Cela permet de comparer la détection, la réaction visible et le temps de calcul sans changer le reste du moteur.

---

## 2. Les notions de base

### 2.1 Corps rigide

Un **corps rigide** est un objet dont la forme ne se déforme pas. Il peut :

- se déplacer;
- tourner;
- posséder une masse;
- posséder une vitesse linéaire;
- posséder une vitesse angulaire;
- recevoir une force ou une impulsion.

Les classes du projet dérivent de [`RigidBody`](./RigidBody.pde), notamment :

- `SquareBody`;
- `TriangleBody`;
- `cylenderBody`;
- `GraphBody`.

### 2.2 Espace local et espace monde

Chaque objet possède une représentation dans son propre système de coordonnées.

- **Espace local** : coordonnées attachées à l'objet. Ces coordonnées ne changent pas lorsqu'il tourne ou se déplace.
- **Espace monde** : coordonnées visibles dans l'arène.

Les matrices de transformation convertissent les points :

```text
point local -> rotation + position -> point monde
```

Cette séparation est très utile. Une boîte reste toujours une boîte avec les mêmes dimensions en espace local, même si elle tourne dans la scène.

### 2.3 Vecteur normal

Un vecteur **normal** est perpendiculaire à une face ou à un plan. Il indique aussi une direction importante : dans quel sens repousser l'objet.

Dans le code :

```text
Contact.normal
```

est orienté vers `bodyA`. Autrement dit, c'est la direction dans laquelle `bodyA` doit être poussé pour sortir de `bodyB` ou du plan.

Les plans de l'arène utilisent une normale qui pointe vers l'intérieur de la zone de jeu.

### 2.4 Produit scalaire

Le produit scalaire permet de mesurer la projection d'un vecteur sur une direction :

$$
\vec a \cdot \vec b
$$

Si la longueur du second vecteur vaut 1, le résultat donne une distance signée dans cette direction.

Dans la détection de collision, le produit scalaire sert notamment à :

- projeter des points sur un axe;
- calculer la distance d'un point à un plan;
- connaître le sens d'un mouvement relatif;
- déterminer si des intervalles se chevauchent.

---

## 3. Pourquoi utiliser une phase large ?

Tester exactement toutes les paires d'objets serait coûteux. Avec `n` corps, il faut potentiellement tester :

$$
\frac{n(n-1)}{2}
$$

paires.

Pour 60 objets, cela représente déjà 1770 paires à chaque étape physique, même si la plupart sont très éloignées.

### 3.1 Sphère englobante

Chaque objet est donc entouré par une **sphère englobante**.

Cette sphère ne décrit pas exactement la forme réelle. Elle sert uniquement à répondre très vite à la question :

> « Est-ce que ces objets pourraient au moins être proches ? »

Deux sphères de centres \(C_A\) et \(C_B\), et de rayons \(r_A\) et \(r_B\), peuvent se toucher si :

$$
\lVert C_B-C_A \rVert \le r_A+r_B
$$

Le calcul compare souvent les carrés des distances pour éviter une racine carrée.

Dans le projet, la classe [`ConvexHull`](./ConvexHull.pde) conserve :

- `localBoundingCenter` : centre de la sphère en espace local;
- `boundingRadius` : rayon suffisant pour contenir tous les sommets.

[`BroadPhase`](./BroadPhase.pde) transforme ce centre en coordonnées monde à chaque étape.

### 3.2 Arbre k-d

Un **arbre k-d** découpe l'espace en régions. Les objets sont placés dans les feuilles de cet arbre selon leurs coordonnées.

Ainsi, seuls les objets présents dans des régions proches sont comparés. Les paires produites par cette étape sont appelées :

- `potentialContacts` pour les paires objet-objet;
- `planeContacts` pour les couples objet-plan.

**Point important :** la phase large peut produire un candidat qui n'est finalement pas en collision. Elle doit éviter les faux négatifs, c'est-à-dire ne manquer aucun contact possible.

---

## 4. L'enveloppe convexe

### 4.1 Qu'est-ce qu'une enveloppe convexe ?

L'enveloppe convexe est la plus petite forme convexe contenant tous les points d'un objet.

Une forme est **convexe** si le segment reliant deux points quelconques de cette forme reste entièrement à l'intérieur.

Exemples :

- un cube est convexe;
- une sphère est convexe;
- un triangle est convexe;
- une forme avec un grand creux intérieur n'est pas convexe.

Pour un objet complexe comme `GraphBody`, le programme enveloppe ses nœuds dans une forme convexe. Les concavités internes ne sont donc pas conservées.

Cette simplification est intentionnelle : le SAT comme la programmation linéaire géométrique travaillent naturellement sur des polyèdres convexes.

### 4.2 Forme conservée par une enveloppe

Une `ConvexHull` contient :

- `vertices` : les sommets;
- `faces` : les polygones de surface;
- `edges` : les arêtes;
- `uniqueFaceNormals` : les directions distinctes des normales des faces;
- `uniqueEdgeDirs` : les directions distinctes des arêtes;
- une sphère englobante.

Les normales et directions sont dédupliquées au signe près. Par exemple, les directions \(+\vec x\) et \(-\vec x\) décrivent le même axe pour le SAT. La branche LP réutilise directement les faces et leurs normales.

### 4.3 Construction d'une enveloppe 3D

Dans [`ConvexHull.pde`](./ConvexHull.pde), une face est découverte à partir d'un plan défini par trois points.

Un plan est une face d'enveloppe si **tous les autres points se trouvent du même côté de ce plan**.

Les étapes principales sont :

1. retirer les points trop proches considérés comme identiques;
2. détecter les cas trop petits ou plans;
3. essayer les plans formés par des triplets de points;
4. conserver uniquement les plans qui portent la forme à l'extérieur;
5. orienter leur normale vers l'extérieur;
6. trier les points coplanaires autour du centre de la face;
7. construire les sommets, arêtes et normales utilisés ensuite par la méthode choisie.

Cette méthode est simple à expliquer et bien adaptée au nombre limité de points utilisé par le projet.

### 4.4 Cas particulier : la forme plane

Un `TriangleBody` n'a pas d'épaisseur. Son nuage de points est donc plan.

Dans ce cas, le programme utilise une variante 2D du calcul d'enveloppe, puis crée deux faces opposées autour du même polygone :

- une face dans un sens;
- une face dans l'autre sens.

Cela permet au triangle de passer dans le même système de collision que les objets 3D.

### 4.5 Construction selon le type d'objet

| Objet | Points fournis à l'enveloppe |
|---|---|
| `SquareBody` | Les 8 coins autour de `geometricCenter` |
| `TriangleBody` | Les 3 sommets |
| `cylenderBody` | 16 points sur le haut et 16 points sur le bas |
| `GraphBody` | Les `localPos` de tous les nœuds |

Le cylindre est donc approximé par un prisme à 16 côtés. Plus le nombre de côtés est grand, plus l'approximation est précise, mais plus les calculs coûtent cher.

### 4.6 Mise en cache

La forme locale d'un objet ne change pas lorsqu'il se déplace. Il serait inutile de reconstruire son enveloppe à chaque image.

[`RigidBody.getCollisionHull()`](./RigidBody.pde) construit donc l'enveloppe paresseusement :

- si elle existe déjà, elle est réutilisée;
- sinon, elle est construite une seule fois.

Lorsque la distribution de masse ou la forme change, `refreshInertia()` invalide ce cache.

---

## 5. Collision entre un objet et un plan

Le projet représente les murs par un **plan infini** :

- une normale unitaire \(\vec n\);
- un point \(P\) appartenant au plan.

Pour un sommet \(Q\) de l'objet, la distance signée au plan est :

$$
t = \vec n \cdot (Q-P)
$$

### Interprétation du signe

- \(t > 0\) : le point est du côté libre du plan;
- \(t = 0\) : le point est sur le plan;
- \(t < 0\) : le point a traversé le plan.

Pour un point pénétrant dans le plan :

$$
\text{pénétration} = -t
$$

Le point le plus proche sur le plan est obtenu par projection :

$$
R = Q - t\vec n
$$

### Exemple simple

Supposons qu'un coin de boîte soit 5 unités sous le sol :

```text
t = -5
pénétration = 5
```

Le point de contact est remonté de 5 unités sur le plan :

```text
R = Q + 5 × normale_du_sol
```

Dans [`hullAndPlane`](./CollisionDetector.pde), les sommets sont transformés de l'espace local vers l'espace monde. Chaque sommet avec \(t < 0\) crée un `Contact`.

Dans un test simple, les quatre coins inférieurs d'une boîte traversant un sol de 5 unités produisent quatre contacts, tous situés sur le plan.

---

## 6. Le théorème des axes séparateurs

Le SAT est utilisé pour les collisions entre deux enveloppes convexes.

### 6.1 Intuition visuelle

Imaginez que les deux objets projettent une ombre sur une ligne.

- Si les deux ombres **ne se touchent pas**, les objets sont séparés.
- S'il existe au moins un axe où les ombres ne se touchent pas, il n'y a pas de collision.
- Si les projections se chevauchent sur **tous les axes requis**, les objets se touchent ou se pénètrent.

La propriété importante est :

> Deux formes convexes disjointes possèdent toujours au moins un axe qui les sépare.

### 6.2 Projection sur un axe

Pour chaque sommet, le programme calcule :

$$
p = \vec v \cdot \vec a
$$

Le minimum et le maximum de ces valeurs donnent l'intervalle projeté de l'objet.

Pour A :

$$
[min_A, max_A]
$$

Pour B :

$$
[min_B, max_B]
$$

Le chevauchement est :

$$
\min(max_A-min_B,\ max_B-min_A)
$$

Si ce résultat est inférieur ou égal à zéro, les objets sont séparés et le test peut s'arrêter immédiatement.

### 6.3 Quels axes faut-il tester en 3D ?

Pour deux polyèdres convexes, le projet teste trois familles d'axes :

1. les normales des faces de A;
2. les normales des faces de B;
3. les produits vectoriels de chaque direction d'arête de A avec chaque direction d'arête de B.

Pourquoi les produits vectoriels ? Un produit vectoriel entre deux arêtes fournit une direction perpendiculaire aux deux. Cette direction permet de reconnaître les contacts arête contre arête.

La déduplication évite de refaire le même calcul pour des axes parallèles.

Pour une boîte, les 6 normales de faces se réduisent à 3 axes, et les 12 arêtes se réduisent à 3 directions. Le test devient alors le test OBB classique de 15 axes :

$$
3 + 3 + (3 \times 3) = 15
$$

### 6.4 Axe de pénétration minimale

La collision peut être confirmée tout en donnant une information utile : parmi tous les chevauchements testés, l'axe avec le **plus petit chevauchement positif** est retenu.

Il fournit :

- la normale de collision;
- la profondeur approximative de pénétration.

La normale est ensuite orientée de B vers A. Le corps A sera donc poussé dans cette direction, tandis que le corps B sera poussé dans la direction opposée.

[`hullAndHull`](./CollisionDetector.pde) réalise ce calcul.

---

### 6.5 Alternative par programmation linéaire

La branche LP est volontairement différente du SAT :

- elle ne parcourt pas les axes de séparation;
- elle ne calcule pas le chevauchement de tous les intervalles;
- elle résout directement une question de faisabilité géométrique.

#### Formulation

Chaque face d'une enveloppe est un demi-espace :

$$
\vec n_i \cdot \vec x \le d_i
$$

Un point commun aux deux objets doit respecter simultanément toutes les faces de A et toutes les faces de B. Le programme ajoute une variable de marge \(r\) :

$$
\begin{aligned}
\max\;& r \\
\text{sous}&\ \vec n_i \cdot \vec p + r \le d_i
\quad \text{pour chaque face de A et B}
\end{aligned}
$$

Intuitivement, le système cherche la plus grosse boule qui entre dans l'intersection des deux corps.

- le programme est **infaisable** : les objets sont séparés;
- le programme est faisable et \(r > 0\) : leurs volumes se recouvrent;
- \(r = 0\) : ils sont au contact sur une surface, une arête ou un point.

Le point optimal \(p\) devient un témoin commun placé dans l'intersection. Les faces actives, c'est-à-dire celles qui touchent la boule optimale, servent à choisir une normale de collision vers `bodyA`.

La profondeur de translation est ensuite calculée uniquement sur cette normale sélectionnée par le LP. Cette projection ne teste pas une liste d'axes : elle ne remplace donc pas le programme linéaire par un SAT.

#### Pourquoi un simplexe en deux phases ?

| Méthode | Avantage | Inconvénient avec ce projet | Décision |
|---|---|---|---|
| **Fourier-Motzkin** | Correspond directement aux idées du PDF | Le nombre d'inégalités peut croître très vite pendant l'élimination | Écarté |
| **Points intérieurs** | Très bon pour de grands problèmes | Initialisation et calculs plus lourds qu'un petit modèle géométrique 3D | Écarté |
| **Simplexe en deux phases** | Tableau compact et contraintes de la forme \(\le\) | Plusieurs pivots peuvent être nécessaires | **Choisi** |

Le simplexe est la meilleure option pour les paramètres actuels :

- la dimension du modèle est seulement \(x,y,z,r\);
- le nombre de faces reste faible, même pour le cylindre à 16 côtés;
- le solveur standard n'utilise que 7 variables non négatives après le découpage du point en coordonnées positives et négatives;
- aucun état global ni une matrice de grande taille ne doit être conservé;
- le résultat fournit directement le témoin \(p\) et les contraintes actives.

La phase 1 cherche une solution faisable. La phase 2 maximise ensuite la marge \(r\).

[`LinearProgramming.pde`](./LinearProgramming.pde) contient le solveur et la construction du programme.

#### Limite de la branche LP

Le SAT génère naturellement plusieurs contacts de face. Le LP résout d'abord un problème global et produit donc un seul témoin par paire. Il reste compatible avec `ContactResolver`, mais son manifold est moins détaillé.

---

## 7. Du résultat booléen au point de contact

Le SAT ou le programme linéaire répond à la question :

> « Les deux volumes se chevauchent-ils, et dans quelle direction ? »

Mais la résolution physique a aussi besoin d'un point de contact. Le programme distingue deux cas.

### 7.1 Contact face contre face, face contre arête ou face contre sommet

Lorsqu'un axe provenant d'une face donne le meilleur résultat :

1. le programme choisit une face de référence;
2. il choisit la face incidente de l'autre corps;
3. il transforme les deux polygones en espace monde;
4. il découpe le polygone incident à l'intérieur des côtés de la face de référence;
5. il conserve les sommets qui se trouvent réellement derrière le plan;
6. il crée un ou plusieurs `Contact`.

La découpe polygonale est une variante de l'algorithme de **Sutherland-Hodgman**.

Un contact face contre face peut donc produire plusieurs points. Une boîte reposant à plat sur une autre peut avoir un contact en quatre zones différentes.

Pour garder la simulation stable et limiter le coût, le programme conserve au maximum les quatre contacts les plus profonds.

### 7.2 Contact arête contre arête

Lorsqu'un axe issu de deux arêtes est nettement meilleur :

1. les arêtes supportant la collision sont trouvées;
2. les deux points les plus proches sur les segments sont calculés;
3. le point de contact est placé au milieu de ces deux points.

Ce cas est important pour les formes qui tournent : deux boîtes peuvent se toucher par leurs arêtes sans qu'une face soit vraiment parallèle à l'autre.

### 7.3 La structure `Contact`

Un contact contient toute l'information nécessaire au solveur :

- `bodyA` et `bodyB`;
- le point de contact en espace monde;
- la normale;
- la pénétration;
- la restitution;
- le frottement.

Pour un plan fixe, `bodyB` vaut `null`, ce qui représente une masse infinie.

Les valeurs de restitution et de frottement viennent de la table [`PhysicsMaterials`](./Materials.pde).

---

## 8. Résolution de collision

La détection indique ce qui se touche. La résolution décide comment les objets réagissent.

Le fichier [`ContactResolver.pde`](./ContactResolver.pde) procède en deux parties.

### 8.1 Vitesse relative au point de contact

Le mouvement du point de contact dépend de deux composantes :

- la vitesse du centre de masse;
- la vitesse créée par la rotation autour de ce centre.

Pour un vecteur \(\vec r\) entre le centre de l'objet et le point de contact :

$$
\vec v_{contact} = \vec v_{centre} + \vec \omega \times \vec r
$$

Le mouvement relatif est ensuite projeté sur la normale :

$$
v_n = (\vec v_A-\vec v_B)\cdot\vec n
$$

Si \(v_n \ge 0\), les objets s'éloignent déjà. Aucun nouvel impulsion normal n'est nécessaire.

Si \(v_n < 0\), ils se rapprochent ou s'enfoncent davantage : une impulsion est appliquée.

### 8.2 Impulsion normale

Une impulsion change instantanément la quantité de mouvement :

$$
\Delta \vec v = \frac{\vec J}{m}
$$

L'implémentation utilise une masse inverse :

$$
m^{-1}
$$

Cette convention simplifie la gestion des objets fixes. Un mur possède une masse inverse nulle et ne bouge pas.

Le calcul tient aussi compte de l'inertie en rotation. C'est pourquoi un coup appliqué loin du centre peut faire tourner un objet.

`applyImpulseAtPoint()` fait exactement deux choses :

1. modifier la vitesse linéaire;
2. modifier le moment angulaire à partir de \(\vec r \times \vec J\).

### 8.3 Restitution

La restitution, souvent notée \(e\), contrôle le rebond :

- proche de 0 : faible rebond;
- proche de 1 : rebond énergique.

Pour éviter que les objets ne vibrent au repos, le solveur annule la restitution lorsque la vitesse de fermeture est très faible.

### 8.4 Frottement

Le mouvement tangentiel au contact est la partie du mouvement qui glisse le long de la surface :

$$
\vec v_t = \vec v_{rel} - v_n\vec n
$$

Le solveur applique une impulsion dans cette direction pour réduire le glissement.

Cette impulsion est limitée par le modèle de Coulomb :

$$
|J_t| \le \mu |J_n|
$$

Le coefficient \(\mu\) provient du couple de matériaux des deux objets.

### 8.5 Plusieurs passes

Un contact corrigé peut rendre nécessaire une correction sur un autre. Le solveur répète donc la résolution des vitesses jusqu'à six fois.

Cette méthode est dite **séquentielle** : les contacts sont traités l'un après l'autre.

### 8.6 Correction de pénétration

Même si les vitesses sont corrigées, les objets peuvent déjà se recouvrir légèrement.

Le solveur déplace donc leur position dans la direction opposée à la pénétration.

Trois paramètres évitent une correction excessive :

- `penetrationSlop = 0.01` : tolère les très petites pénétrations;
- `positionPercent = 0.85` : corrige seulement une partie de la distance;
- un cumul des déplacements déjà appliqués évite de corriger quatre fois la même face.

La correction est pondérée par les masses inverses. Un objet léger bouge plus qu'un objet lourd. Un mur fixe ne bouge pas.

`moveSilently()` déplace le corps sans modifier sa vitesse ni l'historique de l'intégration.

---

## 9. Le parcours complet d'une image

La fonction [`arenaPhysicsStep`](./CollisionArena.pde) montre l'ordre de calcul :

```text
1. Appliquer les forces et intégrer le mouvement
2. Mettre à jour les sphères englobantes
3. Reconstruire l'arbre k-d
4. Produire les paires candidates
5. Tester chaque objet avec les plans
6. Tester chaque paire avec la méthode sélectionnée, SAT ou LP
7. Construire les points de contact
8. Appliquer les impulsions et le frottement
9. Corriger les positions pénétrantes
10. Afficher les corps, enveloppes et contacts
```

Le même résultat est conservé dans :

```text
lastCollisionData
```

Il sert notamment à dessiner les points de contact et les normales.

---

## 10. Les responsabilités des principaux fichiers

| Fichier | Responsabilité |
|---|---|
| [`BoundingSphere.pde`](./BoundingSphere.pde) | Définit une sphère, teste le chevauchement entre sphères et la proximité avec un plan |
| [`KdTree.pde`](./KdTree.pde) | Découpe l'espace et collecte les paires candidates |
| [`BroadPhase.pde`](./BroadPhase.pde) | Met à jour les sphères et coordonne la phase large |
| [`RigidBody.pde`](./RigidBody.pde) | Stocke le mouvement, la rotation, l'inertie et le cache d'enveloppe |
| [`ConvexHull.pde`](./ConvexHull.pde) | Construit les enveloppes convexes et leurs données géométriques |
| [`CollisionDetector.pde`](./CollisionDetector.pde) | Réalise les tests objet-plan et objet-objet, puis crée les contacts |
| [`LinearProgramming.pde`](./LinearProgramming.pde) | Contient le simplexe en deux phases et la détection objet-objet sans SAT |
| [`ContactResolver.pde`](./ContactResolver.pde) | Calcule les impulsions, la friction et la correction de position |
| [`Materials.pde`](./Materials.pde) | Fournit la restitution et les coefficients de frottement |
| [`CollisionArena.pde`](./CollisionArena.pde) | Assemble et visualise tout le système |
| [`CollisionBenchmark.pde`](./CollisionBenchmark.pde) | Exécute côte à côte deux simulations SAT et LP |
| [`NarrowPhaseTests.pde`](./NarrowPhaseTests.pde) | Vérifie les enveloppes, les deux méthodes, les plans et la résolution |

---

## 11. Exemple complet : une boîte touche le sol

Voici ce qui se passe lorsqu'une boîte tombe sur le sol.

### Étape 1 : mouvement

L'intégrateur déplace la boîte et sa rotation selon sa vitesse et les forces appliquées.

### Étape 2 : phase large

La sphère englobante touche le plan du sol. La paire boîte-sol devient une candidate.

### Étape 3 : phase restreinte

Chaque sommet de l'enveloppe est testé. Les sommets situés sous le sol donnent une distance négative.

### Étape 4 : création des contacts

Pour chaque sommet pénétrant :

- la profondeur vaut \(-t\);
- le point de contact est projeté sur le sol;
- la normale du contact pointe vers l'intérieur de l'arène.

### Étape 5 : résolution des vitesses

Si la boîte descend, le produit scalaire de sa vitesse relative avec la normale est négatif.

Le solveur applique donc une impulsion vers le haut.

Si le contact est décentré :

- la vitesse linéaire change;
- une vitesse angulaire apparaît ou change aussi.

### Étape 6 : correction

La boîte est légèrement remontée pour réduire sa pénétration dans le sol.

### Étape 7 : résultat visible

La boîte rebondit, ralentit son glissement et peut tourner en fonction du point où elle a touché le sol.

---

## 12. Comparaison des méthodes disponibles

| Méthode | Avantage | Limite dans le projet | Décision |
|---|---|---|---|
| Distance point-plan | Simple et directe | Utile seulement pour les plans | Utilisée |
| SAT symétrique pour boîtes | Rapide, au plus 15 axes | Ne gère pas les autres formes | Inclus automatiquement par la version générale |
| SAT pour polyèdres convexes | Rapide, fournit un manifold détaillé | Teste potentiellement de nombreux axes | Utilisée comme référence |
| LP : boule inscrite maximale | Une seule formulation, témoin spatial clair, aucune liste d'axes SAT | Un seul contact global et solveur plus général | Implémentée pour comparaison |
| Fourier-Motzkin | Élimine symboliquement des variables | Explosion possible du nombre d'inégalités | Non utilisée |

Le SAT général est le meilleur compromis ici parce qu'il :

- fonctionne avec toutes les formes convexes du projet;
- fournit une profondeur de pénétration;
- fournit une direction de correction;
- peut être complété par le découpage de polygones pour obtenir les points de contact.

La version LP n'est pas un SAT déguisé. Elle cherche directement un point commun \(p\) avec une marge maximale \(r\). L'absence de solution remplace l'axe séparateur; une solution remplace le résultat d'intersection.

La scène `SAT vs LP Benchmark` compare deux phases restreintes complètes en conservant identiques :

- les corps;
- l'intégrateur;
- la phase large;
- les matériaux;
- le solveur d'impulsions.

---

## 13. Visualisation et interaction

L'arène permet d'observer les différentes étapes :

- `[K]` : afficher ou cacher l'arbre k-d;
- `[B]` : afficher ou cacher les sphères englobantes;
- `[H]` : afficher ou cacher les enveloppes et les points de contact;
- `[O]` : passer des formes mixtes aux boîtes uniquement;
- `[G]` : activer ou désactiver la gravité;
- `[P]` : mettre la simulation en pause;
- `[X]` : basculer entre l'affichage minimal et l'affichage détaillé;
- `[L]` : basculer entre SAT et programmation linéaire.

Les points jaunes représentent les contacts. Les segments rouges indiquent les normales.

Le bouton **SAT vs LP Benchmark** du menu principal ouvre deux mondes déterministes côte à côte. La scène affiche le temps moyen du narrow phase, les contacts moyens, le nombre de paires candidates et le rapport `LP / SAT`.

Avec 512 corps, l'affichage minimal est activé par défaut. Il représente chaque corps par un point coloré selon son état de phase large : magenta pour une collision objet-objet possible, orange pour un contact de mur possible et jaune-vert sinon. Il saute les modèles détaillés, les indicateurs de centre de masse, les sphères, les enveloppes et les contacts. L'arbre k-d peut être ajouté indépendamment avec `[K]`. Les calculs physiques restent identiques.

Pour une présentation, une bonne démonstration est :

1. montrer uniquement les sphères;
2. activer l'arbre k-d;
3. afficher les enveloppes;
4. lancer un objet;
5. laisser les contacts apparaître;
6. expliquer un contact au sol puis un contact entre deux corps.

---

## 14. Tests importants

[`NarrowPhaseTests.pde`](./NarrowPhaseTests.pde) vérifie notamment :

1. qu'une boîte possède bien 8 sommets, 6 faces et 12 arêtes;
2. que ses axes redondants sont dédupliqués;
3. que le triangle est traité comme une enveloppe plane;
4. que les points de tous les motifs `GraphBody` restent dans l'enveloppe;
5. que le cylindre utilise bien 32 sommets;
6. qu'une boîte sous le sol produit les bons points de contact;
7. qu'une séparation est rejetée et qu'une pénétration est détectée;
8. qu'une collision excentrée produit une vitesse angulaire;
9. que la correction diminue la pénétration;
10. qu'une simulation de formes mixtes reste finie après plusieurs pas physiques;
11. que le programme linéaire sépare les boîtes éloignées et détecte les boîtes superposées;
12. que les deux mondes du benchmark résolvent leurs contacts sans valeur infinie ou invalide.

Ces tests couvrent les erreurs les plus probables :

- mauvais sens d'une normale;
- mauvais calcul de projection;
- enveloppe incomplète;
- contact manquant;
- pénétration non corrigée;
- absence de rotation après un choc excentré.

---

## 15. Limites actuelles

Cette implémentation est suffisante pour le projet, mais elle repose sur des compromis :

- les formes concaves sont remplacées par leur enveloppe convexe;
- le cylindre est approximé par un prisme;
- les triangles ont une épaisseur nulle et nécessitent une gestion plane particulière;
- un maximum de quatre contacts est conservé pour une paire;
- l'enveloppe est reconstruite seulement quand la géométrie change;
- la construction par plans est volontairement simple et convient au petit nombre de points;
- la branche LP produit un seul contact par paire, contrairement au manifold SAT;
- les temps du benchmark incluent aussi les allocations, l'échauffement du JIT et les particularités de la machine;
- la détection est discrète : une collision rapide peut être manquée entre deux images si un objet saute complètement à travers un mur ou un autre objet.

La dernière limite est la raison pour laquelle les simulations rapides utilisent parfois une **détection continue**, qui cherche le premier instant d'impact entre deux positions. Ce mécanisme n'est pas utilisé ici.

---

## 16. Trame conseillée pour une présentation

### Introduction — 1 minute

- Présenter le problème : détecter rapidement, puis réagir physiquement.
- Montrer la séparation phase large / phase restreinte / résolution.

### Phase large — 2 minutes

- Montrer la sphère autour d'un objet.
- Expliquer pourquoi comparer toutes les paires serait trop coûteux.
- Montrer l'arbre k-d qui sélectionne les candidats.

### Géométrie — 3 minutes

- Expliquer l'enveloppe convexe avec un dessin d'une forme creuse et de son contour.
- Expliquer pourquoi chaque type d'objet est converti en sommets, faces et arêtes.
- Montrer `[H]` dans l'application.

### Collision avec un plan — 2 minutes

- Écrire \(t=\vec n\cdot(Q-P)\).
- Interpréter les trois signes.
- Expliquer la projection \(R=Q-t\vec n\).
- Relier cela aux quatre coins d'une boîte sous le sol.

### SAT — 4 minutes

- Utiliser l'image des ombres projetées.
- Montrer un axe qui sépare deux rectangles.
- Montrer ensuite que des ombres se chevauchent sur tous les axes.
- Présenter les trois familles d'axes.
- Expliquer le cas des 15 axes d'une boîte.

### LP — 3 minutes

- Présenter l'idée de la plus grande boule contenue dans l'intersection.
- Montrer les contraintes \(\vec n_i\cdot\vec p+r\le d_i\).
- Expliquer que le simplexe cherche un témoin sans énumérer les axes SAT.
- Afficher la scène de benchmark.

### Contacts et réaction — 4 minutes

- Faire la distinction entre « collision détectée » et « point de contact ».
- Montrer la différence entre contact de face et contact d'arête.
- Expliquer la normale, la pénétration, la restitution et le frottement.
- Montrer qu'un contact hors-centre provoque une rotation.

### Résultats et limites — 2 minutes

- Montrer les tests.
- Expliquer le compromis convexité/performance.
- Mentionner l'absence de détection continue comme limite connue.

---

## 17. Glossaire

| Terme | Définition simple |
|---|---|
| **Axe séparateur** | Direction sur laquelle les projections de deux objets ne se touchent pas |
| **Enveloppe convexe** | Plus petite forme convexe contenant tous les points d'un objet |
| **Espace local** | Coordonnées attachées à un corps |
| **Espace monde** | Coordonnées globales de la scène |
| **Manifold de contact** | Ensemble des points de contact d'une même collision |
| **Normale** | Direction perpendiculaire à une surface |
| **OBB** | Boîte orientée, qui peut être tournée |
| **Pénétration** | Distance sur laquelle deux objets se superposent |
| **Phase large** | Filtrage rapide des paires lointaines |
| **Phase restreinte** | Test géométrique précis des candidats |
| **Projection** | Représentation d'un point ou d'une forme sur un axe |
| **Restitution** | Quantité de rebond conservée après un choc |
| **SAT** | Théorème permettant de séparer des formes convexes par une projection |
| **Simplexe** | Algorithme qui optimise une fonction linéaire sous contraintes linéaires |
| **Sphère englobante** | Sphère approximative utilisée pour rejeter rapidement les paires éloignées |

---

## 18. Résumé final

L'implémentation suit une chaîne claire :

```text
Objet graphique
    -> points locaux
    -> enveloppe convexe
    -> sphère englobante
    -> paires candidates
    -> SAT ou programme linéaire
    -> normale + pénétration
    -> points de contact
    -> impulsions + rotation
    -> frottement + correction
```

Le point essentiel à retenir est que la collision n'est pas traitée par un seul calcul. Le système combine :

- une approximation rapide pour éviter des tests inutiles;
- une géométrie plus précise pour confirmer les collisions;
- une construction de contacts pour connaître le lieu de l'impact;
- un modèle physique pour produire une réaction crédible.

C'est cette séparation des responsabilités qui permet au système de rester à la fois compréhensible, modulaire et suffisamment rapide pour une simulation interactive.
