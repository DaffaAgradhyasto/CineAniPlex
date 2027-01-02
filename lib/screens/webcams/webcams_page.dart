import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/look.dart';
import '../../core/theme.dart';
import '../../data/live_tv/live_tv.dart' show LiveItem;
import '../../data/webcams/webcam_service.dart';
import '../../dpad/dpad_traversal.dart' show DpadRail;
import '../../widgets/ambient.dart';
import '../../widgets/common.dart';
import '../../widgets/liquid.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import '../live_tv/live_tv_player_page.dart' show openLivePlayer;

/// Worldwide live webcams powered by Famelack (3,694 cameras across 94 countries and
/// 20 explore categories). Plays directly inside CineAniPlex's live player via pure-Dart
/// YouTube HLS extraction, with automatic fallback to opening the stream externally.
class WebcamsPage extends StatefulWidget {
  const WebcamsPage({super.key});

  @override
  State<WebcamsPage> createState() => _WebcamsPageState();
}

class _WebcamsPageState extends State<WebcamsPage> {
  final _scroll = ScrollController();
  final _searchCtrl = TextEditingController();
  final _service = WebcamService.instance;

  String _category = 'all';
  String? _countryCode;
  bool _showFavorites = false;
  String _query = '';
  bool _loading = true;
  bool _opening = false;
  String? _error;
  List<WebcamEntry> _items = const [];
  List<WebcamCountry> _countries = const [];
  int _shownLimit = 90;

  @override
  void initState() {
    super.initState();
    _service.loadFavorites();
    _searchCtrl.addListener(() {
      final q = _searchCtrl.text.trim().toLowerCase();
      if (q != _query) {
        setState(() {
          _query = q;
          _shownLimit = 90;
        });
      }
    });
    _loadCountries();
    _loadCategory('all');
  }

