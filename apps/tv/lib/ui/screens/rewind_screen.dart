import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/catalog.dart';
import '../../core/rewind.dart';
import '../../extras_state.dart';
import '../theme.dart';
import '../widgets/focusable.dart';
import '../widgets/media_card.dart' show Artwork;

/// Builds a button; phones pass their own touch-sized style.
typedef RewindButton =
    Widget Function(String label, VoidCallback onPressed, bool primary);

Widget _tvButton(String label, VoidCallback onPressed, bool primary) =>
    ZoroButton(
      label: label,
      primary: primary,
      autofocus: primary,
      onPressed: onPressed,
    );

/// Zorofin Rewind, the same story the web and Apple apps tell, drawn from the
/// companion's `screens` route. TVs: Right/Select moves on, Left goes back,
/// Play/Pause holds, Back closes. Phones: tap the right side to move on, the
/// left to go back, press and hold to pause.
class RewindStoryScreen extends StatefulWidget {
  const RewindStoryScreen({
    super.key,
    required this.catalog,
    required this.extras,
    required this.year,
    this.phone = false,
    this.button = _tvButton,
  });

  final JellyfinCatalog catalog;
  final ExtrasState extras;
  final int year;
  final bool phone;
  final RewindButton button;

  @override
  State<RewindStoryScreen> createState() => _RewindStoryScreenState();
}

class _RewindStoryScreenState extends State<RewindStoryScreen> {
  static const _dwell = Duration(seconds: 8);
  RewindStory? _story;
  bool _failed = false;
  int _index = 0;
  bool _paused = false;
  bool _completed = false;
  Timer? _timer;
  final _focus = FocusNode(debugLabel: 'rewind');

