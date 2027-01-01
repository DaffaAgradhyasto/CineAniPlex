// Floating frosted-glass 2-line caption/lyric/translation pill, animated mini waveform
// button for PlayerDock/TvDock, and quick mode/language selector sheet.

import 'dart:ui';

import 'package:flutter/material.dart';

import '../../core/lean.dart';
import '../../data/captions/caption_languages.dart';
import '../../data/captions/hybrid_caption_controller.dart';
import '../../features/ai_captions/model_manager.dart';
import '../../core/theme.dart';

/// Draggable 2-line frosted-glass floating caption/lyric/translation pill.
/// Top line: original text (smaller, 70% opacity, toggleable).
/// Bottom line: Google Translate output with smooth highlight animation.
class HybridCaptionPill extends StatefulWidget {
  const HybridCaptionPill({super.key, required this.controller});

  final HybridCaptionController controller;

  @override
  State<HybridCaptionPill> createState() => _HybridCaptionPillState();
}

class _HybridCaptionPillState extends State<HybridCaptionPill> {
  double? _dragX;
  double? _dragY;

  @override
  void initState() {
    super.initState();
    ModelManagerService.instance.init();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        if (!widget.controller.enabled) return const SizedBox.shrink();
        return ValueListenableBuilder<CaptionCue?>(
          valueListenable: widget.controller.currentCue,
          builder: (context, cue, _) {
            if (cue == null || (cue.original.trim().isEmpty && cue.translated.trim().isEmpty)) {
              return const SizedBox.shrink();
            }
            final ax = _dragX ?? widget.controller.pillX;
            final ay = _dragY ?? widget.controller.pillY;
            final targetDef = CaptionLanguages.byCode(widget.controller.targetLang);
            final showTop = widget.controller.showOriginal &&
                cue.original.trim().isNotEmpty &&
                cue.original.trim() != cue.translated.trim();

            final card = Container(
              constraints: const BoxConstraints(maxWidth: 680),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: Lean.on ? 0.80 : 0.48),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.22),
                  width: 0.9,
                ),
                boxShadow: Lean.on
                    ? null
                    : [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.35),
                          blurRadius: 18,
                          offset: const Offset(0, 6),
                        ),
                      ],
              ),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                transitionBuilder: (child, anim) => FadeTransition(
                  opacity: anim,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, 0.14),
                      end: Offset.zero,
                    ).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
                    child: child,
                  ),
                ),
                child: Column(
                  key: ValueKey('${cue.seq}:${cue.translated}'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (showTop)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 3),
                        child: Text(
                          cue.original,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            height: 1.25,
                            color: Colors.white.withValues(alpha: 0.70),
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ),
                    Directionality(
                      textDirection: targetDef.rtl ? TextDirection.rtl : TextDirection.ltr,
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0.72, end: 1.0),
                        duration: const Duration(milliseconds: 300),
                        curve: Curves.easeOut,
                        builder: (context, op, _) => Text(
                          cue.translated.trim().isEmpty ? cue.original : cue.translated,
                          textAlign: TextAlign.center,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w700,
                            height: 1.3,
                            letterSpacing: -0.1,
                            color: Colors.white.withValues(alpha: op),
                            shadows: const [
                              Shadow(blurRadius: 6, color: Colors.black54, offset: Offset(0, 1)),
                            ],
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );

            final blurred = Lean.on
                ? card
                : ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                      child: card,
                    ),
                  );

            return LayoutBuilder(
              builder: (context, box) => Align(
                alignment: Alignment(ax, ay),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: GestureDetector(
                    onPanStart: (_) {
                      _dragX = widget.controller.pillX;
                      _dragY = widget.controller.pillY;
                    },
                    onPanUpdate: (d) {
                      if (box.maxWidth <= 0 || box.maxHeight <= 0) return;
                      setState(() {
                        _dragX = ((_dragX ?? ax) + (d.delta.dx * 2) / box.maxWidth).clamp(-0.9, 0.9);
                        _dragY = ((_dragY ?? ay) + (d.delta.dy * 2) / box.maxHeight).clamp(-0.85, 0.85);
                      });
                    },
                    onPanEnd: (_) {
                      final fx = _dragX;
                      final fy = _dragY;
                      _dragX = null;
                      _dragY = null;
                      if (fx != null && fy != null) {
                        widget.controller.setPillOffset(fx, fy);
                      }
                    },
                    onTap: () => showHybridCaptionSheet(context, widget.controller),
                    child: blurred,
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// Compact mini waveform indicator drawn inside the CC / Translate player dock button.
class MiniSpeechWaveform extends StatefulWidget {
  const MiniSpeechWaveform({super.key, required this.active, this.color = Colors.white});

  final bool active;
  final Color color;

  @override
  State<MiniSpeechWaveform> createState() => _MiniSpeechWaveformState();
}

class _MiniSpeechWaveformState extends State<MiniSpeechWaveform> with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 680),
  );

  @override
  void initState() {
    super.initState();
    if (widget.active) _anim.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant MiniSpeechWaveform oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !_anim.isAnimating) {
      _anim.repeat(reverse: true);
    } else if (!widget.active && _anim.isAnimating) {
      _anim.stop();
      _anim.value = 0.25;
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _anim,
      builder: (context, _) {
        final t = widget.active ? _anim.value : 0.2;
        final h1 = 4.0 + 7.0 * t;
        final h2 = 4.0 + 10.0 * (1.0 - (t - 0.5).abs() * 2);
        final h3 = 4.0 + 7.0 * (1.0 - t);
        return Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            _bar(h1),
            const SizedBox(width: 2),
            _bar(h2),
            const SizedBox(width: 2),
            _bar(h3),
          ],
        );
      },
    );
  }

  Widget _bar(double h) => Container(
    width: 2.2,
    height: h,
    decoration: BoxDecoration(
      color: widget.color,
      borderRadius: BorderRadius.circular(2),
    ),
  );
}

