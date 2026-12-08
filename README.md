# Bulles Studio

Bulles Studio permet de commenter un écran à voix haute et d’entourer ce dont on parle. À la relecture, chaque note apparaît avec sa capture et son passage de transcription. La parole enregistrée sans annotation apparaît comme **Texte libre**.

## Installer sur Mac

[Télécharger Bulles Studio pour Mac Apple Silicon](https://github.com/Steven-Sanseau/bulles/releases/latest) · macOS 15.2 ou ultérieur

Ouvrez le DMG, glissez **Bulles Studio** dans **Applications**, puis lancez l’app. Le DMG est signé et notarisé par Apple.

## Installer sur Windows ou Linux

Dans la [release GitHub](https://github.com/Steven-Sanseau/bulles/releases/latest), téléchargez l’exécutable portable pour Windows x64 ou l’AppImage pour Linux x86-64. Sur Linux, rendez l’AppImage exécutable dans les propriétés du fichier avant de la lancer.

Dans **Réglages → Autorisations**, sélectionnez une entrée et utilisez **Tester le microphone** pour vérifier le signal. Sans microphone disponible, Bulles enregistre l’écran et les annotations. Si un microphone devient disponible pendant la capture, Bulles reprend la voix à partir de sa connexion.

**Transcription** permet de choisir le fournisseur, le modèle et la langue. **Capture** regroupe le zoom, la copie des images et les durées de conservation de l’audio, des captures et des sessions. **Raccourcis** permet d’affecter les commandes au clavier.

Cliquez sur **Nouvelle capture**, puis sur **Stylo** dans le panneau flottant pour entourer un élément. À la relecture, cliquez sur une note ou dans la forme d’onde pour retrouver le passage correspondant. **Découper la vidéo…** et **Exporter la vidéo…** produisent un fichier MP4. **Dossier** ouvre les médias et le document Markdown de la session.

## Enregistrer une première session sur Mac

1. Dans **Réglages → Transcription**, choisissez un fournisseur de transcription et renseignez votre propre clé API. Bulles prend notamment en charge AssemblyAI.
2. Dans **Réglages → Autorisations**, activez le microphone et l’enregistrement de l’écran. L’accessibilité permet notamment d’identifier l’élément annoté et de coller les captures à la suite du texte.
3. Cliquez sur **Nouvelle capture**, commentez votre écran et utilisez **Stylo** pour entourer un élément. Le compteur indique la durée de la capture en cours.
4. Cliquez sur **Arrêter**. Dans la session, utilisez **Espace** pour lire ou mettre en pause et **⌥ ← / ⌥ →** pour passer d’un passage à l’autre. Les repères sur la forme d’onde indiquent les annotations.
5. **Copier la session** copie la transcription et ses captures. Pour partager une vidéo, utilisez **Découper la vidéo…** puis **Exporter la vidéo…**.

## Données et transcription

Les sessions sont enregistrées dans `~/Bulles/`. Chaque dossier contient les données de session, une transcription Markdown et les médias disponibles selon vos réglages de conservation. Le fournisseur de transcription choisi reçoit l’audio pour le convertir en texte. Les clés saisies dans les réglages sont conservées dans le Trousseau macOS.

## Organisation du code

| Répertoire | Rôle |
| --- | --- |
| `Desktop/` | Enregistreur Windows et Linux, interface Electron et paquets x64. |
| `Studio/` | Interface en Roc, navigation, réglages et présentation des passages de transcription. |
| `Sources/Bulles/` | Application macOS en Swift, capture de l’écran et du micro, stylo et presse-papiers. |
| `Sources/BullesCore/` | Modèles de session, segmentation de la parole, fournisseurs de transcription et exports. |
| `Sources/SessionIndex/` | Index des annotations et des horodatages utilisé par Studio. |
| `Tests/` | Tests Swift du cœur métier et de l’intégration macOS. |

### Compiler sur Windows ou Linux

Avec Node.js 24, exécutez `npm ci` puis `npm run package` depuis `Desktop/`. Le paquet de la plateforme courante est écrit dans `Desktop/dist/`.

### Compiler sur Mac

La compilation nécessite Xcode avec le SDK macOS 26, le compilateur Roc compatible avec `roc-ui/build-app` et l’accès au dépôt **roc-ui**, actuellement privé. Le paquet distribué sur GitHub fonctionne indépendamment de cette dépendance de développement.

Le projet Swift attend le checkout de `roc-ui` dans `../roc/roc-ui` par rapport au dépôt Bulles. Avec les dépendances en place, exécutez depuis la racine de Bulles :

```sh
swift test
./scripts/build-studio.sh
```

L’application est produite dans `build/Bulles Studio.app`.
