import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../models/models.dart';
import '../providers/app_state.dart';
import '../theme/theme.dart';
import '../widgets/channel_grid.dart';
import '../widgets/glass.dart';
import '../widgets/dialog_buttons.dart';
import '../widgets/motion.dart';
import '../widgets/page_scroll.dart';
import '../widgets/pressable.dart';
import 'guide_screen.dart';

class _Option {
  const _Option(this.value, this.name, this.count);
  final String value;
  final String name;
  final int count;
}

String _fmtCount(int n) {
  final s = n.toString();
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
    buf.write(s[i]);
  }
  return buf.toString();
}

String _categoryOf(Channel c) => c.group.trim().isEmpty ? 'General' : c.group;

class BrowseScreen extends StatefulWidget {
  const BrowseScreen({super.key, this.initialSource, this.sourceRequest = 0});
  final Source? initialSource;

  /// Increment to ask this page to switch to [initialSource] again.
  final int sourceRequest;

  @override
  State<BrowseScreen> createState() => _BrowseScreenState();
}

class _BrowseScreenState extends State<BrowseScreen> {
  Source? _source;
  String _region = '';
  String _category = '';
  bool _samsungDefaultPending = false;
  final FocusNode _regionFocus = FocusNode(debugLabel: 'region-button');
  final _tabFocus = {for (final s in Source.values) s: FocusNode(debugLabel: 'source:${s.name}')};

