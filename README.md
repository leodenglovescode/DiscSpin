<img src="docs/images/discspin-icon.png" width="96" height="96" align="right" alt="DiscSpin app icon">

# DiscSpin

DiscSpin plays physical audio CDs on macOS Catalina 10.15 and later. It uses a native classic player on earlier versions of macOS and Liquid Glass on macOS 26 and later. No Homebrew packages or import step are required for playback.

[Download DiscSpin from GitHub Releases](https://github.com/leodenglovescode/DiscSpin/releases/latest). Open the DMG and drag DiscSpin into Applications.

## Screenshots

![DiscSpin player showing the spinning Halocline Relay disc, a nine-track list, and Liquid Glass playback controls](docs/images/tracklist.png)

*The spinning disc and tracklist.*

![DiscSpin player showing a square blue-hour album cover beside a timed lyric view with the active line highlighted](docs/images/lyrics.png)

*The static album cover and synced lyrics.*

These screenshots were captured in the running macOS app. **Halocline Relay**, Vesper Lattice, the track names, and the lyrics were created for the demo, along with the original cover art.

<!-- Demo cover generated with the built-in imagegen tool. Prompt: Generate only a square original fictional album cover image for music app screenshots. Hypnagogic long exposure photograph of an isolated abandoned radio relay pavilion with a small glowing coral window on a dark reflective salt flat at blue hour, with a wide indigo and electric cobalt sky and a thin pale peach horizon. Surreal atmospheric analog film grain, carefully balanced minimalist composition, centered pavilion in middle third clearly readable when square cover is circle-cropped for a CD. Stylish album cover suitable for a fictional electronic ambient release. Full-bleed image, no border. No lettering or typography, no labels, logos, people, real album imagery, or recognizable art. Do not generate UI or a CD mockup. -->

## Build and open

With Xcode 26 or later installed:

```sh
./build-app.sh
open dist/DiscSpin.app
```

The build script assembles the app for the current Mac architecture and uses ad hoc signing by default. You can also open `Package.swift` in Xcode to work on the source.

For builds distributed outside the Mac App Store, sign with a Developer ID Application identity and notarize the signed app before distribution:

```sh
DISCSPIN_DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)" ./build-app.sh release
```

macOS asks for removable-volume access the first time DiscSpin reads a mounted audio CD. Release builds signed with the same Developer ID identity and bundle identifier let macOS recognize the app across updates. Ad hoc development builds can prompt again after changes.

## Build the installer

Install [dmgbuild](https://dmgbuild.readthedocs.io/) in your build environment. Build the universal app, then package it with the Finder background and Applications shortcut:

```sh
DISCSPIN_UNIVERSAL=1 ./build-app.sh release
./build-dmg.sh
```

The disk image and its SHA-256 checksum are written to `dist/`.

## Play a CD

Connect a compatible optical drive and insert a music CD. DiscSpin plays the first track by default as soon as macOS mounts the audio CD. In **DiscSpin → Settings → Playback**, turn off autoplay to load the disc without starting playback. DiscSpin continues watching for CDs while the app is running. To launch it on insertion after quitting, select DiscSpin under **System Settings → CDs & DVDs → When you insert a music CD**. macOS shows that pane when it recognizes an optical drive. On Catalina, CDs & DVDs is in System Preferences.

The toolbar’s disc menu lets you eject, select another mounted CD, refresh the album match, or choose a different release when MusicBrainz returns several. On the right, switch between **Tracklist** and **Lyrics**. Clicking a timed lyric seeks to that line. On the left, choose the spinning CD, a static cover, or the visualizer once revealed in **Settings → Appearance**. Appearance settings also control rotation, rotation speed, the optical reading head, and the window’s glass opacity. The reading head is off by default. You can adjust the lyrics font size and turn off auto-scroll for timed lyrics there.

When macOS routes its media controls to DiscSpin, the keyboard media keys and Control Center can play, pause, and skip tracks.

Use **Shuffle** in the playback controls to play each track once in a randomized order. Set repeat to **Repeat Disc** to cycle through the queue or **Repeat Track** to replay the current track. Next and Previous still navigate the queue in Repeat Track mode.

Turn on **Simulate a real CD player** to model 1× disc rotation. The on-screen disc spins up, the printed artwork blurs as it gains speed, and the disc coasts to a stop when paused. The optional visualizer draws a live waveform whose colored trails expand with bass hits.

In **Settings → Appearance → Background image**, choose an image to show behind the player in fullscreen. Turn on **Also show in windowed mode** to use the same image in both modes. DiscSpin saves a local copy. On macOS 26 and later, the Liquid Glass playback controls pick up the image beneath them.

DiscSpin shows the CD’s lossless stereo format beneath the left panel. Turn it off with **Show audio quality** in Appearance settings.

**Automatically decode HDCD** is on by default in **Settings → Playback**. The HDCD badge beside Lossless glows gold when decoding is active and appears gray when an HDCD signal is detected without active processing.

## Discord Rich Presence

In **DiscSpin → Settings → Playback** (the **Discord** section in classic Settings), enable **Show what I’m listening to on Discord**. It’s off by default. With Discord desktop open and its activity sharing enabled, DiscSpin sends the current track, artist, album, elapsed and total playback timing, and available artwork from the public Cover Art Archive. Pausing, ejecting the disc, or turning off the setting clears the activity.

Official releases include DiscSpin’s Discord Application ID. To enable Discord Rich Presence in a build from source, set `DISCSPIN_DISCORD_APPLICATION_ID` to your application’s public ID when running `./build-app.sh`.

## Local playback API

In **Settings → Playback API**, turn on **Enable local playback API** and copy the endpoint and bearer token. The API is off by default and listens on `127.0.0.1:32180` while DiscSpin is running. Use **Regenerate token** to revoke the previous token.

```sh
curl -H "Authorization: Bearer $DISCSPIN_TOKEN" http://127.0.0.1:32180/v1/playback
```

`GET /v1/playback` returns JSON with `state`, `positionSeconds`, `playbackRate`, and `sampledAtUnixSeconds`. The optional `track` object contains `number`, `title`, `album`, `durationSeconds`, and `artist` when known. The playback state is one of `idle`, `loading`, `stopped`, `paused`, `buffering`, or `playing`. Clients can advance the displayed position by the time since the sample multiplied by `playbackRate`, clamped to the track duration.

When DiscSpin has a loaded cover, the snapshot includes `artworkPath`. Fetch that path on the same address using the same token to get the image bytes. Missing or incorrect tokens receive HTTP 401.

## Providers

- **MusicBrainz** looks for an exact Disc ID first, then compares track layouts. When the same Disc ID appears on both a standalone CD and a set, DiscSpin favors the standalone CD unless the disc’s title matches the set. Use **Choose Pressing** to filter matches by release details such as year and barcode, or paste a MusicBrainz release link or ID to select a matching release. **Settings → Providers → Pressing selection** controls whether to choose automatically or ask about ambiguous matches.
- **Cover Art Archive** supplies album artwork, with a release-group fallback when the exact edition has no cover. Leave the artwork URL blank to disable downloads.
- **LRCLIB** looks up the active track by title, artist, album, and duration when the Lyrics pane is open. When LRCLIB provides word timing, DiscSpin highlights each word as it’s sung. It also supports line-synced and plain lyrics.

In **Settings → Providers**, you can disable metadata or lyrics, or supply the base URL of a compatible server. Enter the base URL without `/ws/2` or `/api`. Public providers use HTTPS. For a self-hosted provider, use HTTPS or an HTTP endpoint permitted by macOS’s local networking policy.

DiscSpin currently uses the audio-CD volume mounted by macOS (`cddafs`). It has no raw-drive fallback for a drive or disc that macOS cannot mount.

## Pressing and artwork cache

DiscSpin remembers the selected pressing, metadata, and cover for each disc table of contents. A remembered pressing is reused on reinsertion, including in **Ask me** mode. Choose **Refresh Album Match** to look up the disc again. In **Settings → Cache**, turn caching off or set the maximum size. The default is 1 GB (1,000 MB), with least recently used entries removed first. DiscSpin stores the entries as JSON in `~/Library/Caches/DiscSpin/Pressings`.

<!-- Installer background created with built-in imagegen. Prompt: Original design background for DiscSpin’s macOS drag-and-drop disk image installer, landscape 16:10. Flat restrained design with deep charcoal and ink-blue gradient illuminated by one clean abstract pair of silvery, indigo and mint diffracted arcs on the far right near the lower edge, suggesting the rim of an optical disc from outside the frame. Fine subtle grain only. Leave the upper left and center quiet, smoothly dark and clear for text and two native Finder icons. No words, numerals, logos, icons, arrow, UI, mockup or operating-system version. Contemporary minimalist graphic design, not photorealistic packaging. -->
