import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'app_state.dart';
import 'extras_state.dart';
import 'ui/theme.dart';

/// Above the navigator, so pushing a video or Live TV route cannot hide a reply.
class MessageLayer extends StatefulWidget {
  const MessageLayer({
    super.key,
    required this.state,
    required this.phone,
    required this.child,
  });
  final AppState state;
  final bool phone;
  final Widget child;
  @override
  State<MessageLayer> createState() => _MessageLayerState();
}

class _MessageLayerState extends State<MessageLayer>
    with WidgetsBindingObserver {
  final scroll = ScrollController();
  Timer? timer;
  bool active = true;
  ExtrasState? get source {
    final s = widget.state.messageSource.value;
    return s != null && identical(widget.state.catalog, s.catalog) ? s : null;
  }

  ExtrasState? current;
  String? visible;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.state.messageSource.addListener(bind);
    widget.state.addListener(bind);
    FocusManager.instance.addEarlyKeyEventHandler(key);
    bind();
  }

  void bind() {
    if (current == source) return;
    current?.removeListener(changed);
    current?.suspend();
    current = source;
    current?.addListener(changed);
    if (!active) current?.suspend();
    visible = null;
    changed();
  }

  void changed() {
    timer?.cancel();
    final s = current;
    final reply = s?.banners.firstOrNull;
    final id = reply?.notificationKey;
    if (active && reply != null && s != null && s.expandedText == null) {
      if (id == visible && _expires != null) {
        timer = Timer(_expires!.difference(DateTime.now()), s.dismissBanner);
      } else {
        _expires = DateTime.now().add(const Duration(seconds: 12));
        timer = Timer(const Duration(seconds: 12), s.dismissBanner);
      }
    } else {
      _expires = null;
    }
    visible = id;
    if (mounted) setState(() {});
  }

  DateTime? _expires;
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    active = state == AppLifecycleState.resumed;
    if (active) {
      current?.start();
    } else {
      current?.suspend();
    }
    changed();
  }

  KeyEventResult key(KeyEvent e) {
    final s = source, r = s?.banners.firstOrNull;
    if (!active || s == null || r == null || e is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.escape ||
        k == LogicalKeyboardKey.goBack ||
        k == LogicalKeyboardKey.browserBack) {
      s.dismissBanner();
    } else if (k == LogicalKeyboardKey.info ||
        k == LogicalKeyboardKey.contextMenu) {
      unawaited(s.openBanner(r));
    } else if (s.expandedText != null &&
        scroll.hasClients &&
        (k == LogicalKeyboardKey.arrowUp ||
            k == LogicalKeyboardKey.arrowDown)) {
      scroll.jumpTo(
        (scroll.offset + (k == LogicalKeyboardKey.arrowDown ? -160 : 160))
            .clamp(0.0, scroll.position.maxScrollExtent),
      );
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    timer?.cancel();
    scroll.dispose();
    FocusManager.instance.removeEarlyKeyEventHandler(key);
    widget.state.messageSource.removeListener(bind);
    widget.state.removeListener(bind);
    current?.removeListener(changed);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = source,
        r = s?.banners.firstOrNull,
        full = s?.expandedText != null;
    final phone = widget.phone;
    final height = MediaQuery.sizeOf(context).height;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (active && s != null && r != null)
          Positioned.fill(
            child: SafeArea(
              child: Align(
                alignment: full ? Alignment.center : Alignment.bottomCenter,
                child: Padding(
                  padding: EdgeInsets.only(
                    left: 16,
                    right: 16,
                    bottom: full
                        ? 0
                        : phone
                        ? height * .16
                        // The story footer sits below its caption. Use
                        // that gap instead of the video subtitle inset.
                        : height * (s.showingRewind ? .10 : .23),
                  ),
                  child: ExcludeFocus(
                    child: TweenAnimationBuilder<double>(
                      key: ValueKey(r.notificationKey),
                      tween: Tween(begin: 0, end: 1),
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 320),
                      curve: Curves.easeOutCubic,
                      builder: (context, v, child) => Transform.translate(
                        offset: Offset(0, (1 - v) * height * .23),
                        child: Opacity(opacity: v, child: child),
                      ),
                      child: Material(
                        color: const Color(0xf509150f),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(full ? 22 : 60),
                          side: const BorderSide(color: Colors.white24),
                        ),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: phone
                                ? 620
                                : MediaQuery.sizeOf(context).width * .81,
                            maxHeight: height * .72,
                          ),
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: phone ? 14 : 28,
                              vertical: phone ? 6 : 18,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Image.asset(
                                  'assets/images/mark-512.png',
                                  width: phone ? 30 : 48,
                                ),
                                SizedBox(width: phone ? 10 : 18),
                                Flexible(
                                  child: GestureDetector(
                                    onTap: full
                                        ? null
                                        : () => unawaited(s.openBanner(r)),
                                    child: SingleChildScrollView(
                                      controller: scroll,
                                      reverse: full,
                                      physics: full
                                          ? null
                                          : const NeverScrollableScrollPhysics(),
                                      child: Text.rich(
                                        TextSpan(
                                          children: [
                                            TextSpan(
                                              text:
                                                  (r.id.startsWith('session-')
                                                      ? r.issueType
                                                      : 'Zorofin Support') +
                                                  (full ? '\n' : '   '),
                                              style: TextStyle(
                                                color: Zoro.jade,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            TextSpan(
                                              text:
                                                  s.expandedText ??
                                                  r.message.replaceAll(
                                                    RegExp(r'\s+'),
                                                    ' ',
                                                  ),
                                            ),
                                          ],
                                        ),
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: phone ? 15 : 28,
                                        ),
                                        maxLines: full
                                            ? null
                                            : phone
                                            ? 2
                                            : 1,
                                        overflow: full
                                            ? TextOverflow.visible
                                            : TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                                ),
                                if (phone)
                                  IconButton(
                                    tooltip: 'Dismiss message',
                                    onPressed: s.dismissBanner,
                                    icon: const Icon(
                                      Icons.close,
                                      color: Colors.white,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