  /// Puts the remote on the source this page was opened with.
  void _focusSource() {
    final node = _tabFocus[_source];
    if (node == null || !AppScope.read(context).isTv) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && node.context != null) node.requestFocus();
    });
  }

  // Single-entry caches so ordinary rebuilds (and scrolling) do not refilter.
  List<Channel>? _cacheChannels;
  Map<Source, int>? _countsCache;
  Source? _regionsCacheSource;
  List<_Option>? _regionsCache;
  Source? _catsCacheSource;
  String? _catsCacheRegion;
  List<_Option>? _catsCache;
  int _catsCacheTotal = 0;
  Source? _filteredCacheSource;
  String? _filteredCacheRegion;
  String? _filteredCacheCategory;
  List<Channel>? _filteredCache;

  @override
  void initState() {
    super.initState();
    _source = widget.initialSource;
    _samsungDefaultPending = _source == Source.samsung;
    _focusSource();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_samsungDefaultPending) {
      final channels = AppScope.read(context).channels;
      if (channels.isNotEmpty) _resolveSamsungDefault(channels);
    }
  }

  @override
  void didUpdateWidget(BrowseScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.sourceRequest != oldWidget.sourceRequest) {
      _source = widget.initialSource;
      _samsungDefaultPending = _source == Source.samsung;
      final channels = AppScope.read(context).channels;
      if (_samsungDefaultPending) {
        if (channels.isNotEmpty) _resolveSamsungDefault(channels);
      } else {
        _validateRegion(channels);
      }
      _validateCategory(channels);
      _focusSource();
    }
  }

  @override
  void dispose() {
    for (final node in _tabFocus.values) {
      node.dispose();
    }
    _regionFocus.dispose();
    super.dispose();
  }

  bool _sameChannels(List<Channel> channels) {
    final same = identical(_cacheChannels, channels);
    if (!same) {
      _cacheChannels = channels;
      _countsCache = null;
      _regionsCache = null;
      _catsCache = null;
      _filteredCache = null;
    }
    return same;
  }

  Map<Source, int> _counts(List<Channel> channels) {
    _sameChannels(channels);
    var cache = _countsCache;
    if (cache != null) return cache;
    cache = {for (final s in Source.values) s: 0};
    for (final c in channels) {
      cache[c.source] = (cache[c.source] ?? 0) + 1;
    }
    _countsCache = cache;
    return cache;
  }

  List<_Option> _regions(AppState state, List<Channel> channels, Source? source) {
    _sameChannels(channels);
    if (_regionsCache != null && _regionsCacheSource == source) {
      return _regionsCache!;
    }
    final counts = <String, int>{};
    for (final c in channels) {
      if (!_regionApplies(c, source)) continue;
      if (c.region.isEmpty) continue;
      counts[c.region] = (counts[c.region] ?? 0) + 1;
    }
    final options = [for (final e in counts.entries) _Option(e.key, state.regionName(e.key), e.value)]
      ..sort((a, b) {
        final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return byName != 0 ? byName : a.value.compareTo(b.value);
      });
    _regionsCache = options;
    _regionsCacheSource = source;
    return options;
  }

  List<_Option> _categories(List<Channel> channels, Source? source, String region) {
    _sameChannels(channels);
    if (_catsCache != null && _catsCacheSource == source && _catsCacheRegion == region) {
      return _catsCache!;
    }
    final counts = <String, int>{};
    var total = 0;
    for (final c in channels) {
      if (source != null && c.source != source) continue;
      if (region.isNotEmpty && c.region != region) continue;
      total++;
      final cat = _categoryOf(c);
      counts[cat] = (counts[cat] ?? 0) + 1;
    }
    final options = [for (final e in counts.entries) _Option(e.key, e.key, e.value)]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    _catsCache = options;
    _catsCacheSource = source;
    _catsCacheRegion = region;
    _catsCacheTotal = total;
    return options;
  }

  List<Channel> _filtered(List<Channel> channels) {
    _sameChannels(channels);
    // Source/region/category are applied before this cache is consulted by
    // reconciling them in build, so cached results stay correct there. The
    // setters below also validate, keeping the cache safe outside build.
    if (_filteredCache != null &&
        _filteredCacheSource == _source &&
        _filteredCacheRegion == _region &&
        _filteredCacheCategory == _category) {
      return _filteredCache!;
    }
    final result = [
      for (final c in channels)
        if ((_source == null || c.source == _source) &&
            (_region.isEmpty || c.region == _region) &&
            (_category.isEmpty || _categoryOf(c) == _category))
          c,
    ];
    _filteredCache = result;
    _filteredCacheSource = _source;
    _filteredCacheRegion = _region;
    _filteredCacheCategory = _category;
    return result;
  }

  void _resolveSamsungDefault(List<Channel> channels) {
    const home = appCountry;
    final codes = {
      for (final c in channels)
        if (c.source == Source.samsung && c.region.isNotEmpty) c.region,
    };
    if (home.isNotEmpty && codes.contains(home)) {
      _region = home;
    } else if (!codes.contains(_region)) {
      _region = '';
    }
    _samsungDefaultPending = false;
  }

  /// JioTV channels carry a language instead of a region, so they only count in their own list.
  static bool _regionApplies(Channel c, Source? source) => source == null ? c.source != Source.jio : c.source == source;

  String get _regionKind => _source == Source.jio ? 'Language' : 'Region';
  String get _allRegions => _source == Source.jio ? 'All languages' : 'All regions';

  void _validateRegion(List<Channel> channels) {
    if (_region.isEmpty) return;
    final ok = channels.any((c) => _regionApplies(c, _source) && c.region == _region);
    if (!ok) _region = '';
  }

  void _validateCategory(List<Channel> channels) {
    if (_category.isEmpty) return;
    final cats = _categories(channels, _source, _region);
    if (!cats.any((o) => o.value == _category)) _category = '';
  }

  void _setSource(Source? source) {
    if (source == _source) return;
    final state = AppScope.read(context);
    final channels = state.channels;
    setState(() {
      _source = source;
      if (source == Source.samsung) {
        _samsungDefaultPending = true;
        if (channels.isNotEmpty) _resolveSamsungDefault(channels);
      } else {
        _samsungDefaultPending = false;
        _validateRegion(channels);
      }
      _validateCategory(channels);
    });
  }

  void _setRegion(String region) {
    final channels = AppScope.read(context).channels;
    setState(() {
      _region = region;
      _validateCategory(channels);
    });
  }

  void _setCategory(String category) => setState(() => _category = category);

  void _reconcile(AppState state) {
    final channels = state.channels;
    if (channels.isEmpty) return;
    if (_samsungDefaultPending) _resolveSamsungDefault(channels);
    final counts = _counts(channels);
    if (_source != null && (counts[_source] ?? 0) == 0 && !state.loading) {
      _source = null;
    }
    _validateRegion(channels);
    _validateCategory(channels);
  }

  Future<void> _pickRegion() async {
    final state = AppScope.read(context);
    final options = _regions(state, state.channels, _source);
    final total = options.fold<int>(0, (sum, o) => sum + o.count);
    String? picked;
    if (state.isTv) {
      picked = await showPop<String>(
        context,
        (context) => _RegionPicker(
          title: _regionKind,
          options: options,
          allLabel: _allRegions,
          total: total,
          selected: _region,
          asSheet: false,
        ),
      );
    } else {
      picked = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (context) => _RegionPicker(
          title: _regionKind,
          options: options,
          allLabel: _allRegions,
          total: total,
          selected: _region,
          asSheet: true,
        ),
      );
    }
    if (!mounted) return;
    if (picked != null) _setRegion(picked);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _regionFocus.requestFocus();
    });
  }

  Widget _sourceRow(AppState state, EdgeInsetsGeometry padding) {
    final counts = _counts(state.channels);
    final total = state.channels.length;
    final options = <(Source?, String, int)>[
      (null, 'All', total),
      for (final s in Source.values)
        if ((counts[s] ?? 0) > 0) (s, s.label, counts[s]!),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: padding,
      child: Glass(
        radius: Tok.capsule,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Row(
            children: [
              for (final (value, label, count) in options)
                _Tab(
                  label: '$label (${_fmtCount(count)})',
                  selected: _source == value,
                  focusNode: _tabFocus[value],
                  onTap: () => _setSource(value),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _categoryChips(AppState state, double gutter, List<_Option> categories) {
    final options = <_Option>[_Option('', 'All categories', _catsCacheTotal), ...categories];
    return SizedBox(
      height: 56,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        scrollCacheExtent: const ScrollCacheExtent.pixels(800),
        padding: EdgeInsets.symmetric(horizontal: gutter),
        itemCount: options.length,
        itemBuilder: (context, i) {
          final o = options[i];
          return Padding(
            padding: EdgeInsets.only(right: i == options.length - 1 ? 0 : 8, top: 4, bottom: 4),
            child: PillButton(
              label: '${o.name} (${_fmtCount(o.count)})',
              selected: _category == o.value,
              onTap: () => _setCategory(o.value),
            ),
          );
        },
      ),
    );
  }

  Widget _categoryList(List<_Option> categories) {
    final options = <_Option>[_Option('', 'All categories', _catsCacheTotal), ...categories];
    return ListView.builder(
      scrollCacheExtent: const ScrollCacheExtent.pixels(800),
      padding: const EdgeInsets.all(8),
      itemCount: options.length,
      itemBuilder: (context, i) {
        final o = options[i];
        final selected = _category == o.value;
        return Padding(
          padding: EdgeInsets.zero,
          child: Pressable(
            label: '${o.name}, ${_fmtCount(o.count)} channels',
            selected: selected,
            onTap: () => _setCategory(o.value),
            builder: (context, focused) => AnimatedContainer(
              duration: Motion.quick,
              constraints: const BoxConstraints(minHeight: 52),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: focused ? 0.24 : (selected ? 0.12 : 0)),
                borderRadius: BorderRadius.circular(Tok.radius),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      o.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: selected ? Tok.text : Tok.muted,
                        fontSize: 15,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(_fmtCount(o.count), style: const TextStyle(color: Tok.muted, fontSize: 13)),
                  if (selected) ...[
                    const SizedBox(width: 6),
                    const Icon(CupertinoIcons.checkmark_alt, size: 18, color: Tok.text),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _regionButton(AppState state) {
    final label = '$_regionKind: ${_region.isEmpty ? _allRegions : state.regionName(_region)}';
    return PillButton(label: label, icon: CupertinoIcons.globe, focusNode: _regionFocus, onTap: _pickRegion);
  }

  Widget _gridArea(AppState state, List<Channel> filtered, EdgeInsets padding) {
    if (state.loading && state.channels.isEmpty) return ChannelGrid(channels: null, padding: padding);
    if (filtered.isEmpty) {
      return Notice(
        icon: CupertinoIcons.line_horizontal_3_decrease_circle,
        text: 'No channels match these filters.',
        action: PillButton(
          label: 'Clear filters',
          onTap: () => setState(() {
            _region = '';
            _category = '';
          }),
        ),
      );
    }
    // Another choice is another grid: it starts at the top and its cards come in again.
    return ChannelGrid(key: ValueKey((_source, _region, _category)), channels: filtered, padding: padding);
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    _reconcile(state);
    final isTv = state.isTv;
    final gutter = Tok.gutter(isTv);
    final channels = state.channels;
    // Nothing to choose with a single region.
    final showRegions = _regions(state, channels, _source).length > 1;
    final categories = _categories(channels, _source, _region);
    final filtered = _filtered(channels);
    const title = PageTitle('Browse');
    final guide = state.guideChannels.isEmpty
        ? null
        : PillButton(label: 'TV guide', icon: CupertinoIcons.calendar, small: true, onTap: () => openGuide(context));

    if (isTv) {
      return Padding(
        padding: EdgeInsets.fromLTRB(gutter, 20, 0, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            title,
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: _sourceRow(state, const EdgeInsets.only(right: 12))),
                if (guide != null)
                  Padding(
                    padding: EdgeInsets.only(right: gutter),
                    child: guide,
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 248,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (showRegions) ...[
                          Align(alignment: Alignment.centerLeft, child: _regionButton(state)),
                          const SizedBox(height: 18),
                        ],
                        const Text(
                          'Category',
                          style: TextStyle(color: Tok.muted, fontSize: 14, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 10),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 24),
                            child: Glass(
                              child: ClipRSuperellipse(
                                borderRadius: BorderRadius.circular(Tok.panelRadius),
                                child: _categoryList(categories),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  // Room on every side for the card that grows under the remote.
                  Expanded(child: _gridArea(state, filtered, EdgeInsets.fromLTRB(12, 8, gutter, 24))),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return PageScroll(
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(gutter, 16, gutter, 0),
            child: Row(
              children: [
                const Expanded(child: title),
                ?guide,
              ],
            ),
          ),
          const SizedBox(height: 10),
          _sourceRow(state, EdgeInsets.symmetric(horizontal: gutter)),
          const SizedBox(height: 6),
          _categoryChips(state, gutter, categories),
          if (showRegions) Padding(padding: EdgeInsets.fromLTRB(gutter, 2, gutter, 0), child: _regionButton(state)),
          const SizedBox(height: 8),
        ],
      ),
      body: _gridArea(
        state,
        filtered,
        EdgeInsets.fromLTRB(gutter, 8, gutter, 24 + MediaQuery.paddingOf(context).bottom),
      ),
    );
  }
}

/// One part of the row of sources; the chosen one is a lighter piece of glass.
class _Tab extends StatelessWidget {
  const _Tab({required this.label, required this.selected, required this.onTap, this.focusNode});
  final FocusNode? focusNode;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    label: label,
    selected: selected,
    focusNode: focusNode,
    scale: 1,
    radius: Tok.capsule,
    glow: false,
    onTap: onTap,
    builder: (context, focused) => AnimatedContainer(
      duration: Motion.normal,
      constraints: const BoxConstraints(minHeight: 42),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      alignment: Alignment.center,
      decoration: ShapeDecoration(
        color: Colors.white.withValues(alpha: selected ? 0.24 : 0),
        shape: const StadiumBorder(),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: TextStyle(
          color: selected || focused ? Tok.text : Tok.muted,
          fontSize: 15,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
        ),
      ),
    ),
  );
}

class _RegionPicker extends StatelessWidget {
  const _RegionPicker({
    required this.title,
    required this.options,
    required this.allLabel,
    required this.total,
    required this.selected,
    required this.asSheet,
  });
  final String title;
  final List<_Option> options;
  final String allLabel;
  final int total;
  final String selected;
  final bool asSheet;

  Widget _row(BuildContext context, _Option option) {
    final isSelected = option.value == selected;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Pressable(
        label: '${option.name}, ${_fmtCount(option.count)} channels',
        selected: isSelected,
        onTap: () => Navigator.of(context).pop(option.value),
        builder: (context, focused) => AnimatedContainer(
          duration: Motion.quick,
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: focused ? 0.24 : (isSelected ? 0.12 : 0)),
            borderRadius: BorderRadius.circular(Tok.radius),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  option.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isSelected ? Tok.text : Tok.muted,
                    fontSize: 16,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
              Text(_fmtCount(option.count), style: const TextStyle(color: Tok.muted, fontSize: 13)),
              if (isSelected) ...[
                const SizedBox(width: 6),
                const Icon(CupertinoIcons.checkmark_alt, size: 18, color: Tok.text),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = [_Option('', allLabel, total), ...options];
    final list = ListView.builder(
      shrinkWrap: true,
      scrollCacheExtent: const ScrollCacheExtent.pixels(800),
      padding: EdgeInsets.zero,
      itemCount: all.length,
      itemBuilder: (context, i) => _row(context, all[i]),
    );
    if (asSheet) {
      final maxH = MediaQuery.sizeOf(context).height * 0.65;
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(color: Tok.text, fontSize: 20, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxH),
                child: list,
              ),
            ],
          ),
        ),
      );
    }
    return AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: dialogWidth(context),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
          child: list,
        ),
      ),
      actions: [
        DialogButtons([PillButton(label: 'Cancel', onTap: () => Navigator.of(context).pop())]),
      ],
    );
  }
}
