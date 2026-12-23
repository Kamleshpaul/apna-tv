import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../models/models.dart';
import '../providers/app_state.dart';
import '../theme/theme.dart';
import '../widgets/channel_grid.dart';
import '../widgets/form_field.dart';
import '../widgets/motion.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});
  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _fieldFocus = arrowAwareNode('search-field');
  Timer? _debounce;
  String _applied = '';
  List<Channel> _results = const [];

  @override
  void initState() {
    super.initState();
    // On phones take focus once so the keyboard opens on arrival; on TV
    // never autofocus (it would open the keyboard uninvited).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !AppScope.read(context).isTv) _fieldFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _fieldFocus.dispose();
    super.dispose();
  }

  /// Whether [query] says enough to look for: two letters, or a channel number.
  static bool _enough(String query) => query.length >= 2 || int.tryParse(query) != null;

  List<Channel> _search(String raw) {
    final q = raw.trim().toLowerCase();
    if (!_enough(q)) return const [];
    final number = int.tryParse(q);
    final state = AppScope.read(context);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final numbered = <Channel>[];
    final starts = <Channel>[];
    final contains = <Channel>[];
    final programme = <Channel>[];
    for (final c in state.channels) {
      final name = c.name.toLowerCase();
      if (number != null && c.number == number) {
        numbered.add(c);
      } else if (name.startsWith(q)) {
        starts.add(c);
      } else if (name.contains(q)) {
        contains.add(c);
      } else {
        final now = c.nowAt(nowMs);
        if (now != null && now.title.toLowerCase().contains(q)) {
          programme.add(c);
        }
      }
    }
    return [...numbered, ...starts, ...contains, ...programme].take(200).toList();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 200), () {
      if (!mounted) return;
      setState(() {
        _applied = value;
        _results = _search(value);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final gutter = Tok.gutter(state.isTv);
    final query = _applied.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(gutter, state.isTv ? 20 : 16, gutter, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const PageTitle('Search'),
              const SizedBox(height: 14),
              TextField(
                controller: _controller,
                focusNode: _fieldFocus,
                onChanged: _onChanged,
                textInputAction: TextInputAction.search,
                style: const TextStyle(color: Tok.text, fontSize: 16),
                cursorColor: Tok.accent,
                decoration: fieldDecoration(
                  null,
                  hint: 'Channel, programme or number',
                ).copyWith(prefixIcon: const Icon(CupertinoIcons.search, color: Tok.muted)),
              ),
            ],
          ),
        ),
        if (!_enough(query))
          const Expanded(
            child: Notice(
              icon: CupertinoIcons.search,
              text: 'Type at least 2 letters, or a channel number.',
            ),
          )
        else if (_results.isEmpty)
          Expanded(
            child: Notice(
              key: const ValueKey('nothing'),
              icon: CupertinoIcons.doc_text_search,
              text: 'No matches for "$query".',
            ),
          )
        else
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(gutter, 14, gutter, 0),
                  child: Text(
                    _results.length == 1 ? '1 result' : '${_results.length} results',
                    style: const TextStyle(color: Tok.muted, fontSize: 14),
                  ),
                ),
                Expanded(
                  child: ChannelGrid(
                    channels: _results,
                    padding: EdgeInsets.fromLTRB(gutter, 10, gutter, 24 + MediaQuery.paddingOf(context).bottom),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
