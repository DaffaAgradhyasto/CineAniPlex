import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/look.dart';
import '../../core/theme.dart';
import '../../data/live_tv/iptv_org_catalog.dart';
import '../../dpad/dpad_traversal.dart' show DpadRail;
import '../../widgets/common.dart';
import '../../widgets/liquid.dart';
import '../../widgets/section_chrome.dart';
import 'live_tv_player_page.dart' show openLivePlayer;
import 'live_tv_widgets.dart';

/// Slivers for Live TV > World TV (powered by https://github.com/iptv-org/iptv:
/// 32,404 channels & 18,155+ live streams across 250 countries and 31 categories).
class WorldTvView extends StatefulWidget {
  const WorldTvView({super.key, required this.inset, required this.right});
  final double inset;
  final double right;

  @override
  State<WorldTvView> createState() => _WorldTvViewState();
}

class _WorldTvViewState extends State<WorldTvView> {
  final _catalog = IptvOrgCatalog.instance;
  final _searchCtrl = TextEditingController();
  String _query = '';
  String? _countryCode;
  String? _categoryId;
  bool _includeNsfw = false;
  bool _loading = false;
  String? _error;
  int _limit = 90;

  @override
  void initState() {
    super.initState();
    _searchCtrl.addListener(() {
      final q = _searchCtrl.text.trim();
      if (q != _query) {
        setState(() {
          _query = q;
          _limit = 90;
        });
      }
    });
    if (!_catalog.loaded) {
      _load();
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load({bool force = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await _catalog.ensureLoaded(forceRefresh: force);
      if (mounted) setState(() => _loading = false);
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = tr("Couldn't load World TV channels. Check your connection and try again.");
        });
      }
    }
  }

  Future<void> _pickCountry() async {
    final picked = await showCineAniPlexDialog<String>(
      context: context,
      builder: (_) => _WorldCountryDialog(
        countries: _catalog.countries,
        counts: _catalog.countryCounts,
        selected: _countryCode,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _countryCode = picked.isEmpty ? null : picked;
      _limit = 90;
    });
  }

  @override
  Widget build(BuildContext context) {
    final inset = widget.inset;
    final right = widget.right;
    final phone = Layout.isPhone(context);

    if (_loading) {
      return SliverPadding(
        padding: EdgeInsetsDirectional.fromSTEB(inset, 12, right, 24),
        sliver: SliverToBoxAdapter(
          child: StatusLine(text: tr('Loading 18,000+ live channels from iptv-org…'), busy: true),
        ),
      );
    }
    if (_error != null) {
      return SliverToBoxAdapter(
        child: Column(children: [
          EmptyState(icon: Icons.wifi_off_rounded, title: tr("Couldn't load World TV"), body: _error!),
          PillButton(label: tr('Try again'), icon: Icons.refresh_rounded, onTap: () => _load(force: true)),
        ]),
      );
    }

    final filtered = _catalog.filter(
      query: _query,
      countryCode: _countryCode,
      categoryId: _categoryId,
      includeNsfw: _includeNsfw,
    );
    final shown = filtered.take(_limit).toList();
    final liveItems = [for (final c in shown) c.toLiveItem(countryName: _catalog.countryName(c.country))];

    return SliverMainAxisGroup(slivers: [
      SliverPadding(
        padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 14),
        sliver: SliverToBoxAdapter(
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: CineAniPlexSearchField(
                  controller: _searchCtrl,
                  hint: tr('Search {n} worldwide TV channels…', {'n': filtered.length}),
                ),
              ),
              PillButton(
                label: _countryCode == null
                    ? tr('All countries')
                    : '${_catalog.countryFlag(_countryCode!)} ${_catalog.countryName(_countryCode!)}',
                icon: Icons.public_rounded,
                onTap: _pickCountry,
              ),
              FilterChipPill(
                label: '18+',
                icon: _includeNsfw ? Icons.check_rounded : null,
                selected: _includeNsfw,
                onTap: () => setState(() {
                  _includeNsfw = !_includeNsfw;
                  _limit = 90;
                }),
              ),
            ],
          ),
        ),
      ),
      SliverToBoxAdapter(
        child: SizedBox(
          height: 34,
          child: DpadRail(
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsetsDirectional.only(start: inset, end: right),
              children: [
                FilterChipPill(
                  label: tr('All categories'),
                  selected: _categoryId == null,
                  tab: true,
                  onTap: () => setState(() {
                    _categoryId = null;
                    _limit = 90;
                  }),
                ),
                const SizedBox(width: 8),
                for (final cat in _catalog.categories)
                  if (_includeNsfw || cat.id != 'xxx') ...[
                    FilterChipPill(
                      label: tr(cat.name),
                      selected: _categoryId == cat.id,
                      tab: true,
                      onTap: () => setState(() {
                        _categoryId = cat.id;
                        _limit = 90;
                      }),
                    ),
                    const SizedBox(width: 8),
                  ],
              ],
            ),
          ),
        ),
      ),
      const SliverToBoxAdapter(child: SizedBox(height: 18)),
      if (shown.isEmpty)
        SliverToBoxAdapter(
          child: EmptyState(
            icon: Icons.live_tv_outlined,
            title: tr('No channels match'),
            body: tr('Try another country, category, or search term.'),
          ),
        )
      else ...[
        SliverPadding(
          padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 16),
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: phone ? 460 : 380,
              mainAxisExtent: 74,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
            ),
            itemCount: shown.length,
            itemBuilder: (context, i) {
              final ch = shown[i];
              return Pressable(
                onTap: () => openLivePlayer(context, liveItems, i),
                focusRadius: 14,
                builder: (context, hovered, _) => AnimatedContainer(
                  duration: Look.quick,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: hovered ? CineAniPlexColors.surfaceHi : CineAniPlexColors.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: hovered ? CineAniPlexColors.accent.withValues(alpha: 0.6) : Colors.white.withValues(alpha: 0.05),
                    ),
                  ),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox(
                          width: 48,
                          height: 48,
                          child: ch.logo != null
                              ? CachedNetworkImage(
                                  imageUrl: ch.logo!,
                                  fit: BoxFit.contain,
                                  errorWidget: (_, _, _) => ColoredBox(
                                    color: CineAniPlexColors.surfaceHi,
                                    child: Icon(Icons.live_tv_rounded, size: 22, color: CineAniPlexColors.textFaint),
                                  ),
                                )
                              : ColoredBox(
                                  color: CineAniPlexColors.surfaceHi,
                                  child: Icon(Icons.live_tv_rounded, size: 22, color: CineAniPlexColors.textFaint),
                                ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ownText(
                              ch.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 2),
                            ownText(
                              [
                                '${_catalog.countryFlag(ch.country)} ${_catalog.countryName(ch.country)}',
                                if (ch.quality != null) ch.quality!,
                                if (ch.categories.isNotEmpty) ch.categories.first,
                                if (ch.isNsfw) '18+',
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: CineAniPlexColors.textDim),
                            ),
                          ],
                        ),
                      ),
                      Icon(Icons.play_arrow_rounded, color: hovered ? CineAniPlexColors.accent : CineAniPlexColors.textFaint),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        if (shown.length < filtered.length)
          SliverPadding(
            padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 24),
            sliver: SliverToBoxAdapter(
              child: Center(
                child: PillButton(
                  label: tr('Show more ({n} left)', {'n': filtered.length - shown.length}),
                  icon: Icons.expand_more_rounded,
                  onTap: () => setState(() => _limit += 90),
                ),
              ),
            ),
          ),
      ],
    ]);
  }
}

