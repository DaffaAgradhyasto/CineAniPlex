import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../data/manga/sites/keiyoushi_catalog.dart';
import '../../data/manga/sites/manga_site.dart';
import '../../data/manga/sites/site_list.dart';
import '../../widgets/ambient.dart';
import '../../widgets/common.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import 'manga_page.dart';

/// A language code's name: en English, pt-BR Portuguese...
String languageName(String code) => switch (code.split('-').first) {
      'all' => tr('All languages'),
      'en' => tr('English'),
      'es' => tr('Spanish'),
      'pt' => tr('Portuguese'),
      'fr' => tr('French'),
      'tr' => tr('Turkish'),
      'id' => tr('Indonesian'),
      'ar' => tr('Arabic'),
      'th' => tr('Thai'),
      'it' => tr('Italian'),
      'vi' => tr('Vietnamese'),
      'ru' => tr('Russian'),
      'ja' => tr('Japanese'),
      'de' => tr('German'),
      'pl' => tr('Polish'),
      'he' => tr('Hebrew'),
      'ko' => tr('Korean'),
      'zh' => tr('Chinese'),
      'el' => tr('Greek'),
      _ => code,
    };

/// Every manga site CineAniPlex reads (each one a slider on the Manga page), plus the full
/// live Keiyoushi extensions directory (1,842 extensions / 2,965 sources, including 508 NSFW
/// & 692 Mixed).
class MangaSourcesPage extends StatefulWidget {
  const MangaSourcesPage({super.key});

  @override
  State<MangaSourcesPage> createState() => _MangaSourcesPageState();
}

class _MangaSourcesPageState extends State<MangaSourcesPage> {
  final _scroll = ScrollController();
  final _text = TextEditingController();
  String _find = '';
  String? _lang;
  bool _keiyoushiTab = false;
  String _cwFilter = 'nsfw'; // 'all', 'nsfw', 'mixed', 'safe'
  bool _kLoading = false;
  String? _kError;
  List<KeiyoushiEntry> _kItems = const [];
  int _kLimit = 80;