  @override
  void initState() {
    super.initState();
    _load();
    // After this frame: the card on Home listens to the same state.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.extras.rewindHandled('start');
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    try {
      final story = await widget.catalog.client.rewindScreens(widget.year);
      if (!mounted) return;
      setState(() {
        _story = story;
        _index = 0;
      });
      _focus.requestFocus();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  int get _count => _story?.screens.length ?? 0;
  bool get _last => _index >= _count - 1;

  void _schedule() {
    _timer?.cancel();
    if (_story == null || _paused || _index == 0 || _last) return;
    if (MediaQuery.disableAnimationsOf(context)) return;
    _timer = Timer(_dwell, _next);
  }

  void _go(int index) {
    if (index < 0 || index >= _count) return;
    setState(() => _index = index);
    if (_last && !_completed && !(_story?.preview ?? true)) {
      _completed = true;
      unawaited(
        widget.catalog.client
            .rewindAction('complete', widget.year)
            .catchError((_) => false),
      );
    }
    if (!_last) _focus.requestFocus();
  }

  void _next() => _go(_index + 1);
  void _previous() => _go(_index - 1);

  KeyEventResult _key(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowRight) {
      _next();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _previous();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.mediaPlay ||
        key == LogicalKeyboardKey.mediaPause) {
      setState(() => _paused = !_paused);
      return KeyEventResult.handled;
    }
    if (!_last &&
        (key == LogicalKeyboardKey.select ||
            key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter ||
            key == LogicalKeyboardKey.gameButtonA)) {
      _next();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final story = _story;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _schedule();
    });
    final Widget body;
    if (story != null) {
      final screen = story.screens[math.min(_index, _count - 1)];
      body = Stack(
        fit: StackFit.expand,
        children: [
          AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 350),
            child: _RewindPage(
              key: ValueKey(screen.id),
              screen: screen,
              year: story.year,
              catalog: widget.catalog,
              phone: widget.phone,
              button: widget.button,
              restart: () {
                _paused = false;
                _go(0);
              },
              close: () => Navigator.of(context).maybePop(),
            ),
          ),
          if (widget.phone && !_last)
            Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: _previous,
                    onLongPressStart: (_) => setState(() => _paused = true),
                    onLongPressEnd: (_) => setState(() => _paused = false),
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: _next,
                    onLongPressStart: (_) => setState(() => _paused = true),
                    onLongPressEnd: (_) => setState(() => _paused = false),
                  ),
                ),
              ],
            ),
          IgnorePointer(ignoring: !widget.phone, child: _chrome(story)),
        ],
      );
    } else if (_failed) {
      body = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Rewind didn’t load',
              style: Zoro.font(widget.phone ? 22 : 34, weight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            Text(
              'Check your connection and try again.',
              style: Zoro.font(widget.phone ? 16 : 24, color: Zoro.muted),
            ),
            const SizedBox(height: 28),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                widget.button('Try again', _load, true),
                const SizedBox(width: 16),
                widget.button(
                  'Close',
                  () => Navigator.of(context).maybePop(),
                  false,
                ),
              ],
            ),
          ],
        ),
      );
    } else {
      body = Center(child: CircularProgressIndicator(color: Zoro.jade));
    }
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _key,
        child: SafeArea(top: widget.phone, bottom: false, child: body),
      ),
    );
  }

  Widget _chrome(RewindStory story) {
    final p = widget.phone;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: p ? 16 : 80,
        vertical: p ? 10 : 44,
      ),
      child: Column(
        children: [
          Row(
            children: [
              for (var i = 0; i < story.screens.length; i++) ...[
                if (i > 0) SizedBox(width: p ? 4 : 8),
                Expanded(
                  child: Container(
                    height: p ? 3 : 6,
                    decoration: BoxDecoration(
                      color: i <= _index ? Colors.white : Colors.white24,
                      borderRadius: BorderRadius.circular(9),
                    ),
                  ),
                ),
              ],
            ],
          ),
          SizedBox(height: p ? 12 : 22),
          Row(
            children: [
              Image.asset('assets/images/wordmark.png', height: p ? 22 : 40),
              const Spacer(),
              if (story.preview)
                Padding(
                  padding: const EdgeInsets.only(right: 16),
                  child: Text(
                    'Preview',
                    style: Zoro.font(p ? 13 : 22, color: Zoro.muted),
                  ),
                ),
              if (_paused)
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Icon(
                    Icons.pause_rounded,
                    color: Zoro.muted,
                    size: p ? 18 : 28,
                  ),
                ),
              Text(
                '${story.year} Rewind',
                style: Zoro.font(
                  p ? 13 : 24,
                  weight: FontWeight.w600,
                  color: Zoro.muted,
                ),
              ),
              if (p) ...[
                const SizedBox(width: 6),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.close_rounded, color: Zoro.text),
                ),
              ],
            ],
          ),
          const Spacer(),
          if (!_last && !p)
            Text(
              _index == 0
                  ? 'Press Select to start'
                  : '◀ ▶ to move · Play/Pause to hold',
              style: Zoro.font(28, color: Colors.white),
            ),
        ],
      ),
    );
  }
}

const _genreColors = [
  Color(0xFF72E79B),
  Color(0xFF3FAE6C),
  Color(0xFFC9F2D6),
  Color(0xFF2B6E48),
  Color(0xFF8A978E),
  Color(0xFF4A544D),
];

/// Persona and award icons (the web story draws its own line art).
IconData rewindIcon(String? id) => switch (id) {
  'live' => Icons.sensors_rounded,
  'comfort' => Icons.weekend_rounded,
  'binger' => Icons.video_library_rounded,
  'cinephile' => Icons.movie_creation_rounded,
  'night' => Icons.nightlight_round,
  'weekend' => Icons.event_rounded,
  'explorer' => Icons.explore_rounded,
  'curator' || 'requests' => Icons.move_to_inbox_rounded,
  'horror' => Icons.visibility_rounded,
  'generic' => Icons.local_fire_department_rounded,
  'rewatch' => Icons.replay_rounded,
  'movie' => Icons.local_movies_rounded,
  'gems' => Icons.diamond_rounded,
  _ => Icons.favorite_rounded,
};

class _RewindPage extends StatelessWidget {
  const _RewindPage({
    super.key,
    required this.screen,
    required this.year,
    required this.catalog,
    required this.phone,
    required this.button,
    required this.restart,
    required this.close,
  });

  final RewindScreen screen;
  final int year;
  final JellyfinCatalog catalog;
  final bool phone;
  final RewindButton button;
  final VoidCallback restart;
  final VoidCallback close;

