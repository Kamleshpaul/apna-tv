import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;

import '../models/models.dart';
import '../providers/app_state.dart';
import '../services/backup_file.dart';
import '../services/jio/jio_client.dart';
import '../services/net.dart';
import '../services/tv_player.dart' show onDesktop;
import '../services/updater.dart';
import '../theme/theme.dart';
import '../widgets/backup_dialogs.dart';
import '../widgets/code_dialog.dart';
import '../widgets/dialog_buttons.dart';
import '../widgets/form_field.dart';
import '../widgets/glass.dart';
import '../widgets/hidden_dialog.dart';
import '../widgets/jio_sign_in_dialog.dart';
import '../widgets/motion.dart';
import '../widgets/pressable.dart';
import '../widgets/update_dialog.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _opening = Stopwatch()..start();
  final FocusNode _jioFocus = FocusNode(debugLabel: 'jio-button');
  final FocusNode _addFocus = FocusNode(debugLabel: 'add-playlist-button');
  final FocusNode _clearRecentFocus = FocusNode(debugLabel: 'clear-recent-button');
  final FocusNode _clearNumbersFocus = FocusNode(debugLabel: 'clear-numbers-button');
  final FocusNode _clearFavouritesFocus = FocusNode(debugLabel: 'clear-favourites-button');

  @override
  void dispose() {
    _jioFocus.dispose();
    _addFocus.dispose();
    _clearRecentFocus.dispose();
    _clearFavouritesFocus.dispose();
    _clearNumbersFocus.dispose();
    _kidsFocus.dispose();
    super.dispose();
  }

  void _refocus(FocusNode node) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) node.requestFocus();
    });
  }

  Future<bool> _confirm(String title, String message, String confirmLabel) async {
    final result = await showPop<bool>(
      context,
      (context) => AlertDialog(
        title: Text(title),
        content: SizedBox(width: dialogWidth(context), child: Text(message)),
        actions: [
          DialogButtons([
            PillButton(label: 'Cancel', onTap: () => Navigator.of(context).pop(false)),
            PillButton(label: confirmLabel, primary: true, onTap: () => Navigator.of(context).pop(true)),
          ]),
        ],
      ),
    );
    return result ?? false;
  }

  Future<void> _jioSignIn() async {
    await showJioSignIn(context);
    if (mounted) _refocus(_jioFocus);
  }

  Future<void> _jioSignOut() async {
    final ok = await _confirm(
      'Sign out of JioTV?',
      'JioTV channels will disappear until you sign in again.',
      'Sign out',
    );
    if (!mounted) return;
    if (ok) {
      try {
        await AppScope.read(context).jioSignOut();
      } on JioError catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
    if (mounted) _refocus(_jioFocus);
  }

  Future<void> _openAddPlaylist() async {
    await showPop<bool>(context, (context) => const _AddPlaylistDialog());
    if (mounted) _refocus(_addFocus);
  }

  Future<void> _removePlaylist(Playlist playlist) async {
    final label = playlist.name.trim().isNotEmpty ? playlist.name.trim() : playlist.url;
    final ok = await _confirm(
      'Remove playlist?',
      '"$label" will be removed and its channels will disappear.',
      'Remove',
    );
    if (!ok || !mounted) return;
    unawaited(AppScope.read(context).removePlaylist(playlist));
    _refocus(_addFocus);
  }

  Future<void> _clearRecent() async {
    final ok = await _confirm('Clear recent channels?', 'Your recent channels list will be cleared.', 'Clear');
    if (!ok || !mounted) return;
    AppScope.read(context).clearRecent();
    _refocus(_clearRecentFocus);
  }

  Future<void> _clearFavourites() async {
    final ok = await _confirm('Clear favourites?', 'All favourite channels will be removed.', 'Clear');
    if (!ok || !mounted) return;
    AppScope.read(context).clearFavourites();
    _refocus(_clearFavouritesFocus);
  }

  bool _checking = false;

  Future<void> _checkForUpdate(Updater updater) async {
    if (_checking) return;
    setState(() => _checking = true);
    AppUpdate? update;
    var message = 'You have the newest version.';
    try {
      update = await updater.check();
    } catch (e) {
      message = 'Could not look for updates: ${Net.describe(e)}.';
    }
    if (!mounted) return;
    setState(() => _checking = false);
    if (update != null) {
      await showUpdateDialog(context, updater, update);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _clearNumbers() async {
    final ok = await _confirm('Reset channel numbers?', 'Every channel gets back its original number.', 'Reset');
    if (!ok || !mounted) return;
    AppScope.read(context).clearNumbers();
    _refocus(_clearNumbersFocus);
  }

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _checkChannels(AppState state) async {
    final dead = await state.checkChannels();
    if (!mounted) return;
    _say(switch (dead) {
      null => 'No channel answered. Is the internet working?',
      0 => 'Every channel answered.',
      1 => '1 channel does not play.',
      _ => '$dead channels do not play.',
    });
  }

  final FocusNode _kidsFocus = FocusNode(debugLabel: 'kids-button');

  Future<void> _kidsOn() async {
    final state = AppScope.read(context);
    final pin = await askCode(
      context,
      title: 'Kids mode',
      text:
          'Only channels for children will be shown, and Settings will be locked. '
          'Choose a PIN to turn it off with, and remember it.',
      action: 'Turn on',
      check: (_) async => null,
    );
    if (pin != null) state.setKids(true, pin: pin);
    if (mounted) _refocus(_kidsFocus);
  }

  Future<void> _kidsOff() async {
    final state = AppScope.read(context);
    if (await askPin(context, state.settings.pin)) state.setKids(false, pin: '');
    if (mounted) _refocus(_kidsFocus);
  }

  Future<void> _saveBackup(AppState state) async {
    try {
      if (await BackupFile.save(state.settings.toBackup()) && mounted) _say('Backup saved.');
    } on PlatformException catch (e) {
      if (mounted) _say(e.message ?? 'The backup was not saved.');
    }
  }

  Future<void> _openBackup(AppState state) async {
    try {
      final backup = await BackupFile.open();
      if (backup == null || !mounted) return;
      final ok = await _confirm(
        'Use this backup?',
        'Your favourites, numbers and settings here will be replaced.',
        'Use it',
      );
      if (!ok) return;
      unawaited(state.restore(backup));
      if (mounted) _say('Backup restored.');
    } on PlatformException catch (e) {
      if (mounted) _say(e.message ?? 'The backup could not be read.');
    } on FormatException {
      if (mounted) _say('This file is not an Apna TV backup.');
    }
  }

  static const _note = TextStyle(color: Tok.muted, fontSize: 15, height: 1.4);

  /// A sheet of glass with a sign and a name at the top.
  Widget _section(int index, IconData icon, String title, List<Widget> children) => Entrance(
    key: ValueKey(title),
    index: index * 2,
    enabled: _opening.elapsedMilliseconds < 500,
    child: Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Glass(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.16), shape: BoxShape.circle),
                    child: Icon(icon, size: 20, color: Colors.white),
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      title,
                      style: const TextStyle(
                        color: Tok.text,
                        fontSize: 19,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.5,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              ...children,
            ],
          ),
        ),
      ),
    ),
  );

  Widget _playlistRow(AppState state, Playlist playlist) {
    final host = Uri.tryParse(playlist.url)?.host ?? '';
    final name = playlist.name.trim().isNotEmpty ? playlist.name.trim() : (host.isNotEmpty ? host : playlist.url);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Tok.text, fontSize: 16, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 3),
                Text(
                  playlist.url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Tok.muted, fontSize: 13),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          PillButton(label: 'Remove', onTap: () => unawaited(_removePlaylist(playlist))),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final settings = state.settings;
    final gutter = Tok.gutter(state.isTv);
    if (settings.kids) {
      return ListView(
        padding: EdgeInsets.fromLTRB(gutter, state.isTv ? 20 : 16, gutter, 24),
        children: [
          const PageTitle('Settings'),
          const SizedBox(height: 18),
          _section(0, CupertinoIcons.lock_fill, 'Kids mode is on', [
            const Text('Only channels for children are shown. The other settings are locked.', style: _note),
            const SizedBox(height: 14),
            PillButton(
              label: 'Turn off',
              icon: CupertinoIcons.lock_open_fill,
              primary: true,
              focusNode: _kidsFocus,
              onTap: () => unawaited(_kidsOff()),
            ),
          ]),
        ],
      );
    }
    return ListView(
      scrollCacheExtent: const ScrollCacheExtent.pixels(1600),
      padding: EdgeInsets.fromLTRB(gutter, state.isTv ? 20 : 16, gutter, 24 + MediaQuery.paddingOf(context).bottom),
      children: [
        const PageTitle('Settings'),
        const SizedBox(height: 18),
        if (state.jio != null)
          _section(0, CupertinoIcons.device_phone_portrait, 'JioTV', [
            Text(
              state.jioSignedIn
                  ? 'You are signed in. JioTV channels are on Home and in Browse.'
                  : 'Sign in with your Jio number to add JioTV channels.',
              style: _note,
            ),
            const SizedBox(height: 14),
            PillButton(
              label: state.jioSignedIn ? 'Sign out of JioTV' : 'Sign in to JioTV',
              icon: state.jioSignedIn ? CupertinoIcons.square_arrow_left : CupertinoIcons.square_arrow_right,
              primary: !state.jioSignedIn,
              focusNode: _jioFocus,
              onTap: () => unawaited(state.jioSignedIn ? _jioSignOut() : _jioSignIn()),
            ),
          ]),
        _section(1, CupertinoIcons.play_fill, 'Playback', [
          const Text(
            'Default quality',
            style: TextStyle(color: Tok.text, fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final q in Quality.values)
                PillButton(label: q.label, selected: settings.quality == q, onTap: () => state.setQuality(q)),
            ],
          ),
          const SizedBox(height: 6),
          _ToggleRow(
            title: 'Resume last channel',
            subtitle: 'Open the most recent channel when the app starts',
            value: settings.resumeLast,
            onChanged: state.setResumeLast,
          ),
        ]),
        _section(2, CupertinoIcons.antenna_radiowaves_left_right, 'Sources', [
          _ToggleRow(
            title: 'Samsung TV Plus',
            value: settings.samsungEnabled,
            onChanged: (on) => unawaited(state.setSamsungEnabled(on)),
          ),
          _ToggleRow(
            title: 'Free IPTV',
            value: settings.iptvEnabled,
            onChanged: (on) => unawaited(state.setIptvEnabled(on)),
          ),
          _ToggleRow(
            title: 'Hide adult channels',
            subtitle: 'Applies to Free IPTV',
            value: settings.hideAdult,
            onChanged: (on) => unawaited(state.setHideAdult(on)),
          ),
        ]),
        _section(3, CupertinoIcons.music_note_list, 'Playlists', [
          if (settings.playlists.isEmpty)
            const Text('No playlists yet.', style: _note)
          else
            for (final p in settings.playlists) _playlistRow(state, p),
          const SizedBox(height: 12),
          PillButton(
            label: 'Add playlist',
            icon: CupertinoIcons.plus,
            focusNode: _addFocus,
            onTap: () => unawaited(_openAddPlaylist()),
          ),
        ]),
        _section(4, CupertinoIcons.tv_fill, 'Channels', [
          for (final source in Source.values)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      source.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Tok.text, fontSize: 15),
                    ),
                  ),
                  if (state.isLoading(source)) ...[const LiveBars(color: Tok.accent), const SizedBox(width: 8)],
                  Text(_channelCount(state, source), style: const TextStyle(color: Tok.muted, fontSize: 14)),
                ],
              ),
            ),
          const SizedBox(height: 12),
          PillButton(
            label: state.loading ? 'Loading...' : 'Reload channels',
            icon: CupertinoIcons.arrow_clockwise,
            primary: true,
            onTap: () {
              if (!state.loading) unawaited(state.refresh(force: true));
            },
          ),
          if (state.warnings.isNotEmpty) const SizedBox(height: 14),
          for (final w in state.warnings)
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Text(w, style: const TextStyle(color: Tok.muted, fontSize: 13)),
            ),
        ]),
        _section(5, CupertinoIcons.eye_slash_fill, 'Hidden channels', [
          const Text('Hold a channel to hide it. Here you get it back.', style: _note),
          const SizedBox(height: 6),
          _ToggleRow(
            title: "Hide channels that don't play",
            subtitle: 'After failing three times. Until then they are at the end of the list',
            value: settings.hideBroken,
            onChanged: state.setHideBroken,
          ),
          const SizedBox(height: 10),
          ValueListenableBuilder(
            valueListenable: state.checking,
            builder: (context, checking, _) => Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                PillButton(
                  label: checking == null ? 'Check all channels now' : 'Checking... ${(checking * 100).floor()}%',
                  icon: CupertinoIcons.checkmark_shield,
                  onTap: () {
                    if (checking == null) unawaited(_checkChannels(state));
                  },
                ),
                PillButton(
                  label: 'Hidden (${state.hiddenChannels.length + state.brokenChannels.length})',
                  icon: CupertinoIcons.eye,
                  onTap: () => unawaited(showHiddenChannels(context)),
                ),
              ],
            ),
          ),
        ]),
        _section(6, CupertinoIcons.smiley_fill, 'Kids mode', [
          const Text('Only channels for children, until you enter your PIN.', style: _note),
          const SizedBox(height: 14),
          PillButton(
            label: 'Turn on kids mode',
            icon: CupertinoIcons.lock_fill,
            focusNode: _kidsFocus,
            onTap: () => unawaited(_kidsOn()),
          ),
        ]),
        _section(7, CupertinoIcons.arrow_2_circlepath, 'Backup', [
          const Text(
            'Favourites, channel numbers, hidden channels, playlists and settings. '
            'The JioTV sign-in is not part of it.',
            style: _note,
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              PillButton(
                label: 'Send to another device',
                icon: CupertinoIcons.arrow_up_circle,
                onTap: () => unawaited(showSendBackup(context)),
              ),
              PillButton(
                label: 'Get from another device',
                icon: CupertinoIcons.arrow_down_circle,
                onTap: () async {
                  if (await showReceiveBackup(context) && mounted) _say('Backup restored.');
                },
              ),
              // Televisions and computers have no file chooser to do this with.
              if (!state.isTv && !onDesktop) ...[
                PillButton(
                  label: 'Save to a file',
                  icon: CupertinoIcons.doc,
                  onTap: () => unawaited(_saveBackup(state)),
                ),
                PillButton(
                  label: 'Open a file',
                  icon: CupertinoIcons.folder,
                  onTap: () => unawaited(_openBackup(state)),
                ),
              ],
            ],
          ),
        ]),
        _section(8, CupertinoIcons.clock_fill, 'Your channels', [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              PillButton(
                label: 'Clear recent channels',
                focusNode: _clearRecentFocus,
                onTap: () => unawaited(_clearRecent()),
              ),
              PillButton(
                label: 'Clear favourites',
                focusNode: _clearFavouritesFocus,
                onTap: () => unawaited(_clearFavourites()),
              ),
              PillButton(
                label: 'Reset channel numbers',
                focusNode: _clearNumbersFocus,
                onTap: () => unawaited(_clearNumbers()),
              ),
            ],
          ),
        ]),
        if (state.updater case final updater?)
          _section(9, CupertinoIcons.arrow_down_circle_fill, 'App', [
            FutureBuilder(
              future: updater.version,
              builder: (context, version) => Text('Version ${version.data ?? ''}', style: _note),
            ),
            const SizedBox(height: 14),
            PillButton(
              label: _checking ? 'Checking...' : 'Check for updates',
              icon: CupertinoIcons.arrow_clockwise,
              onTap: () => unawaited(_checkForUpdate(updater)),
            ),
          ]),
      ],
    );
  }

  static String _channelCount(AppState state, Source source) {
    final n = state.catalog(source).channels.length;
    return n == 1 ? '1 channel' : '$n channels';
  }
}

