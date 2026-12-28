import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/preferences.dart';
import '../theme.dart';

/// Apple TV `PreviewShelf` behaviour around a Home poster row: while a card in
/// the row has focus, the cards drop their captions and the focused title's
/// name, facts and two-line overview show under the row. The row height and
/// the info block glide together so moving between rows does not jump.
class PreviewRow extends StatefulWidget {
  const PreviewRow({
    super.key,
    required this.height,
    required this.captionHeight,
    required this.builder,
  });

  /// Height of the card strip with captions.
  final double height;

  /// Part of [height] taken by the captions under the cards.
  final double captionHeight;

  /// Builds the card strip. Cards call `focused(item)` when they gain focus.
  final Widget Function(BuildContext context, ValueChanged<MediaItem> focused)
  builder;

  @override
  State<PreviewRow> createState() => _PreviewRowState();
}

class _PreviewRowState extends State<PreviewRow> {
  MediaItem? _focused;

  /// Captions stay hidden until the strip has grown back, so they never
  /// overflow a card mid-animation.
  bool _captionsHidden = false;

  void _focus(MediaItem item) {
    if (_focused?.id != item.id || !_captionsHidden) {
      setState(() {
        _focused = item;
        _captionsHidden = true;
      });
    }
  }

  void _leave() {
    if (_focused == null) return;
    final instant = Preferences.valueOf(context).reduceMotion;
    setState(() {
      _focused = null;
      if (instant) _captionsHidden = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final still = Preferences.valueOf(context).reduceMotion;
    final duration = still ? Duration.zero : const Duration(milliseconds: 320);
    final focused = _focused;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (has) {
        if (!has) _leave();
      },
      child: PreviewRowScope(
        captionsHidden: _captionsHidden,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AnimatedContainer(
              duration: duration,
              curve: Curves.easeInOut,
              onEnd: () {
                if (_focused == null && _captionsHidden && mounted) {
                  setState(() => _captionsHidden = false);
                }
              },
              height: focused == null
                  ? widget.height
                  : widget.height - widget.captionHeight,
              child: widget.builder(context, _focus),
            ),
            AnimatedSize(
              duration: duration,
              curve: Curves.easeInOut,
              alignment: Alignment.topLeft,
              child: AnimatedSwitcher(
                duration: still
                    ? Duration.zero
                    : const Duration(milliseconds: 200),
                child: focused == null
                    ? const SizedBox(width: double.infinity)
                    : Padding(
                        key: ValueKey(focused.id),
                        padding: const EdgeInsets.fromLTRB(
                          Zoro.gutter,
                          0,
                          Zoro.gutter,
                          8,
                        ),
                        child: PreviewInfo(item: focused),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Tells cards in a focused preview row to hide their captions.
class PreviewRowScope extends InheritedWidget {
  const PreviewRowScope({
    super.key,
    required this.captionsHidden,
    required super.child,
  });

  final bool captionsHidden;

  static bool captionsHiddenOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<PreviewRowScope>()
          ?.captionsHidden ??
      false;

  @override
  bool updateShouldNotify(PreviewRowScope old) =>
      old.captionsHidden != captionsHidden;
}

/// The focused title's name, year, rating, length, genres and overview
/// (Apple `PreviewShelf.info`).
class PreviewInfo extends StatelessWidget {
  const PreviewInfo({super.key, required this.item});

  final MediaItem item;

  @override
  Widget build(BuildContext context) {
    final muted = Zoro.font(22, color: Zoro.muted);
    final rating = item.officialRating;
    final overview = item.overview?.replaceAll(RegExp(r'<[^>]+>'), '').trim();
    final facts = <Widget>[
      if (item.productionYear != null) Text('${item.productionYear}'),
      if (rating != null && rating.isNotEmpty)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: Zoro.muted, width: 1.5),
          ),
          child: Text(
            rating,
            style: Zoro.font(18, weight: FontWeight.w600, color: Zoro.muted),
          ),
        ),
      if (!item.isSeries && item.durationLabel.isNotEmpty)
        Text(item.durationLabel),
      if (item.genres.isNotEmpty) Text(item.genres.take(2).join(' · ')),
    ];
    return Semantics(
      container: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            item.displayTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Zoro.font(40, weight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          if (facts.isNotEmpty)
            DefaultTextStyle(
              style: muted,
              child: Wrap(
                spacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: facts,
              ),
            ),
          if (overview != null && overview.isNotEmpty) ...[
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1100),
              // Always two lines tall, so the row keeps one height.
              child: SizedBox(
                height: 2 * 22 * 1.35,
                child: Text(
                  overview,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Zoro.font(22).copyWith(height: 1.3),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
