import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zorofin_tv/app_state.dart';
import 'package:zorofin_tv/core/models.dart';
import 'package:zorofin_tv/core/preview_catalog.dart';
import 'package:zorofin_tv/core/session_store.dart';
import 'package:zorofin_tv/extras_state.dart';
import 'package:zorofin_tv/phone/phone_detail.dart';
import 'package:zorofin_tv/phone/phone_scope.dart';
import 'package:zorofin_tv/ui/screens/detail_screen.dart';
import 'package:zorofin_tv/watch_together.dart';

class _Credits extends PreviewCatalog {
  final movie = MediaItem(
    id: 'movie',
    name: 'Test',
    type: 'Movie',
    people: List.generate(
      24,
      (i) => Person(id: 'p$i', name: 'Credit $i', role: 'Role $i'),
    ),
  );

  @override
  Future<MediaItem> item(String id) async => movie;
  @override
  Future<List<MediaItem>> similar(MediaItem item) async => [];
}

Future<void> _noPlay(
  MediaItem item, {
  int? startTicks,
  int? audioIndex,
  int? subtitleIndex,
  bool? burnSubtitles,
}) async => fail('Scrolling started playback');

void main() {
  testWidgets('TV remote can traverse Cast & Crew and return to the actions', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final catalog = _Credits();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DetailScreen(
            catalog: catalog,
            item: catalog.movie,
            revision: 0,
            onOpen: (_) {},
            onPlay: _noPlay,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    bool focused(int i) =>
        find.text('Credit $i').evaluate().any((e) => Focus.of(e).hasFocus);
    // Down enters at the portrait nearest Play, which need not be the first.
    await press(LogicalKeyboardKey.arrowDown);
    final entry = List.generate(24, (i) => i).singleWhere(focused);
    for (var i = entry; i > 0; i--) {
      await press(LogicalKeyboardKey.arrowLeft);
    }
    expect(focused(0), isTrue);
    for (var i = 1; i < 24; i++) {
      await press(LogicalKeyboardKey.arrowRight);
      expect(focused(i), isTrue, reason: 'focus on credit $i');
      final label = tester.getRect(find.text('Credit $i'));
      expect(label.right, lessThanOrEqualTo(1920));
      expect(label.bottom, lessThanOrEqualTo(1080));
    }
    await press(LogicalKeyboardKey.arrowLeft);
    expect(focused(22), isTrue);
    await press(LogicalKeyboardKey.arrowUp);
    expect(focused(22), isFalse);
  });

  for (final width in [393.0, 1194.0]) {
    testWidgets(
      'touch can scroll the cast to the last credit at width $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 852);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({});
        final state = AppState(await SessionStore.open(), deviceName: 'QA')
          ..openPreview();
        final catalog = _Credits();
        final extras = ExtrasState(catalog: catalog, storage: state.storage);
        final together = WatchTogether();
        addTearDown(extras.dispose);
        addTearDown(together.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: PhoneScope(
              state: state,
              catalog: catalog,
              extras: extras,
              together: together,
              open: (_) {},
              play: _noPlay,
              select: (_) {},
              push: (_) async {},
              revision: 0,
              child: PhoneDetailScreen(item: catalog.movie),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Credit 0'));
        await tester.pumpAndSettle();
        final rail = find
            .ancestor(
              of: find.text('Credit 0'),
              matching: find.byType(ListView),
            )
            .first;
        final origin = tester.getCenter(rail);
        for (
          var i = 0;
          i < 24 && find.text('Credit 23').hitTestable().evaluate().isEmpty;
          i++
        ) {
          await tester.dragFrom(origin, Offset(-width * .45, 0));
          await tester.pumpAndSettle();
        }
        expect(find.text('Credit 23').hitTestable(), findsOneWidget);
      },
    );
  }
}
