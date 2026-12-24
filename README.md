<img src="assets/banner_1280.png" width="480" alt="Apna TV">

Live Indian TV for Android TV, Android phones, Mac and Windows, built with Flutter. A personal project, installed from
this page and not from a store.

- Channels from JioTV (with your own Jio number), Samsung TV Plus, iptv-org and your own M3U playlists
- Works with a TV remote, by touch or with a mouse: home rows, browse, search and favourites
- TV guide: what is on now and later, on every channel that has a schedule. Choose a later show to be reminded of it
- In the player: a channel list beside the video, last channel, quality, audio track, subtitles, screen fill and a sleep
  timer
- Channel numbers: type one anywhere to open it, or give a channel a number of your own
- Hide channels by hand. Channels that never play are hidden by themselves, and **Settings → Check all channels now**
  finds them at once
- Kids mode with a PIN: only channels for children, and Settings is locked
- Backup of favourites, numbers, playlists and settings: to a file on phones, or straight to another device on the same
  Wi-Fi
- Offers new versions by itself on Android
- Light drawing on televisions, which have slow processors
- The Jio sign-in is kept encrypted on the device and only sent to Jio

### Keys on the remote

| Key | In the player | On the other pages |
| --- | --- | --- |
| Left, Right | previous and next channel | move |
| Down | opens the buttons | move |
| OK, held | | menu of the channel: favourite, number, hide |
| 0–9 | go to that channel | open that channel |
| 0 alone | last channel | |
| Guide (some TVs keep this key for themselves) | channel list | TV guide |

JioTV support uses JioTV's private service, not an official one, so it can stop working at any time.

## Screenshots

### Android TV

| | |
| --- | --- |
| ![Home](docs/screenshots/tv-home.jpg) | ![Rows of channels](docs/screenshots/tv-rows.jpg) |
| ![Browse](docs/screenshots/tv-browse.jpg) | ![Player](docs/screenshots/tv-player.jpg) |
| ![TV guide](docs/screenshots/tv-guide.jpg) | ![Channel list beside the video](docs/screenshots/tv-channels.jpg) |
| ![Kids mode](docs/screenshots/tv-kids.jpg) | ![Menu of a channel](docs/screenshots/tv-hold.jpg) |

### Phone

| Home | Browse | Channel list | Settings |
| --- | --- | --- | --- |
| ![Home](docs/screenshots/phone-home.jpg) | ![Browse](docs/screenshots/phone-browse.jpg) | ![Channel list](docs/screenshots/phone-list.jpg) | ![Settings](docs/screenshots/phone-settings.jpg) |

## Install it on Android

Download from [Releases](../../releases):

- `ApnaTV-tv-….apk` for Android TV and boxes (32-bit and 64-bit)
- `ApnaTV-mobile-….apk` for phones (64-bit, smaller)

It is the same app in both; it switches to the remote layout on a TV by itself. Open the APK on the device and
allow installing from that source when Android asks. Later versions are offered in the app.

## Run it on a Mac

Needs macOS 14 or later, on Apple or Intel.

1. Download `ApnaTV-mac-….zip` from [Releases](../../releases) and double-click it. That gives you **Apna TV**.
2. Drag **Apna TV** into the **Applications** folder.
3. Open it. The first time macOS says that it can't check the app, because it isn't signed with a paid Apple account.
   Click **Done**, not **Move to Trash**.
4. Open **System Settings → Privacy & Security**, scroll down to the line about Apna TV, click **Open Anyway** and enter
   your password.

After that it opens like any other app. If **Open Anyway** isn't there, run this in Terminal and open the app again:

```
xattr -dr com.apple.quarantine "/Applications/Apna TV.app"
```

## Run it on Windows

Needs 64-bit Windows 10 or 11.

1. Download `ApnaTV-windows-….zip` from [Releases](../../releases).
2. Right-click it, choose **Extract All**, and open the **Apna TV** folder that comes out. Don't start the app from inside
   the zip, and keep all files of the folder together.
3. Double-click **my_tv.exe**.
4. If Windows says "Windows protected your PC", click **More info**, then **Run anyway**. This is only asked once.

For an icon on the desktop: right-click `my_tv.exe`, then **Send to → Desktop (create shortcut)**. F11 switches to full
screen.

## Copy-protected channels on Mac and Windows

Some JioTV channels are copy-protected. Android plays them itself. JioTV decides which of them it allows on a computer.

- **Windows** plays them inside the app with Edge's engine, WebView2, which Windows 11 and most Windows 10 computers have.
- **Mac** needs Google Chrome, Microsoft Edge or Brave. The channel opens in a window that lies exactly over the app.

The player there has the same buttons and keys as the app's own. F or a double click fills the screen, Esc goes back.

## New versions on Mac and Windows

New versions are not offered by themselves on Mac and Windows: download the new zip and replace the old app.

## Build

```
flutter test
flutter build apk --release --target-platform android-arm,android-arm64
flutter build macos --release
flutter build windows --release      # on Windows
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