  /// TV sizes are 1920x1080 logical pixels; phones scale them down.
  double s(double tv) => phone ? tv * 0.4 : tv;

  /// Text: phones keep it readable (never under 12 points).
  double t(double tv) => phone ? math.max(12, tv * 0.5) : tv;

  Widget poster(
    RewindItem item,
    double width,
    double height, {
    double radius = 14,
  }) => ClipRRect(
    borderRadius: BorderRadius.circular(s(radius)),
    child: SizedBox(
      width: width,
      height: height,
      child: Artwork(
        url: item.itemId == null
            ? null
            : catalog.client.image(item.itemId!, width: (width * 2).round()),
        headers: catalog.imageHeaders,
        title: item.name,
        seed: item.name,
        showTitle: true,
      ),
    ),
  );

  Widget get kicker => Text(
    (screen.kicker ?? '').toUpperCase(),
    style: Zoro.font(
      t(30),
      weight: FontWeight.w600,
      color: Zoro.jade,
    ).copyWith(letterSpacing: s(1.5)),
  );

  Widget lead(double size, {Color color = Colors.white}) => Text(
    screen.lead ?? '',
    style: Zoro.font(
      t(size),
      weight: FontWeight.w700,
      color: color,
    ).copyWith(height: 1.08),
  );

  Widget get sub => screen.sub == null
      ? const SizedBox.shrink()
      : ConstrainedBox(
          constraints: BoxConstraints(maxWidth: s(1200)),
          child: Text(
            screen.sub!,
            style: Zoro.font(t(32), color: Zoro.muted).copyWith(height: 1.3),
          ),
        );

  Widget get value => screen.value == null
      ? const SizedBox.shrink()
      : Text(
          screen.value!,
          style: Zoro.font(t(40), weight: FontWeight.w700, color: Zoro.jade),
        );

