<img src="assets/banner_1280.png" width="480" alt="Apna TV">

Live Indian TV for Android TV and Android phones, built with Flutter. A personal project, installed as an APK.

- Channels from JioTV (with your own Jio number), Samsung TV Plus, iptv-org and your own M3U playlists
- Works with a TV remote or by touch: home rows, browse, search, favourites, channel numbers (hold a channel to give it your own)
- Quality, audio track, subtitle and screen-fill choices in the player
- TV guide with reminders, a channel list beside the video, last channel (0 on the remote) and a sleep timer
- Hide channels by hand; channels that never play are hidden by themselves
- Kids mode with a PIN
- Backup to a file on phones, or straight to another device on the same Wi-Fi
- The Jio sign-in is kept encrypted on the device and only sent to Jio

JioTV support uses JioTV's private service, not an official one, so it can stop working at any time.

## Screenshots

### Android TV

| | |
| --- | --- |
| ![Home](docs/screenshots/tv-home.jpg) | ![Rows of channels](docs/screenshots/tv-rows.jpg) |
| ![Browse](docs/screenshots/tv-browse.jpg) | ![Player](docs/screenshots/tv-player.jpg) |

### Phone

| Home | Browse | Channel list | Settings |
| --- | --- | --- | --- |
| ![Home](docs/screenshots/phone-home.jpg) | ![Browse](docs/screenshots/phone-browse.jpg) | ![Channel list](docs/screenshots/phone-list.jpg) | ![Settings](docs/screenshots/phone-settings.jpg) |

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

The app is Dart and Flutter, except for a few Android files: the video, updates and backup files.

The icon, the TV banner and the two pictures in `assets/` are drawn from the strokes in `lib/widgets/logo.dart`:
`flutter test tool/make_logo.dart`

## Folders

```
lib/
  main.dart     starts the app
  app.dart      the MaterialApp
  models/       channels, programmes, settings
  providers/    the app's state
  services/     JioTV, the other sources, storage and the video player
  screens/      one file for each screen
  widgets/      cards, buttons, glass, animations
  theme/        colours, shapes and type
assets/         icon, banner and the Inter typeface (SIL Open Font License)
test/           the same folders as lib/
```