  @override
  void dispose() {
    _scroll.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadCountries() async {
    try {
      final list = await _service.countries();
      if (mounted) setState(() => _countries = list);
    } catch (_) {}
  }

  Future<void> _loadCategory(String catId, {bool forceRefresh = false}) async {
    setState(() {
      _showFavorites = false;
      _countryCode = null;
      _category = catId;
      _loading = true;
      _error = null;
      _shownLimit = 90;
    });
    try {
      final list = await _service.byCategory(catId, forceRefresh: forceRefresh);
      if (!mounted || _showFavorites || _countryCode != null || _category != catId) return;
      setState(() {
        _items = list;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = tr("Couldn't load webcams. Check your connection and try again.");
        _loading = false;
      });
    }
  }

  Future<void> _loadCountry(WebcamCountry country, {bool forceRefresh = false}) async {
    setState(() {
      _showFavorites = false;
      _countryCode = country.code;
      _loading = true;
      _error = null;
      _shownLimit = 90;
    });
    try {
      final list = await _service.byCountry(country.code, forceRefresh: forceRefresh);
      if (!mounted || _showFavorites || _countryCode != country.code) return;
      setState(() {
        _items = list;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = tr("Couldn't load webcams. Check your connection and try again.");
        _loading = false;
      });
    }
  }

  List<WebcamEntry> _filtered(List<WebcamEntry> source) {
    if (_query.isEmpty) return source;
    return [
      for (final c in source)
        if (c.name.toLowerCase().contains(_query) || c.country.toLowerCase().contains(_query) || _countryLabel(c.country).toLowerCase().contains(_query))
          c,
    ];
  }

  String _countryLabel(String code) {
    for (final c in _countries) {
      if (c.code == code.toLowerCase()) return c.name;
    }
    return code.toUpperCase();
  }

  Future<void> _openWebcam(WebcamEntry cam) async {
    if (_opening) return;
    setState(() => _opening = true);
    showToast(
      context,
      ownText(tr('Opening {name}…', {'name': cam.name}), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      icon: Icons.videocam_rounded,
    );
    try {
      final hlsUrl = await _service.resolveLiveStream(cam);
      if (!mounted) return;
      if (hlsUrl != null && hlsUrl.isNotEmpty) {
        final item = LiveItem(
          title: cam.name,
          url: hlsUrl,
          logo: cam.thumbnailUrl,
          subtitle: '${cam.flag} ${_countryLabel(cam.country)}  ·  ${tr('Live Webcam')}',
          live: true,
        );
        await openLivePlayer(context, [item], 0);
      } else {
        await launchUrl(Uri.parse(cam.watchUrl), mode: LaunchMode.externalApplication);
      }
    } catch (_) {
      if (mounted) {
        try {
          await launchUrl(Uri.parse(cam.watchUrl), mode: LaunchMode.externalApplication);
        } catch (_) {}
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _pickRandom() async {
    final source = _showFavorites ? _service.favorites.value : _items;
    final pool = source.isNotEmpty ? source : await _service.all().catchError((_) => const <WebcamEntry>[]);
    if (!mounted || pool.isEmpty) return;
    final cam = pool[math.Random().nextInt(pool.length)];
    await _openWebcam(cam);
  }

  Future<void> _pickCountry() async {
    if (_countries.isEmpty) await _loadCountries();
    if (!mounted) return;
    final picked = await showCineAniPlexDialog<WebcamCountry>(
      context: context,
      builder: (_) => _CountryPickerDialog(countries: _countries, selected: _countryCode),
    );
    if (picked == null || !mounted) return;
    await _loadCountry(picked);
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 34);
    final activeCountry = _countryCode == null ? null : _countryLabel(_countryCode!);

    return ColoredBox(
      color: Ambient.base(context),
      child: Stack(children: [
        const PositionedDirectional(top: -220, end: -160, child: PageGlow()),
        ValueListenableBuilder<List<WebcamEntry>>(
          valueListenable: _service.favorites,
          builder: (context, favs, _) {
            final baseList = _showFavorites ? favs : _items;
            final list = _filtered(baseList);
            final visible = list.take(_shownLimit).toList();
            final countLabel = _loading ? '' : ' · ${list.length}';
            return PageScrollbar(
              controller: _scroll,
              child: CustomScrollView(
                controller: _scroll,
                slivers: [
                  SliverPadding(
                    padding: EdgeInsetsDirectional.fromSTEB(inset, top, right, 18),
                    sliver: SliverToBoxAdapter(
                      child: SectionHeader(
                        title: tr('Webcams'),
                        subtitle: tr('Live cameras from 94 countries around the world (Famelack)$countLabel'),
                        trailing: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            PillButton(
                              label: activeCountry != null ? '${countryCodeToFlag(_countryCode!)} $activeCountry' : tr('Country'),
                              icon: Icons.public_rounded,
                              onTap: _pickCountry,
                            ),
                            PillButton(
                              label: phone ? tr('Random') : tr('Random Webcam'),
                              icon: Icons.shuffle_rounded,
                              primary: true,
                              onTap: _pickRandom,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 14),
                    sliver: SliverToBoxAdapter(
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 620),
                          child: CineAniPlexSearchField(
                            controller: _searchCtrl,
                            hint: tr('Search cities, landmarks, beaches or countries'),
                          ),
                        ),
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
                              label: favs.isNotEmpty ? '${tr('Favorites')} · ${favs.length}' : tr('Favorites'),
                              icon: Icons.star_rounded,
                              selected: _showFavorites,
                              tab: true,
                              onTap: () => setState(() {
                                _showFavorites = true;
                                _error = null;
                                _loading = false;
                                _shownLimit = 90;
                              }),
                            ),
                            const SizedBox(width: 8),
                            for (final cat in webcamCategories) ...[
                              FilterChipPill(
                                label: tr(cat.label),
                                selected: !_showFavorites && _countryCode == null && _category == cat.id,
                                tab: true,
                                onTap: () => _loadCategory(cat.id),
                              ),
                              const SizedBox(width: 8),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 22)),
                  if (_loading)
                    SliverPadding(
                      padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 0),
                      sliver: SliverGrid.builder(
                        gridDelegate: _grid(phone),
                        itemCount: 9,
                        itemBuilder: (_, _) => const Shimmer(child: SkeletonBox(width: double.infinity, height: 180, radius: 16)),
                      ),
                    )
                  else if (_error != null)
                    SliverToBoxAdapter(
                      child: Column(children: [
                        EmptyState(icon: Icons.wifi_off_rounded, title: tr("Couldn't reach webcams"), body: _error!),
                        PillButton(
                          label: tr('Try again'),
                          icon: Icons.refresh_rounded,
                          onTap: () => _countryCode != null ? _loadCategory('all', forceRefresh: true) : _loadCategory(_category, forceRefresh: true),
                        ),
                      ]),
                    )
                  else if (visible.isEmpty)
                    SliverToBoxAdapter(
                      child: EmptyState(
                        icon: Icons.videocam_off_outlined,
                        title: _showFavorites ? tr('No favorite webcams yet') : tr('No webcams found'),
                        body: _showFavorites
                            ? tr('Tap the star on any webcam to keep it here.')
                            : tr('Try another category, country or search term.'),
                      ),
                    )
                  else ...[
                    SliverPadding(
                      padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 18),
                      sliver: SliverGrid.builder(
                        gridDelegate: _grid(phone),
                        itemCount: visible.length,
                        itemBuilder: (context, i) {
                          final cam = visible[i];
                          final fav = favs.any((f) => f.id == cam.id);
                          return _WebcamCard(
                            cam: cam,
                            countryName: _countryLabel(cam.country),
                            favorite: fav,
                            onTap: () => _openWebcam(cam),
                            onToggleFav: () => _service.toggleFavorite(cam),
                            onOpenExternal: () => launchUrl(Uri.parse(cam.watchUrl), mode: LaunchMode.externalApplication),
                          );
                        },
                      ),
                    ),
                    if (visible.length < list.length)
                      SliverPadding(
                        padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 24),
                        sliver: SliverToBoxAdapter(
                          child: Center(
                            child: PillButton(
                              label: tr('Show more ({n} left)', {'n': list.length - visible.length}),
                              icon: Icons.expand_more_rounded,
                              onTap: () => setState(() => _shownLimit += 90),
                            ),
                          ),
                        ),
                      ),
                  ],
                  SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
                ],
              ),
            );
          },
        ),
      ]),
    );
  }

  static SliverGridDelegate _grid(bool phone) => SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: phone ? 420 : 340,
        childAspectRatio: 16 / 11.4,
        mainAxisSpacing: 14,
        crossAxisSpacing: 14,
      );
}

