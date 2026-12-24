<p align="center">
  <img src="Assets/Compas.png" width="112" height="112" alt="Compás app icon">
</p>

<h1 align="center">Compás</h1>

<p align="center">
  Control Spotify from your Mac’s menu bar.
</p>

<p align="center">
  <a href="https://github.com/jsred/compas/releases/latest"><strong>Download for macOS</strong></a>
  · Apple Silicon · macOS 13 or later · <a href="LICENSE">MIT license</a>
</p>

Click the music note to see the current track, artist, and album artwork. Pause playback, skip a track, adjust the volume, or switch playlists without leaving the app you’re working in.

Start with the Spotify desktop app. If you have Spotify Premium, you can also [play music through Soloist](#play-music-without-the-spotify-desktop-app) or [search Spotify](#search-spotify) from the keyboard.

## Get started

1. Open the [latest release](https://github.com/jsred/compas/releases/latest) and download the file ending in `-arm64.zip` under **Assets**.
2. Unzip it, move **Compás.app** to **Applications**, and open it. Look for the music note in the menu bar.
3. Start a song in Spotify on your Mac. Click the music note and try pausing the song. If macOS asks, allow Compás to control Spotify.

The app’s menus are in Spanish. The steps below use the labels you’ll see on screen.

> **First launch** · Compás is ad hoc signed and hasn’t been notarized by Apple. If macOS blocks it, review [Apple’s guidance on opening downloaded apps](https://support.apple.com/en-us/102445). Only proceed if you trust the download.

## Everyday controls

| To do this | In Compás |
| --- | --- |
| Control playback | Use the three center buttons below the artwork to go back, pause or resume, and skip ahead. |
| Adjust volume | Drag the slider below the playback buttons. Click the speaker to mute or restore the volume. |
| Toggle shuffle | Click the crossed arrows on the left. |
| Change repeat mode | Click the looping arrows on the right to cycle through repeat all, repeat one, and off. Without Soloist, the desktop app supports repeat on or off. |
| Save a playlist | Copy its Spotify link, then choose **Playlists → Agregar por enlace…** |
| Play a saved playlist | Open **Playlists** and select a playlist under **Guardadas en Compás**. |
| Remove a saved playlist | Choose **Playlists → Quitar de Compás**. This only removes the local shortcut. |
| Open Compás with the media keys when no player is active | Enable **Opciones → Abrir Compás con teclas multimedia**. This adds a helper that runs at login. |
| Check for updates | Choose **Opciones → Buscar actualizaciones…** and review the available version before installing. |

Spotify disables shuffle and repeat in some contexts, including radio. Compás dims those buttons when Spotify reports they’re unavailable.

Compás checks for updates weekly while running. When a new version is available, Sparkle shows an alert and an arrow appears beside the menu bar icon. You can also check manually at any time. If you choose to install one, the app restarts. **Actualizar Soloist** updates the optional playback engine separately.

## Play music without the Spotify desktop app

[Spotify Soloist](https://developer.spotify.com/personal/documentation/soloist/tutorials/getting-started) turns your Mac into a Spotify Connect device. You’ll need Spotify Premium to create your personal Soloist key.

1. Choose **Opciones → Instalar Soloist**.
2. Get your [Soloist API key](https://developer.spotify.com/dashboard/soloist). In the main Compás menu, choose **Conectar Soloist…** and paste the key.
3. Open Spotify on your phone or computer and select **Compás Mac** in the device picker.

Once connected, you can use the Mac’s media keys to pause, resume, or skip tracks. Compás stores your Soloist key in macOS Keychain.

## Search Spotify

Press <kbd>Control</kbd> + <kbd>Option</kbd> + <kbd>F</kbd> to search for tracks, artists, albums, and playlists. Use ↑ and ↓ to select a result, Return to play it, and Esc to close the search window.

Search uses the [Spotify Web API](https://developer.spotify.com/personal/documentation/web-api/concepts/apps) and requires Spotify Premium. You’ll need a **Client ID** even if you already have a Soloist key.

1. Create a Web API app in the [Spotify Developer Dashboard](https://developer.spotify.com/dashboard).
2. Add `compas-jsred://callback` to **Redirect URIs** and save your changes.
3. In Compás, choose **Buscar en Spotify… → Conectar Spotify…**. Paste the **Client ID** and select **Autorizar**. Keep your Client Secret private.

Artist results play on your active Spotify device. If you use Soloist, select **Compás Mac** in Spotify to hear them on this Mac.

## Build and test

Compás is a native Swift app built with AppKit. To run CI locally on an Apple Silicon Mac, install the Xcode Command Line Tools and run this command from the repository root.

```sh
./ci.sh
```

The script builds `build/Compás.app`, verifies the app and login helper signatures, and runs the tests. The first build downloads a pinned version of [Sparkle](https://sparkle-project.org/) and verifies its SHA-256 checksum.

CI requires 100% line, function, and region coverage for every Swift file in the app and its login helper. Open `build/coverage/html/index.html` to inspect the report.

You can also run `./build.sh` and `./test.sh` separately. The tests use simulated Spotify responses and a temporary library, so you don't need a Spotify account or credentials.

To run CI before every push, enable the Git hook once per clone from the repository root.

```sh
git config --local core.hooksPath .githooks
```

The hook runs `./ci.sh` once per distinct commit at the tip of a branch or tag being pushed. It skips deletions and blocks the push if any check fails. If you have uncommitted changes or push another branch, it tests a temporary copy of the commit.

For a live playback check, run `./verify-live.sh` with **Compás Mac** active, a track with artwork playing, and at least one playlist saved in Compás.

## License

[MIT](LICENSE) © Julian Suarez