/// Quick control sheet for Hybrid Realtime Lyric, Speech Caption & Auto-Translation.
Future<void> showHybridCaptionSheet(
  BuildContext context,
  HybridCaptionController controller,
) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: const Color(0xFF111218),
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => _HybridCaptionSheetBody(controller: controller),
  );
}

class _HybridCaptionSheetBody extends StatefulWidget {
  const _HybridCaptionSheetBody({required this.controller});
  final HybridCaptionController controller;

  @override
  State<_HybridCaptionSheetBody> createState() => _HybridCaptionSheetBodyState();
}

class _HybridCaptionSheetBodyState extends State<_HybridCaptionSheetBody> {
  String _search = '';

  @override
  void initState() {
    super.initState();
    ModelManagerService.instance.init();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final filtered = [
      for (final lang in CaptionLanguages.targets)
        if (_search.trim().isEmpty ||
            lang.name.toLowerCase().contains(_search.toLowerCase()) ||
            lang.nativeName.toLowerCase().contains(_search.toLowerCase()) ||
            lang.code.toLowerCase().contains(_search.toLowerCase()))
          lang,
    ];

    return SafeArea(
      child: DraggableScrollableSheet(
        initialChildSize: 0.72,
        minChildSize: 0.45,
        maxChildSize: 0.92,
        expand: false,
        builder: (context, scroll) => ListenableBuilder(
          listenable: c,
          builder: (context, _) => Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Icon(Icons.translate_rounded, color: CineAniPlexColors.accent, size: 22),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Live Caption, Lirik & Terjemahan',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: Colors.white),
                      ),
                    ),
                    Switch(
                      value: c.enabled,
                      activeThumbColor: CineAniPlexColors.accent,
                      onChanged: (v) => c.setEnabled(v),
                    ),
                  ],
                ),
                ValueListenableBuilder<String>(
                  valueListenable: c.activeLayer,
                  builder: (context, layer, _) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                      c.enabled
                          ? 'Mesin aktif: $layer (tanpa popup Google Voice) • Tarik kapsul untuk memindah posisi'
                          : 'Nonaktif • Aktifkan untuk lirik LRCLIB, terjemahan subtitle & audio internal senyap',
                      style: const TextStyle(fontSize: 12, color: Colors.white60),
                    ),
                  ),
                ),
                ListenableBuilder(
                  listenable: ModelManagerService.instance,
                  builder: (context, _) {
                    final mgr = ModelManagerService.instance;
                    if (!mgr.isSupported) return const SizedBox.shrink();
                    return ValueListenableBuilder<double?>(
                      valueListenable: mgr.downloadProgress,
                      builder: (context, prog, _) => ValueListenableBuilder<String?>(
                        valueListenable: mgr.downloadStatus,
                        builder: (context, dlStatus, _) => Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    mgr.isReady ? Icons.offline_pin_rounded : Icons.download_rounded,
                                    size: 16,
                                    color: mgr.isReady ? Colors.greenAccent : CineAniPlexColors.accent,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      mgr.isReady
                                          ? 'AI Offline Siap (${mgr.selectedSize.label})'
                                          : (dlStatus ?? 'Model Whisper Offline (Deteksi 99+ bahasa, Subtitles Off)'),
                                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                  if (!mgr.isReady && prog == null)
                                    TextButton(
                                      style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                        minimumSize: Size.zero,
                                        backgroundColor: CineAniPlexColors.accent.withValues(alpha: 0.22),
                                      ),
                                      onPressed: () async {
                                        final ok = await mgr.downloadSelected();
                                        if (ok) await c.onModelReady();
                                      },
                                      child: const Text('Unduh', style: TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700)),
                                    ),
                                  if (prog != null)
                                    TextButton(
                                      style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), minimumSize: Size.zero),
                                      onPressed: mgr.cancelDownload,
                                      child: const Text('Batal', style: TextStyle(color: Colors.white70, fontSize: 11.5)),
                                    ),
                                ],
                              ),
                              if (prog != null) ...[
                                const SizedBox(height: 6),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: LinearProgressIndicator(
                                    value: prog > 0 ? prog : null,
                                    minHeight: 5,
                                    backgroundColor: Colors.white12,
                                    color: CineAniPlexColors.accent,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 6,
                                children: [
                                  for (final sz in AiCaptionModelSize.values)
                                    ChoiceChip(
                                      label: Text(sz.label, style: const TextStyle(fontSize: 11)),
                                      selected: mgr.selectedSize == sz,
                                      visualDensity: VisualDensity.compact,
                                      selectedColor: CineAniPlexColors.accent.withValues(alpha: 0.28),
                                      onSelected: (_) => mgr.selectSize(sz),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final m in CaptionMode.values)
                      ChoiceChip(
                        label: Text(m.label),
                        selected: c.mode == m,
                        selectedColor: CineAniPlexColors.accent.withValues(alpha: 0.28),
                        onSelected: (_) => c.setMode(m),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('Tampilkan baris asli (70% transparan)', style: TextStyle(color: Colors.white, fontSize: 13.5)),
                  value: c.showOriginal,
                  activeThumbColor: CineAniPlexColors.accent,
                  onChanged: c.setShowOriginal,
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Text('Bahasa sumber: ', style: TextStyle(color: Colors.white70, fontSize: 12.5)),
                    Expanded(
                      child: DropdownButton<String>(
                        isExpanded: true,
                        dropdownColor: const Color(0xFF191B24),
                        value: CaptionLanguages.sources.any((l) => l.code == c.sourceLang) ? c.sourceLang : 'auto',
                        style: const TextStyle(color: Colors.white, fontSize: 13),
                        items: [
                          for (final lang in CaptionLanguages.sources)
                            DropdownMenuItem(value: lang.code, child: Text(lang.display, overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: (v) {
                          if (v != null) c.setLanguages(source: v);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  style: const TextStyle(color: Colors.white, fontSize: 13.5),
                  decoration: InputDecoration(
                    hintText: 'Cari bahasa terjemahan (100+ bahasa)...',
                    hintStyle: const TextStyle(color: Colors.white38),
                    prefixIcon: const Icon(Icons.search_rounded, color: Colors.white54, size: 18),
                    filled: true,
                    fillColor: Colors.white.withValues(alpha: 0.08),
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                  onChanged: (v) => setState(() => _search = v),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: ListView.builder(
                    controller: scroll,
                    itemCount: filtered.length,
                    itemBuilder: (context, idx) {
                      final lang = filtered[idx];
                      final selected = c.targetLang.toLowerCase() == lang.code.toLowerCase();
                      return ListTile(
                        dense: true,
                        title: Text(
                          lang.display,
                          style: TextStyle(
                            color: selected ? CineAniPlexColors.accent : Colors.white,
                            fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                          ),
                        ),
                        trailing: selected
                            ? Icon(Icons.check_rounded, color: CineAniPlexColors.accent, size: 18)
                            : null,
                        onTap: () {
                          c.setLanguages(target: lang.code);
                          if (!c.enabled) c.setEnabled(true);
                          Navigator.of(context).pop();
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