class _WebcamCard extends StatelessWidget {
  const _WebcamCard({
    required this.cam,
    required this.countryName,
    required this.favorite,
    required this.onTap,
    required this.onToggleFav,
    required this.onOpenExternal,
  });

  final WebcamEntry cam;
  final String countryName;
  final bool favorite;
  final VoidCallback onTap;
  final VoidCallback onToggleFav;
  final VoidCallback onOpenExternal;

  @override
  Widget build(BuildContext context) {
    final thumb = cam.thumbnailUrl;
    return Pressable(
      onTap: onTap,
      focusRadius: 16,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: Look.quick,
        decoration: BoxDecoration(
          color: hovered ? CineAniPlexColors.surfaceHi : CineAniPlexColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: hovered ? CineAniPlexColors.accent.withValues(alpha: 0.65) : Colors.white.withValues(alpha: 0.06),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (thumb != null)
                    CachedNetworkImage(
                      imageUrl: thumb,
                      fit: BoxFit.cover,
                      errorWidget: (_, _, _) => Container(
                        color: CineAniPlexColors.surfaceHi,
                        child: Icon(Icons.videocam_rounded, size: 36, color: CineAniPlexColors.textFaint),
                      ),
                    )
                  else
                    Container(
                      color: CineAniPlexColors.surfaceHi,
                      child: Icon(Icons.videocam_rounded, size: 36, color: CineAniPlexColors.textFaint),
                    ),
                  Positioned(
                    top: 8,
                    left: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.redAccent.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: const Text(
                        'LIVE',
                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Colors.white, letterSpacing: 0.6),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _MiniIconBtn(
                          icon: favorite ? Icons.star_rounded : Icons.star_border_rounded,
                          color: favorite ? Colors.amber : Colors.white,
                          onTap: onToggleFav,
                        ),
                        const SizedBox(width: 4),
                        _MiniIconBtn(
                          icon: Icons.open_in_new_rounded,
                          color: Colors.white,
                          onTap: onOpenExternal,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ownText(
                    cam.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  ownText(
                    '${cam.flag} $countryName',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: CineAniPlexColors.textDim),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniIconBtn extends StatelessWidget {
  const _MiniIconBtn({required this.icon, required this.color, required this.onTap});
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.black.withValues(alpha: 0.55),
        shape: const CircleBorder(),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Icon(icon, size: 16, color: color),
          ),
        ),
      );
}

class _CountryPickerDialog extends StatefulWidget {
  const _CountryPickerDialog({required this.countries, this.selected});
  final List<WebcamCountry> countries;
  final String? selected;

  @override
  State<_CountryPickerDialog> createState() => _CountryPickerDialogState();
}

class _CountryPickerDialogState extends State<_CountryPickerDialog> {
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
        if (_q.isEmpty || c.name.toLowerCase().contains(_q) || c.code.contains(_q) || c.capital.toLowerCase().contains(_q)) c,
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
            CineAniPlexSearchField(controller: _ctl, hint: tr('Search country or capital')),
            const SizedBox(height: 12),
            Expanded(
              child: ListView.builder(
                itemCount: shown.length,
                itemBuilder: (ctx, i) {
                  final c = shown[i];
                  final active = c.code == widget.selected;
                  return ListTile(
                    dense: true,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    selected: active,
                    leading: Text(c.flag, style: const TextStyle(fontSize: 20)),
                    title: ownText(c.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: c.capital.isNotEmpty ? ownText(c.capital, style: TextStyle(fontSize: 12, color: CineAniPlexColors.textDim)) : null,
                    trailing: Text('${c.count}', style: TextStyle(color: CineAniPlexColors.textDim, fontWeight: FontWeight.w700)),
                    onTap: () => Navigator.of(ctx).pop(c),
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