  @override
  void initState() {
    super.initState();
    MangaSites.load();
    _text.addListener(() {
      final t = _text.text.trim().toLowerCase();
      if (t != _find) {
        setState(() {
          _find = t;
          _kLimit = 80;
        });
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _loadKeiyoushi({bool force = false}) async {
    setState(() {
      _kLoading = true;
      _kError = null;
    });
    try {
      final list = await KeiyoushiCatalog.instance.load(forceRefresh: force);
      if (mounted) {
        setState(() {
          _kItems = list;
          _kLoading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _kError = tr("Couldn't load Keiyoushi extensions index. Check your connection and try again.");
          _kLoading = false;
        });
      }
    }
  }

  void _openTab(bool keiyoushi) {
    setState(() {
      _keiyoushiTab = keiyoushi;
      _lang = null;
      _kLimit = 80;
    });
    if (keiyoushi && _kItems.isEmpty && !_kLoading) {
      _loadKeiyoushi();
    }
  }

  MangaSite? _matchBuiltIn(KeiyoushiEntry entry) {
    for (final src in entry.sources) {
      final host = Uri.tryParse(src.homeUrl)?.host.toLowerCase().replaceFirst(RegExp(r'^www\.'), '');
      if (host == null || host.isEmpty) continue;
      for (final s in MangaSites.all) {
        final sHost = Uri.tryParse(s.base)?.host.toLowerCase().replaceFirst(RegExp(r'^www\.'), '');
        if (sHost == host) return s;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final phone = Layout.isPhone(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 34);
    return ColoredBox(
      color: Ambient.base(context),
      child: Stack(children: [
        const PositionedDirectional(top: -220, end: -160, child: PageGlow()),
        ValueListenableBuilder<bool>(
          valueListenable: MangaSites.adult,
          builder: (context, adult, _) => ValueListenableBuilder<List<String>>(
            valueListenable: MangaSites.pinned,
            builder: (context, pinned, _) {
              final activeSites = MangaSites.all;
              final builtInShown = [
                for (final s in activeSites)
                  if ((adult || !s.nsfw) && (_lang == null || s.lang.split('-').first == _lang) && (_find.isEmpty || s.name.toLowerCase().contains(_find) || s.id.contains(_find))) s,
              ];
              final at = {for (final (i, s) in builtInShown.indexed) s.id: i};
              int rank(MangaSite s) => pinned.contains(s.id) ? pinned.indexOf(s.id) : (1 << 20) + at[s.id]!;
              builtInShown.sort((a, b) => rank(a) - rank(b));
              final langs = <String>[];
              for (final l in activeSites.map((s) => s.lang)) {
                final short = l.split('-').first;
                if (!langs.contains(short) && activeSites.any((s) => s.lang.split('-').first == short && (adult || !s.nsfw))) langs.add(short);
              }

              final kFiltered = [
                for (final e in _kItems)
                  if ((_cwFilter == 'all' ||
                          (_cwFilter == 'nsfw' && e.isAdult) ||
                          (_cwFilter == 'nsfw_only' && e.isNsfw) ||
                          (_cwFilter == 'mixed' && e.isMixed) ||
                          (_cwFilter == 'safe' && e.warning == 'safe')) &&
                      (_lang == null || e.languages.any((l) => l.split('-').first == _lang)) &&
                      (_find.isEmpty ||
                          e.name.toLowerCase().contains(_find) ||
                          e.packageName.toLowerCase().contains(_find) ||
                          e.sources.any((s) => s.name.toLowerCase().contains(_find) || s.homeUrl.toLowerCase().contains(_find))))
                    e,
              ];
              final kShown = kFiltered.take(_kLimit).toList();
              final kLangs = <String>[];
              for (final e in _kItems) {
                for (final l in e.languages) {
                  final short = l.split('-').first;
                  if (short.isNotEmpty && !kLangs.contains(short)) kLangs.add(short);
                }
              }
              kLangs.sort();

              return PageScrollbar(
                controller: _scroll,
                child: CustomScrollView(controller: _scroll, slivers: [
                  SliverPadding(
                    padding: EdgeInsetsDirectional.fromSTEB(inset, top, right, 14),
                    sliver: SliverToBoxAdapter(
                      child: SectionHeader(
                        title: tr('Sources'),
                        subtitle: _keiyoushiTab
                            ? tr('Keiyoushi directory: {n} extensions (508 NSFW + 692 Mixed + 642 Safe). Built-in matches open directly; .apk links work with Mihon/Tachiyomi on Android.', {'n': _kItems.length})
                            : trn(activeSites.where((s) => adult || !s.nsfw).length, '{n} manga sites, each a slider on the Manga page. Pin one to put it first.', '{n} manga sites, each a slider on the Manga page. Pin one to put it first.'),
                        trailing: _keiyoushiTab
                            ? PillButton(
                                label: phone ? tr('Copy repo') : tr('Copy Mihon Repo'),
                                icon: Icons.copy_rounded,
                                onTap: () {
                                  Clipboard.setData(const ClipboardData(text: KeiyoushiCatalog.mihonRepoUrl));
                                  showToast(
                                    context,
                                    ownText(tr('Keiyoushi repo link copied (index.pb)'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                                    icon: Icons.check_circle_rounded,
                                  );
                                },
                              )
                            : null,
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 14),
                    sliver: SliverToBoxAdapter(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilterChipPill(
                            label: tr('Built-in ({n})', {'n': builtInShown.length}),
                            icon: Icons.menu_book_rounded,
                            selected: !_keiyoushiTab,
                            tab: true,
                            onTap: () => _openTab(false),
                          ),
                          FilterChipPill(
                            label: _kItems.isNotEmpty ? 'Keiyoushi (${_kItems.length} · 18+)' : 'Keiyoushi (18+ / All)',
                            icon: Icons.extension_rounded,
                            selected: _keiyoushiTab,
                            tab: true,
                            onTap: () => _openTab(true),
                          ),
                        ],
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
                            controller: _text,
                            hint: _keiyoushiTab ? tr('Search 1,842 Keiyoushi extensions or 18+ sites…') : tr('Find a site'),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (!_keiyoushiTab) ...[
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: 34,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: EdgeInsetsDirectional.only(start: inset, end: right),
                          children: [
                            for (final (i, l) in [null, ...langs].indexed) ...[
                              if (i > 0) const SizedBox(width: 8),
                              FilterChipPill(label: l == null ? tr('All languages') : languageName(l), selected: _lang == l, onTap: () => setState(() => _lang = l)),
                            ],
                            const SizedBox(width: 16),
                            FilterChipPill(label: '18+', icon: adult ? Icons.check_rounded : null, selected: adult, onTap: () => MangaSites.setAdult(!adult)),
                          ],
                        ),
                      ),
                    ),
                    const SliverToBoxAdapter(child: SizedBox(height: 18)),
                    if (builtInShown.isEmpty)
                      SliverToBoxAdapter(child: EmptyState(icon: Icons.search_off_rounded, title: tr('No site by that name'), body: tr('Try another name or language.')))
                    else
                      SliverPadding(
                        padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 0),
                        sliver: SliverList.separated(
                          itemCount: builtInShown.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 6),
                          itemBuilder: (context, i) => _SiteRow(site: builtInShown[i], pinned: pinned.contains(builtInShown[i].id)),
                        ),
                      ),
                  ] else ...[
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: 34,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: EdgeInsetsDirectional.only(start: inset, end: right),
                          children: [
                            FilterChipPill(label: '18+ (NSFW + Mixed)', selected: _cwFilter == 'nsfw', onTap: () => setState(() { _cwFilter = 'nsfw'; _kLimit = 80; })),
                            const SizedBox(width: 8),
                            FilterChipPill(label: 'NSFW Only', selected: _cwFilter == 'nsfw_only', onTap: () => setState(() { _cwFilter = 'nsfw_only'; _kLimit = 80; })),
                            const SizedBox(width: 8),
                            FilterChipPill(label: 'Mixed', selected: _cwFilter == 'mixed', onTap: () => setState(() { _cwFilter = 'mixed'; _kLimit = 80; })),
                            const SizedBox(width: 8),
                            FilterChipPill(label: 'Safe', selected: _cwFilter == 'safe', onTap: () => setState(() { _cwFilter = 'safe'; _kLimit = 80; })),
                            const SizedBox(width: 8),
                            FilterChipPill(label: tr('All'), selected: _cwFilter == 'all', onTap: () => setState(() { _cwFilter = 'all'; _kLimit = 80; })),
                            const SizedBox(width: 16),
                            for (final (i, l) in [null, ...kLangs].indexed) ...[
                              if (i > 0) const SizedBox(width: 8),
                              FilterChipPill(label: l == null ? tr('All languages') : languageName(l), selected: _lang == l, onTap: () => setState(() { _lang = l; _kLimit = 80; })),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SliverToBoxAdapter(child: SizedBox(height: 18)),
                    if (_kLoading)
                      SliverPadding(
                        padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 0),
                        sliver: SliverToBoxAdapter(
                          child: Row(children: [
                            const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                            const SizedBox(width: 12),
                            Text(tr('Loading Keiyoushi extensions catalog…'), style: TextStyle(color: CineAniPlexColors.textDim)),
                          ]),
                        ),
                      )
                    else if (_kError != null)
                      SliverToBoxAdapter(
                        child: Column(children: [
                          EmptyState(icon: Icons.wifi_off_rounded, title: tr("Couldn't load Keiyoushi"), body: _kError!),
                          PillButton(label: tr('Try again'), icon: Icons.refresh_rounded, onTap: () => _loadKeiyoushi(force: true)),
                        ]),
                      )
                    else if (kShown.isEmpty)
                      SliverToBoxAdapter(child: EmptyState(icon: Icons.search_off_rounded, title: tr('No extension matches'), body: tr('Try another name, filter, or language.')))
                    else ...[
                      SliverPadding(
                        padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 14),
                        sliver: SliverList.separated(
                          itemCount: kShown.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 6),
                          itemBuilder: (context, i) {
                            final e = kShown[i];
                            final matched = _matchBuiltIn(e);
                            return _KeiyoushiRow(entry: e, builtIn: matched);
                          },
                        ),
                      ),
                      if (kShown.length < kFiltered.length)
                        SliverPadding(
                          padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 18),
                          sliver: SliverToBoxAdapter(
                            child: Center(
                              child: PillButton(
                                label: tr('Show more ({n} left)', {'n': kFiltered.length - kShown.length}),
                                icon: Icons.expand_more_rounded,
                                onTap: () => setState(() => _kLimit += 80),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ],
                  SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
                ]),
              );
            },
          ),
        ),
      ]),
    );
  }
}

class _KeiyoushiRow extends StatelessWidget {
  const _KeiyoushiRow({required this.entry, this.builtIn});
  final KeiyoushiEntry entry;
  final MangaSite? builtIn;

  @override
  Widget build(BuildContext context) {
    final badge = entry.isNsfw ? '18+ NSFW' : (entry.isMixed ? '18+ Mixed' : 'Safe');
    final about = [
      languageName(entry.primaryLang),
      if (entry.sources.length > 1) '${entry.sources.length} sources',
      'v${entry.versionName}',
      badge,
      if (builtIn != null) tr('Built-in'),
    ].join(' · ');
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 820),
      child: Row(children: [
        Expanded(
          child: Pressable(
            onTap: () {
              if (builtIn != null) {
                Navigator.of(context).push(ShellRoute(child: MangaPage(site: builtIn!)));
              } else if (entry.primaryUrl.isNotEmpty) {
                launchUrl(Uri.parse(entry.primaryUrl), mode: LaunchMode.externalApplication);
              }
            },
            focusRadius: 14,
            builder: (context, hovered, _) => AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: hovered ? CineAniPlexColors.surfaceHi : CineAniPlexColors.surface,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 34,
                    height: 34,
                    child: entry.iconUrl != null
                        ? CachedNetworkImage(
                            imageUrl: entry.iconUrl!,
                            fit: BoxFit.cover,
                            errorWidget: (_, _, _) => Icon(Icons.extension_rounded, size: 20, color: CineAniPlexColors.textDim),
                          )
                        : Icon(Icons.extension_rounded, size: 20, color: CineAniPlexColors.textDim),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    ownText(entry.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    ownText(about, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: entry.isNsfw ? Colors.redAccent.shade100 : CineAniPlexColors.textDim)),
                  ]),
                ),
                Icon(builtIn != null ? Icons.chevron_right_rounded : Icons.open_in_new_rounded, size: 18, color: CineAniPlexColors.textFaint),
              ]),
            ),
          ),
        ),
        if (entry.apkUrl != null) ...[
          const SizedBox(width: 6),
          Pressable(
            onTap: () {
              Clipboard.setData(ClipboardData(text: entry.apkUrl!));
              showToast(
                context,
                ownText(tr('APK link copied (Mihon / Tachiyomi)'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                icon: Icons.check_circle_rounded,
              );
            },
            tooltip: tr('Copy APK link for Mihon'),
            focusRadius: 22,
            builder: (context, hovered, _) => Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(shape: BoxShape.circle, color: hovered ? CineAniPlexColors.surfaceHi : Colors.transparent),
              child: Icon(Icons.android_rounded, size: 18, color: CineAniPlexColors.textDim),
            ),
          ),
        ],
      ]),
    );
  }
}

class _SiteRow extends StatelessWidget {
  const _SiteRow({required this.site, required this.pinned});
  final MangaSite site;
  final bool pinned;