  Widget gap(double tv) => SizedBox(height: s(tv), width: s(tv));

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        _background(),
        Padding(
          padding: phone
              ? const EdgeInsets.fromLTRB(24, 90, 24, 40)
              : const EdgeInsets.fromLTRB(140, 150, 140, 110),
          child: Align(
            alignment: phone ? Alignment.centerLeft : Alignment.centerLeft,
            child: _content(context),
          ),
        ),
      ],
    );
  }

  Widget _background() {
    switch (screen.kind) {
      case RewindKind.intro when screen.items.isNotEmpty:
        return Stack(
          fit: StackFit.expand,
          children: [
            Opacity(
              opacity: 0.45,
              child: OverflowBox(
                maxWidth: double.infinity,
                maxHeight: double.infinity,
                child: Transform.rotate(
                  angle: -0.14,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var c = 0; c < 7; c++)
                        Padding(
                          padding: EdgeInsets.only(
                            right: s(18),
                            top: c.isEven ? 0 : s(120),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (var r = 0; r < 4; r++)
                                Padding(
                                  padding: EdgeInsets.only(bottom: s(18)),
                                  child: poster(
                                    screen.items[(c * 4 + r) %
                                        screen.items.length],
                                    s(240),
                                    s(360),
                                  ),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x33000000), Color(0xE6000000)],
                ),
              ),
            ),
          ],
        );
      case RewindKind.badge:
        return const DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(-0.5, -0.1),
              radius: 1.1,
              colors: [Color(0xD91F5A3A), Colors.black],
            ),
          ),
        );
      default:
        return const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF0E1A14), Colors.black],
            ),
          ),
        );
    }
  }

  Widget _content(BuildContext context) {
    final col = CrossAxisAlignment.start;
    switch (screen.kind) {
      case RewindKind.intro:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: col,
          children: [
            kicker,
            FittedBox(
              child: Text(
                screen.big ?? '$year',
                style: Zoro.font(
                  t(260),
                  weight: FontWeight.w800,
                  color: Colors.white,
                ).copyWith(height: 1),
              ),
            ),
            Text(
              screen.lead ?? 'Rewind',
              style: Zoro.font(
                t(86),
                weight: FontWeight.w700,
                color: Zoro.jade,
              ),
            ),
            if (phone) ...[
              gap(60),
              Text('Tap to start', style: Zoro.font(15, color: Colors.white60)),
            ],
          ],
        );
      case RewindKind.text:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: col,
          children: [kicker, gap(24), lead(64), gap(24), sub],
        );
      case RewindKind.stat:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: col,
          children: [
            kicker,
            FittedBox(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    screen.big ?? '',
                    style: Zoro.font(
                      t(230),
                      weight: FontWeight.w800,
                      color: screen.accent ? Zoro.jade : Colors.white,
                    ),
                  ),
                  if (screen.unit != null) ...[
                    gap(22),
                    Text(
                      screen.unit!,
                      style: Zoro.font(
                        t(64),
                        weight: FontWeight.w700,
                        color: Zoro.jade,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (screen.lead != null) lead(48),
            gap(18),
            sub,
          ],
        );
      case RewindKind.hero:
        final item = screen.items.firstOrNull;
        final copy = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: col,
          children: [kicker, gap(20), lead(76), gap(20), value, gap(16), sub],
        );
        if (item == null) return copy;
        final art = poster(item, s(400), s(600), radius: 22);
        return phone
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: col,
                children: [art, gap(70), copy],
              )
            : Row(
                children: [
                  art,
                  gap(70),
                  Expanded(child: copy),
                ],
              );
      case RewindKind.top:
        final tiles = [
          for (final (i, item) in screen.items.indexed)
            phone
                ? Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 28,
                          child: Text(
                            '${i + 1}',
                            style: Zoro.font(
                              22,
                              weight: FontWeight.w800,
                              color: Zoro.jade,
                            ),
                          ),
                        ),
                        poster(item, 44, 66, radius: 16),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text(
                            item.name,
                            maxLines: 2,
                            style: Zoro.font(16, weight: FontWeight.w600),
                          ),
                        ),
                        Text(
                          '${item.hours} h',
                          style: Zoro.font(14, color: Zoro.muted),
                        ),
                      ],
                    ),
                  )
                : SizedBox(
                    width: 260,
                    child: Column(
                      crossAxisAlignment: col,
                      children: [
                        Stack(
                          clipBehavior: Clip.none,
                          children: [
                            poster(item, 260, 390, radius: 16),
                            Positioned(
                              left: 14,
                              bottom: -34,
                              child: Text(
                                '${i + 1}',
                                style:
                                    Zoro.font(
                                      96,
                                      weight: FontWeight.w800,
                                      color: Colors.white,
                                    ).copyWith(
                                      shadows: const [
                                        Shadow(
                                          blurRadius: 10,
                                          color: Colors.black,
                                        ),
                                      ],
                                    ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 40),
                        Text(
                          item.name,
                          maxLines: 2,
                          style: Zoro.font(26, weight: FontWeight.w600),
                        ),
                        Text(
                          '${item.hours} h',
                          style: Zoro.font(22, color: Zoro.muted),
                        ),
                      ],
                    ),
                  ),
        ];
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: col,
          children: [
            kicker,
            gap(16),
            lead(56),
            gap(30),
            phone
                ? Column(children: tiles)
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 34,
                    children: tiles,
                  ),
          ],
        );
      case RewindKind.months:
        final barWidth = phone ? 18.0 : 64.0;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: col,
          children: [
            kicker,
            gap(16),
            lead(64),
            gap(16),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: screen.value ?? '',
                    style: Zoro.font(
                      t(34),
                      weight: FontWeight.w700,
                      color: Zoro.jade,
                    ),
                  ),
                  TextSpan(
                    text: ' ${screen.sub ?? ''}',
                    style: Zoro.font(t(34), color: Zoro.muted),
                  ),
                ],
              ),
            ),
            gap(40),
            SizedBox(
              height: s(360),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                spacing: phone ? 8 : 22,
                children: [
                  for (final bar in screen.bars)
                    Semantics(
                      label: '${bar.name}: ${bar.hours} hours',
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Container(
                            width: barWidth,
                            height: math.max(
                              bar.share > 0 ? s(6) : 0,
                              s(300) * bar.share,
                            ),
                            decoration: BoxDecoration(
                              color: bar.peak ? Zoro.jade : Colors.white24,
                              borderRadius: BorderRadius.circular(s(8)),
                            ),
                          ),
                          gap(12),
                          Text(
                            bar.label,
                            style: Zoro.font(
                              t(24),
                              weight: FontWeight.w600,
                              color: bar.peak ? Zoro.jade : Zoro.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      case RewindKind.genres:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: col,
          children: [
            kicker,
            gap(20),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: screen.lead ?? ''),
                  if (screen.sub != null)
                    TextSpan(
                      text: ' ${screen.sub}',
                      style: const TextStyle(color: Zoro.muted),
                    ),
                ],
              ),
              style: Zoro.font(
                t(64),
                weight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
            gap(36),
            SizedBox(
              height: s(64),
              child: Row(
                spacing: s(6),
                children: [
                  for (final (i, g) in screen.genres.indexed)
                    Expanded(
                      flex: math.max(1, (g.share * 1000).round()),
                      child: Container(
                        decoration: BoxDecoration(
                          color:
                              _genreColors[math.min(
                                i,
                                _genreColors.length - 1,
                              )],
                          borderRadius: BorderRadius.circular(s(10)),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            gap(30),
            Wrap(
              spacing: s(40),
              runSpacing: s(16),
              children: [
                for (final (i, g) in screen.genres.indexed)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: s(20),
                        height: s(20),
                        decoration: BoxDecoration(
                          color:
                              _genreColors[math.min(
                                i,
                                _genreColors.length - 1,
                              )],
                          shape: BoxShape.circle,
                        ),
                      ),
                      gap(12),
                      Text(
                        g.name,
                        style: Zoro.font(t(28), weight: FontWeight.w500),
                      ),
                      gap(10),
                      Text(
                        '${g.percent}%',
                        style: Zoro.font(t(28), color: Zoro.muted),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        );
      case RewindKind.badge:
        final badge = Container(
          width: s(340),
          height: s(340),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Zoro.jade.withValues(alpha: 0.12),
            border: Border.all(
              color: Zoro.jade.withValues(alpha: 0.5),
              width: s(3),
            ),
          ),
          child: Icon(rewindIcon(screen.icon), size: s(140), color: Zoro.jade),
        );
        final copy = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: col,
          children: [
            kicker,
            gap(18),
            lead(80),
            gap(18),
            value,
            gap(14),
            sub,
            if (screen.tag != null) ...[
              gap(24),
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: s(18),
                  vertical: s(8),
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: Zoro.jade.withValues(alpha: 0.6)),
                ),
                child: Text(
                  screen.tag!,
                  style: Zoro.font(
                    t(22),
                    weight: FontWeight.w600,
                    color: Zoro.jade,
                  ),
                ),
              ),
            ],
          ],
        );
        return phone
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: col,
                children: [badge, gap(80), copy],
              )
            : Row(
                children: [
                  badge,
                  gap(80),
                  Expanded(child: copy),
                ],
              );
      case RewindKind.summary:
        return _summary();
    }
  }

  Widget _summary() {
    final first = screen.items.firstOrNull;
    final card = Container(
      width: phone ? double.infinity : 1100,
      padding: EdgeInsets.all(phone ? 20 : 50),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF173826), Color(0xFF0D1511)],
        ),
        borderRadius: BorderRadius.circular(phone ? 22 : 36),
        border: Border.all(color: Zoro.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (first != null) ...[poster(first, s(220), s(330)), gap(34)],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'TOP TITLES',
                      style: Zoro.font(
                        t(22),
                        weight: FontWeight.w600,
                        color: Zoro.muted,
                      ),
                    ),
                    gap(12),
                    for (final (i, item) in screen.items.indexed)
                      Padding(
                        padding: EdgeInsets.only(bottom: s(10)),
                        child: Row(
                          children: [
                            Text(
                              '${i + 1}  ',
                              style: Zoro.font(
                                t(30),
                                weight: FontWeight.w700,
                                color: Zoro.jade,
                              ),
                            ),
                            Expanded(
                              child: Text(
                                item.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Zoro.font(
                                  t(30),
                                  weight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          gap(34),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final fact in screen.facts)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        fact.label.toUpperCase(),
                        style: Zoro.font(
                          t(20),
                          weight: FontWeight.w600,
                          color: Zoro.muted,
                        ),
                      ),
                      gap(8),
                      Text(
                        fact.value,
                        maxLines: phone ? 3 : 2,
                        style: Zoro.font(t(40), weight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          gap(34),
          Row(
            children: [
              Image.asset('assets/images/wordmark.png', height: s(40)),
              const Spacer(),
              Text(
                '$year Rewind',
                style: Zoro.font(
                  t(24),
                  weight: FontWeight.w600,
                  color: Zoro.muted,
                ),
              ),
            ],
          ),
        ],
      ),
    );
    final buttons = [
      button('Watch again', restart, true),
      SizedBox(width: phone ? 12 : 0, height: phone ? 0 : 24),
      button('Done', close, false),
    ];
    return phone
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              card,
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: buttons,
              ),
            ],
          )
        : Row(
            children: [
              card,
              const SizedBox(width: 80),
              // The story already owns route focus. Give these controls
              // a fresh scope so Watch again can take focus on arrival.
              FocusScope(
                autofocus: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: buttons,
                ),
              ),
            ],
          );
  }
}

