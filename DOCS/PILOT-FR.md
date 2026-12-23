# Pilote Kivigi

**Boîte à outils Windows portable pour l'intervention sur poste**

Version du produit : voir `CONFIG/version.json` · Licence : Apache 2.0
Document jumeau en anglais : `DOCS/PILOT-EN.md`

---

## 1. Ce que c'est

Kivigi s'exécute depuis une clé USB et met seize outils à disposition du
technicien devant une machine : santé du poste, disque et SMART, réparation
réseau, posture de sécurité, déploiement logiciel, jonction à l'annuaire,
configuration VPN, instantané avant/après intervention avec script de retour
arrière, rapport d'incident, rapport de parc sur 90 jours, procédures de
remédiation, auto-réparation guidée, et un rapport de conformité par poste.

**Rien ne s'installe sur la machine examinée, rien ne la quitte, et tout
fonctionne hors ligne.** La console et les rapports existent en français et en
anglais (`-Language fr` ou `en`, ou `Language` dans `CONFIG\technician.json`).

### Le rapport de conformité

- **Hygiène ANSSI :** les 42 règles du *Guide d'hygiène informatique* de
  l'ANSSI, en rapport paginé, français ou anglais, avec une page d'attestation
  à signer.
- **Les mêmes constats relus selon NIS2 et ISO/IEC 27001 :**
  les dix points de l'article 21(2) de NIS2, avec les sections du règlement
  d'exécution (UE) 2024/2690, et les 40 mesures de l'annexe A de l'ISO/IEC
  27001:2022 qu'au moins une règle ANSSI étaye. Les 53 autres sont nommées
  comme non couvertes. `-Frameworks none` redonne le rapport ANSSI seul.
  Détails : `DOCS/MULTI-FRAMEWORK.md`.

Le règlement 2024/2690 vise explicitement les fournisseurs de services gérés.
Un infogérant est donc concerné à double titre : pour ses clients, et pour
lui-même.

### Ce qui le distingue

Les outils de terrain répondent *réussi* ou *échoué*. Quand une sonde ne peut
pas s'exécuter, que le matériel est absent ou que la réponse demande un
jugement humain, ils tranchent quand même et passent à la suite.

Kivigi dispose d'un troisième verdict, et c'est la raison de l'utiliser.

| Verdict | Signification |
|---------|---------------|
| **Vérifié** | Le contrôle a été observé directement. |
| **Partiellement vérifié** | La preuve est incomplète : sonde indisponible, matériel absent, ou jugement humain nécessaire. |
| **Hors périmètre** | Ne relève pas de ce qu'un examen de poste peut établir. |

Une machine dépourvue de TPM ne peut pas démontrer une authentification adossée
au matériel. L'annoncer conforme est faux ; l'annoncer non conforme laisse
entendre un défaut qui n'existe pas. Un poste ne passe jamais « conforme »
parce qu'une sonde n'a rien renvoyé.

### Où en est cette discipline aujourd'hui

Le module de conformité l'applique intégralement, sur les 42 règles et dans la
lecture NIS2 / ISO. **Les autres moteurs ne l'appliquent pas encore** : ils
affichent toujours un résultat binaire. Les reprendre sous le même contrat est
prévu, et votre retour détermine dans quel ordre.

---

## 2. Ce que le pilote vous demande

| | |
|---|---|
| **Durée** | Six semaines, sur vos interventions réelles |
| **Volume** | Vingt postes au minimum, chez au moins deux de vos clients. En dessous, la diversité de configurations est trop faible pour rien apprendre |
| **Outils** | Ceux qui vous servent, pas ceux que nous mettons en avant. Si vous n'ouvrez jamais le module de conformité, c'est un résultat, pas un échec du pilote |
| **Rapport client** | Si la conformité fait partie de vos prestations : au moins un rapport ANSSI + NIS2/ISO remis à un client. Un rapport qui satisfait son auteur et un rapport qui résiste à l'examen d'un client sont deux choses différentes |
| **Retour** | Un point à mi-parcours (20 min) et un questionnaire final (15 min). Les questions sont en section 6 |
| **Engagement** | Aucun : ni exclusivité, ni suite obligatoire, ni communication publique. Vous arrêtez quand vous voulez, sans motif |

---

## 3. Ce que vous obtenez

- **Le produit complet**, sans bridage. Il est sous Apache 2.0 : vous pouvez
  déjà l'utiliser commercialement, y compris pour facturer vos prestations. Ce
  que le pilote ajoute, c'est l'accès direct à l'auteur.
- **Un support nominatif** par e-mail, sous 48 heures ouvrées.
- **Vos correctifs en priorité** sur le reste de la feuille de route.
- **Vos rapports à vos couleurs, gratuitement :** le nom et la couleur se
  changent dans `CONFIG/brand.json`. La page de provenance mentionne alors que
  le rapport est produit avec Kivigi. L'autotest range le fichier
  modifié sous *Customised files* et déclare toujours la clé
  vérifiée.
- **Votre voix sur l'offre commerciale.** La signature des rapports sous
  l'identité de votre structure sera payante. Son prix et sa forme ne sont pas
  fixés : le pilote sert aussi à les définir avec vous. Les conditions d'un
  usage commercial ultérieur sont dans `COMMERCIAL-LICENSING.md` ; elles ne
  conditionnent pas ce pilote.
