<img src="assets/banner_1280.png" width="480" alt="Apna TV">

Live Indian TV for Android TV and Android phones, built with Flutter. A personal project, installed as an APK.

- Channels from JioTV (with your own Jio number), Samsung TV Plus, iptv-org and your own M3U playlists
- Works with a TV remote or by touch: home rows, browse, search, favourites, channel numbers
- Quality, audio track, subtitle and screen-fill choices in the player
- The Jio sign-in is kept encrypted on the device and only sent to Jio

JioTV support uses JioTV's private service, not an official one, so it can stop working at any time.

## Get the APK

Download from [Releases](../../releases):

- `ApnaTV-tv-….apk` for Android TV and boxes (32-bit and 64-bit)
- `ApnaTV-mobile-….apk` for phones (64-bit, smaller)

It is the same app in both; it switches to the remote layout on a TV by itself.

## Build

```
flutter test
flutter build apk --release --target-platform android-arm,android-arm64
```

The app is Dart and Flutter, except for one Android file that shows the video.

The icon, the TV banner and the pictures in `assets/` are drawn from the strokes in `lib/ui/logo.dart`:
`flutter test tool/make_logo.dart`

## Make a release

```
git tag v1.0.1 && git push origin v1.0.1
```

[release.yml](.github/workflows/release.yml) tests, builds both APKs and publishes them. Every push to `main`
also builds them, as downloads on the workflow run.

Android only updates an app signed with the same key. Save yours once as the repository secret
`DEBUG_KEYSTORE_BASE64` (Settings → Secrets and variables → Actions), copied with
`base64 -i ~/.android/debug.keystore | pbcopy`. Without it each build gets a new key, and you have to
uninstall the app before installing the next one.