/// January Home card. Showing it counts as one of the two invitations.
class RewindHomeCard extends StatefulWidget {
  const RewindHomeCard({
    super.key,
    required this.extras,
    required this.open,
    this.phone = false,
    this.button,
  });

  final ExtrasState extras;
  final VoidCallback open;
  final bool phone;
  final RewindButton? button;

  @override
  State<RewindHomeCard> createState() => _RewindHomeCardState();
}

class _RewindHomeCardState extends State<RewindHomeCard> {
  bool _claimed = false;
  bool _claiming = false;

  @override
  Widget build(BuildContext context) {
    final rewind = widget.extras.rewind;
    final year = rewind.year;
    if (!rewind.invite || year == null) return const SizedBox.shrink();
    if (!_claimed) {
      if (!_claiming) {
        _claiming = true;
        widget.extras.claimRewindInvite().then((ok) {
          if (mounted) setState(() => _claimed = ok);
        });
      }
      return const SizedBox.shrink();
    }
    final p = widget.phone;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: p ? 16 : Zoro.gutter),
      child: Container(
        padding: EdgeInsets.all(p ? 20 : 44),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF163323), Zoro.panel],
          ),
          borderRadius: BorderRadius.circular(p ? 18 : 28),
          border: Border.all(color: Zoro.border),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'YOUR YEAR ON ZOROFIN',
                    style: Zoro.font(
                      p ? 12 : 22,
                      weight: FontWeight.w600,
                      color: Zoro.jade,
                    ),
                  ),
                  SizedBox(height: p ? 6 : 12),
                  Text(
                    'Your $year Rewind is here',
                    style: Zoro.font(p ? 22 : 44, weight: FontWeight.w700),
                  ),
                  SizedBox(height: p ? 6 : 10),
                  Text(
                    'Your hours, top titles and viewer type. Only you can see it.',
                    style: Zoro.font(p ? 14 : 24, color: Zoro.muted),
                  ),
                  SizedBox(height: p ? 14 : 24),
                  Wrap(
                    spacing: p ? 10 : 20,
                    runSpacing: 10,
                    children: [
                      (widget.button ?? _cardButton)(
                        'Watch your Rewind',
                        widget.open,
                        true,
                      ),
                      (widget.button ?? _cardButton)(
                        'Later',
                        () => widget.extras.rewindHandled('later'),
                        false,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (!p || MediaQuery.sizeOf(context).width > 420)
              Text(
                '$year',
                style: Zoro.font(
                  p ? 56 : 150,
                  weight: FontWeight.w800,
                  color: Zoro.jade.withValues(alpha: 0.9),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Home card buttons never take focus on their own: Home keeps its own start.
Widget _cardButton(String label, VoidCallback onPressed, bool primary) =>
    ZoroButton(label: label, primary: primary, onPressed: onPressed);