- **Vos constats inscrits au journal des modifications**, si vous le souhaitez
  et sous la forme de votre choix, y compris anonymement.

---

## 4. Protocole

1. **Extraire** l'archive de la version sur une clé USB. Aucune installation.
2. **Lancer** `Kivigi-Launcher.ps1` et exécuter l'autotest. Il doit annoncer
   **PRÊT** : il contrôle l'empreinte SHA-256 de chaque fichier livré par
   rapport au manifeste de la version. S'il signale des réserves, envoyez-nous
   cette sortie avant d'aller plus loin ; c'est déjà un résultat du pilote.
3. **Emporter la clé en intervention** pendant six semaines et s'en servir
   partout où elle a sa place. Nous n'imposons pas d'ordre : ce vers quoi vous
   allez spontanément nous en apprend davantage qu'une visite guidée.
4. **Si la conformité vous concerne**, sur chaque poste : collecter avec
   SecurityScan, PCHealth et NetRepair, puis produire le rapport sur ce même
   poste (`Build-ANSSIData.ps1`, puis `Invoke-ANSSIDiagnostic-POC.ps1`).
   Remplir la page d'attestation et remettre le rapport à un client dans vos
   conditions habituelles.

Compter dix à quinze minutes par poste pour la chaîne complète, l'essentiel en
collecte automatique. Les autres outils s'utilisent seuls.

### Un rapport, un poste

Une clé garde les journaux de tous les postes visités. Le rapport
n'utilise que les journaux du poste sur lequel il est produit (le nom
de fichier et le nom d'hôte enregistré doivent correspondre, ainsi que le
numéro de série relevé par PCHealth). Si une sonde n'a pas tourné sur ce
poste, la console affiche **MISSING** et la page de provenance du rapport la
nomme : ses règles ne sont pas vérifiées, et rien n'est repris d'un autre
poste. Relancer la sonde puis régénérer le rapport.

### Confidentialité des données

Diagnostics et rapports sont **entièrement locaux**. Aucune télémétrie. Vous
ne nous transmettez des rapports que si vous le décidez, et anonymisés si vous
le souhaitez.

L'outil comporte aussi des fonctions d'analyse assistée par IA, qui
transmettent un résumé de configuration à un fournisseur externe. **Elles ne
s'activent que si vous configurez vous-même une clé d'API** : sans clé, elles
ne s'exécutent pas. Pour un pilote, nous recommandons de ne pas en configurer.

---

## 5. Ce que le produit n'établit pas

Cette section compte autant que les précédentes. Un pilote qui découvre ces
limites devant un client est un pilote raté.

- **Posture technique, pas conformité.** Aucun audit de poste ne rend une
  organisation conforme à NIS2 ni certifiable ISO/IEC 27001. Le rapport le dit
  en tête de la section concernée : la correspondance est la lecture propre à
  Kivigi, notée par niveau de confiance, pas une table officielle.
- **Ni certification ni qualification ANSSI.** Seule l'ANSSI les délivre. Le
  projet n'a aucune affiliation avec l'ANSSI : ni habilitation, ni partenariat,
  ni agrément. Le *Guide d'hygiène informatique* est un document public ; le
  rapport s'y réfère.
- **Seize règles sur 42 sont hors périmètre par construction** : formation,
  procédures RH, architecture réseau, gouvernance. Un poste seul ne peut pas
  les attester.
- **Le troisième verdict n'est complet que dans le module de conformité.** Les
  autres moteurs affichent toujours un résultat binaire.
- **Un rapport décrit un poste à un instant donné.** Toute modification
  ultérieure de la configuration invalide le constat. Le rapport date chacune
  de ses sources et signale toute collecte de plus de trente jours.
- **Les scripts ne sont pas encore signés** (signature de code prévue dans une
  prochaine version). L'intégrité de la clé se vérifie avec l'autotest, par
  rapport au manifeste de la version.

---

## 6. Le retour attendu

Six questions. Répondez brièvement : court et franc vaut mieux qu'un rapport
d'évaluation.

1. **Quels outils avez-vous réellement utilisés, et lesquels n'avez-vous jamais
   ouverts ?**
   *La question qui compte. Un outil que personne n'ouvre n'existe pas.*
2. L'outil vous a-t-il dit, à un moment, qu'il ne pouvait pas conclure ?
   Cela vous a-t-il aidé, ou agacé ?
3. Qu'avez-vous dû faire avec un autre outil parce que celui-ci ne le faisait
   pas, ou le faisait mal ?
4. Si vous avez remis un rapport de conformité à un client : qu'en a-t-il dit,
   et la lecture NIS2 / ISO a-t-elle aidé la conversation ?
5. Sur vingt interventions, combien de fois auriez-vous repris la clé si elle
   ne vous avait pas été fournie ?
6. Paieriez-vous pour signer les rapports sous votre propre identité ? Combien,
   et pour quels clients ?

Sous la forme qui vous convient : e-mail, document, ou un appel de vingt
minutes si vous préférez.

---

## 7. Contact et suite

Ousman Dorley — <170084095+msdorley@users.noreply.github.com>

Anomalies et demandes : le dépôt du projet, ou l'e-mail direct pendant le
pilote. Code source et documentation : https://github.com/msdorley/kivigi