  @override
  Widget build(BuildContext context) {
    final about = [languageName(site.lang), site.lists.map(tr).join(', '), if (!site.searchable) tr('no search'), if (site.nsfw) '18+'].join(' · ');
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 820),
      child: Row(children: [
        Expanded(
          child: Pressable(
            onTap: () => Navigator.of(context).push(ShellRoute(child: MangaPage(site: site))),
            focusRadius: 12,
            builder: (context, hovered, pressed) => AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: hovered ? CineAniPlexColors.surfaceHi : CineAniPlexColors.surface,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(children: [
                Icon(Icons.menu_book_rounded, size: 20, color: CineAniPlexColors.textDim),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    ownText(site.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    ownText('${site.id} · $about', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: CineAniPlexColors.textDim)),
                  ]),
                ),
                Icon(Icons.chevron_right_rounded, color: CineAniPlexColors.textFaint),
              ]),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Pressable(
          onTap: () => MangaSites.togglePin(site),
          tooltip: pinned ? tr('Unpin') : tr('Put first on the Manga page'),
          focusRadius: 22,
          builder: (context, hovered, pressed) => Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(shape: BoxShape.circle, color: hovered ? CineAniPlexColors.surfaceHi : Colors.transparent),
            child: Icon(pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined, size: 20, color: pinned ? CineAniPlexColors.accent : CineAniPlexColors.textDim),
          ),
        ),
      ]),
    );
  }
}

/// Opens the Sources page.
void openMangaSources(BuildContext context) => Navigator.of(context).push(ShellRoute(child: const MangaSourcesPage()));