class _ToggleRow extends StatelessWidget {
  const _ToggleRow({required this.title, this.subtitle, required this.value, required this.onChanged});
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      label: title,
      selected: value,
      scale: 1,
      glow: false,
      onTap: () => onChanged(!value),
      builder: (context, focused) => Container(
        constraints: const BoxConstraints(minHeight: 56),
        // Room for the line around it that shows where the remote is.
        padding: EdgeInsets.symmetric(vertical: 10, horizontal: AppScope.read(context).isTv ? 14 : 0),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Tok.text, fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 3),
                    Text(
                      subtitle!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Tok.muted, fontSize: 13),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            AnimatedContainer(
              duration: Motion.normal,
              width: 64,
              height: 30,
              decoration: BoxDecoration(
                color: value ? Tok.on : Colors.white.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(16),
              ),
              child: AnimatedAlign(
                duration: Motion.normal,
                curve: Motion.spring,
                alignment: value ? Alignment.centerRight : Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: AnimatedContainer(
                    duration: Motion.normal,
                    width: 38,
                    height: 24,
                    decoration: const ShapeDecoration(color: Colors.white, shape: StadiumBorder()),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AddPlaylistDialog extends StatefulWidget {
  const _AddPlaylistDialog();
  @override
  State<_AddPlaylistDialog> createState() => _AddPlaylistDialogState();
}

class _AddPlaylistDialogState extends State<_AddPlaylistDialog> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _urlController = TextEditingController();
  late final FocusNode _nameFocus;
  late final FocusNode _urlFocus;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameFocus = arrowAwareNode('playlist-name');
    _urlFocus = arrowAwareNode('playlist-url');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !AppScope.read(context).isTv) _urlFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _urlController.dispose();
    _nameFocus.dispose();
    _urlFocus.dispose();
    super.dispose();
  }

  void _submit() {
    final urlText = _urlController.text.trim();
    final uri = Uri.tryParse(urlText);
    final valid = uri != null && (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty;
    if (!valid) {
      setState(() => _error = 'Enter a valid http or https address.');
      return;
    }
    final nameText = _nameController.text.trim();
    final name = nameText.isNotEmpty ? nameText : uri.host;
    unawaited(AppScope.read(context).addPlaylist(Playlist(name: name, url: urlText)));
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add playlist'),
      content: SizedBox(
        width: dialogWidth(context),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _nameController,
              focusNode: _nameFocus,
              textInputAction: TextInputAction.next,
              style: const TextStyle(color: Tok.text, fontSize: 16),
              cursorColor: Tok.accent,
              decoration: fieldDecoration('Name (optional)'),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _urlController,
              focusNode: _urlFocus,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.done,
              style: const TextStyle(color: Tok.text, fontSize: 16),
              cursorColor: Tok.accent,
              decoration: fieldDecoration('Playlist URL', hint: 'https://example.com/channels.m3u'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: const TextStyle(color: Tok.live, fontSize: 14)),
            ],
          ],
        ),
      ),
      actions: [
        DialogButtons([
          PillButton(label: 'Cancel', onTap: () => Navigator.of(context).pop(false)),
          PillButton(label: 'Add playlist', primary: true, onTap: _submit),
        ]),
      ],
    );
  }
}
