import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../providers/app_state.dart';
import '../theme/theme.dart';
import '../widgets/channel_grid.dart';
import '../widgets/motion.dart';

class FavouritesScreen extends StatefulWidget {
  const FavouritesScreen({super.key});
  @override
  State<FavouritesScreen> createState() => _FavouritesScreenState();
}

class _FavouritesScreenState extends State<FavouritesScreen> {
  final FocusScopeNode _gridScope = FocusScopeNode(debugLabel: 'favourites-grid');

  @override
  void dispose() {
    _gridScope.dispose();
    super.dispose();
  }

  void _onScopeFocusChange(bool _) {
    if (!mounted) return;
    final state = AppScope.read(context);
    if (!state.isTv) return;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final pf = FocusManager.instance.primaryFocus;
      final lost =
          pf == null ||
          pf is FocusScopeNode ||
          !pf.canRequestFocus ||
          pf.ancestors.any((a) => !a.descendantsAreFocusable);
      if (!lost) return;
      final st = AppScope.read(context);
      if (st.favourites.isEmpty) return;
      final r = ModalRoute.of(context);
      if (r != null && !r.isCurrent) return;
      // This page itself is hidden (excluded) - leave focus alone.
      if (_gridScope.ancestors.any((a) => !a.descendantsAreFocusable)) return;
      for (final node in _gridScope.traversalDescendants) {
        if (node.context == null) continue;
        node.requestFocus();
        return;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final gutter = Tok.gutter(state.isTv);
    final favourites = state.favourites;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(gutter, state.isTv ? 20 : 16, gutter, 0),
          child: const PageTitle('Favourites'),
        ),
        Expanded(
          child: FocusScope(
            node: _gridScope,
            autofocus: false,
            skipTraversal: true,
            onFocusChange: _onScopeFocusChange,
            child: favourites.isEmpty
                ? Notice(
                    icon: CupertinoIcons.heart,
                    text: state.isTv
                        ? 'Hold OK on a channel to add it to favourites.'
                        : 'Long-press a channel to add it to favourites.',
                  )
                : ChannelGrid(
                    channels: favourites,
                    padding: EdgeInsets.fromLTRB(gutter, 16, gutter, 24 + MediaQuery.paddingOf(context).bottom),
                  ),
          ),
        ),
      ],
    );
  }
}