class _WorldCountryDialog extends StatefulWidget {
  const _WorldCountryDialog({required this.countries, required this.counts, this.selected});
  final List<IptvCountry> countries;
  final Map<String, int> counts;
  final String? selected;

  @override
  State<_WorldCountryDialog> createState() => _WorldCountryDialogState();
}

class _WorldCountryDialogState extends State<_WorldCountryDialog> {
  final _ctl = TextEditingController();
  String _q = '';

  @override
  void initState() {
    super.initState();
    _ctl.addListener(() => setState(() => _q = _ctl.text.trim().toLowerCase()));
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shown = [
      for (final c in widget.countries)
        if (_q.isEmpty || c.name.toLowerCase().contains(_q) || c.code.toLowerCase().contains(_q)) c,
    ];
    return CineAniPlexAlertDialog(
      backgroundColor: CineAniPlexColors.surfaceHi,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      title: Text(tr('Choose a country ({n})', {'n': widget.countries.length}), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
      content: SizedBox(
        width: 420,
        height: 440,
        child: Column(
          children: [
            CineAniPlexSearchField(controller: _ctl, hint: tr('Search country')),
            const SizedBox(height: 10),
            ListTile(
              dense: true,
              selected: widget.selected == null,
              leading: const Text('🌍', style: TextStyle(fontSize: 20)),
              title: Text(tr('All countries'), style: const TextStyle(fontWeight: FontWeight.w700)),
              onTap: () => Navigator.of(context).pop(''),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: shown.length,
                itemBuilder: (ctx, i) {
                  final c = shown[i];
                  return ListTile(
                    dense: true,
                    selected: widget.selected == c.code,
                    leading: Text(c.flag, style: const TextStyle(fontSize: 20)),
                    title: ownText(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: Text('${widget.counts[c.code] ?? 0}', style: TextStyle(color: CineAniPlexColors.textDim, fontWeight: FontWeight.w700)),
                    onTap: () => Navigator.of(ctx).pop(c.code),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Close'))),
      ],
    );
  }
}
