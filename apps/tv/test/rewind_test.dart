// Rewind contract and story screen. With ZOROFIN_SCREENSHOTS set to a folder,
// also renders every screen on TV and phone to PNG for review:
//   ZOROFIN_SCREENSHOTS=/tmp/shots flutter test test/rewind_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zorofin_tv/core/catalog.dart';
import 'package:zorofin_tv/core/jellyfin_client.dart';
import 'package:zorofin_tv/core/models.dart';
import 'package:zorofin_tv/core/rewind.dart';
import 'package:zorofin_tv/core/server_address.dart';
import 'package:zorofin_tv/core/server_extras.dart';
import 'package:zorofin_tv/extras_state.dart';
import 'package:zorofin_tv/ui/screens/rewind_screen.dart';
import 'package:zorofin_tv/ui/theme.dart';

final _out = Platform.environment['ZOROFIN_SCREENSHOTS'];
final _story =
    jsonDecode(File('test/fixtures/rewind_screens.json').readAsStringSync())
        as Map<String, dynamic>;
final server = ServerAddress.parse('https://media.example/jellyfin');

JellyfinClient _client(MockClientHandler handler) => JellyfinClient(
  server: server,
  identity: const ClientIdentity(deviceId: 'tv-1', deviceName: 'Zorofin TV'),
  session: Session(
    server: server,
    viewer: Viewer(id: 'u1', name: 'Viewer'),
    token: 'tok',
    deviceId: 'tv-1',
  ),
  httpClient: MockClient(handler),
);

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _posters = {
  '5e': '../../docs/recap/artwork/severance.jpg',
  'be': '../../docs/recap/artwork/the-bear.jpg',
  'd0': '../../docs/recap/artwork/dune.jpg',
};

/// Serves the fixture story, records state actions and returns posters.
({JellyfinClient client, List<String> actions}) _server({
  Map<String, dynamic>? rehearsal,
}) {
  final actions = <String>[];
  final client = _client((request) async {
    final path = request.url.path;
    if (path.endsWith('/rewind/screens')) {
      return _json(rehearsal?['screens'] ?? _story);
    }
    if (path.endsWith('/rewind/state') && request.method == 'POST') {
      final body = jsonDecode(request.body) as Map;
      actions.add(body['action'] as String);
      if (body['action'] == 'claim' && rehearsal != null) {
        return _json(rehearsal['claim']);
      }
      return _json({'ok': true, 'claimed': true});
    }
    if (path.endsWith('/rewind/state')) {
      if (rehearsal != null) return _json(rehearsal['state']);
      return _json({
        'years': [2026],
        'year': 2026,
        'available': true,
        'invite': true,
        'status': 'eligible',
      });
    }
    if (path.contains('/Images/Primary')) {
      final id = path.split('/Items/').last.substring(0, 2);
      final file = _posters[id];
      if (file != null) {
        return http.Response.bytes(
          File(file).readAsBytesSync(),
          200,
          headers: {'content-type': 'image/jpeg'},
        );
      }
    }
    return http.Response('', 404);
  });
  return (client: client, actions: actions);
}

Future<ExtrasState> _extras(Catalog catalog) async {
  SharedPreferences.setMockInitialValues({});
  return ExtrasState(
      catalog: catalog,
      storage: await SharedPreferences.getInstance(),
    )
    ..rewind = RewindState.fromJson({
      'years': [2026],
      'year': 2026,
      'available': true,
      'invite': true,
    });
}

Future<void> _fonts() async {
  final inter = FontLoader('Inter')
    ..addFont(rootBundle.load('assets/fonts/InterVariable.ttf'));
  await inter.load();
  final flutterRoot =
      Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
  final icons = File(
    '$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  if (!icons.existsSync()) return;
  final loader = FontLoader('MaterialIcons')
    ..addFont(Future.value(ByteData.sublistView(await icons.readAsBytes())));
  await loader.load();
}

void _tvSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
    await tester.pump(const Duration(milliseconds: 400));
  }
}

void main() {
  test('screens decode; unknown kinds and bad item ids are dropped', () {
    final story = RewindStory.fromJson({
      ..._story,
      'screens': [
        ...(_story['screens'] as List),
        {'id': 'future', 'kind': 'hologram'},
      ],
    })!;
    expect(story.year, 2026);
    expect(story.screens.map((s) => s.id), [
      'intro',
      'hours',
      'titles',
      'favorite',
      'top',
      'month',
      'genres',
      'persona',
      'requests',
      'award-rewatch',
      'rank',
      'summary',
    ]);
    final hours = story.screens[1];
    expect(hours.big, '183');
    expect(hours.unit, 'hours');
    expect(story.screens[3].items.single.itemId, '5e' * 16);
    expect(story.screens[4].items[3].itemId, isNull);
    expect(story.screens[5].bars.where((b) => b.peak).single.name, 'November');
    expect(story.screens.last.facts.last.value, 'Comfort Watch Champion');
    final bad = RewindScreen.fromJson({
      'id': 'top',
      'kind': 'top',
      'items': [
        {'itemId': '../Users', 'name': 'Nope'},
      ],
    })!;
    expect(bad.items.single.itemId, isNull);
  });

  test('state needs a released year; a missing module means none', () async {
    expect(
      RewindState.fromJson({
        'years': [2025],
        'year': 2026,
        'available': true,
        'invite': true,
      }).invite,
      isFalse,
    );
    final c = _client((request) async {
      expect(request.url.path, '/jellyfin/Zorofin/Companion/rewind/state');
      return http.Response('', 404);
    });
    expect((await c.rewindState()).available, isFalse);
    expect(
      ServerFeatures.fromManifest({
        'schemaVersion': 1,
        'features': {
          'rewind': {'version': 1, 'enabled': true},
        },
      }).rewind,
      isTrue,
    );
  });

  test('client calls the companion routes', () async {
    final s = _server();
    expect((await s.client.rewindState()).title, '2026 Rewind');
    expect(await s.client.rewindAction('claim', 2026), isTrue);
    expect((await s.client.rewindScreens(2026)).screens.length, 12);
    expect(s.actions, ['claim']);
    expect(() => s.client.rewindAction('delete', 2026), throwsA(anything));
  });

  testWidgets(
    'TV: Right and Select move on, Left goes back, last screen completes',
    (tester) async {
      _tvSize(tester);
      final s = _server();
      final catalog = JellyfinCatalog(s.client);
      final extras = await _extras(catalog);
      await tester.pumpWidget(
        MaterialApp(
          theme: Zoro.theme(),
          home: const Scaffold(body: Text('Home')),
          initialRoute: '/story',
          routes: {
            '/story': (_) =>
                RewindStoryScreen(catalog: catalog, extras: extras, year: 2026),
          },
        ),
      );
      await _settle(tester);
      expect(find.text('2026'), findsOneWidget);
      expect(
        extras.rewind.invite,
        isFalse,
        reason: 'opening ends the invitation',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await _settle(tester);
      expect(find.text('This year you watched'.toUpperCase()), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await _settle(tester);
      expect(find.text('Press Select to start'), findsOneWidget);
      expect(find.byIcon(Icons.pause_rounded), findsNothing);
      for (var i = 0; i < 11; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 400));
      }
      await _settle(tester);
      expect(find.text('Watch again'), findsOneWidget);
      expect(s.actions, containsAll(['start', 'complete']));
      await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause);
      await tester.pump();
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await _settle(tester);
      expect(find.text('Press Select to start'), findsOneWidget);
      expect(find.byIcon(Icons.pause_rounded), findsNothing);
      for (var i = 0; i < 11; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 400));
      }
      await _settle(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await _settle(tester);
      expect(find.text('Home'), findsOneWidget);
      expect(s.actions.where((a) => a == 'complete'), hasLength(1));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Home card claims an invitation, Later hides it', (tester) async {
    _tvSize(tester);
    final s = _server();
    final catalog = JellyfinCatalog(s.client);
    final extras = await _extras(catalog);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: extras,
            builder: (_, _) => RewindHomeCard(extras: extras, open: () {}),
          ),
        ),
      ),
    );
    await _settle(tester);
    expect(find.text('Your 2026 Rewind is here'), findsOneWidget);
    await tester.tap(find.text('Later'));
    await _settle(tester);
    expect(find.text('Your 2026 Rewind is here'), findsNothing);
    expect(s.actions, ['claim', 'later']);
  });

  final path = Platform.environment['ZOROFIN_REWIND_REHEARSAL'];
  final rehearsal = path == null
      ? null
      : jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
  if (rehearsal != null) {
    test('decode every screen from the Companion January release', () async {
      final s = _server(rehearsal: rehearsal);
      expect((await s.client.rewindState()).invite, isTrue);
      expect(await s.client.rewindAction('claim', 2026), isTrue);
      final story = await s.client.rewindScreens(2026);
      final screens = rehearsal['screens']['screens'] as List;
      expect(story.screens, isNotEmpty);
      expect(
        story.screens.map((screen) => screen.id),
        screens.map((s) => s['id']),
      );
    });
  }

  for (final (name, size, ratio, phone) in [
    ('tv', const Size(1920, 1080), 1.0, false),
    ('phone', const Size(393, 852), 2.0, true),
  ]) {
    testWidgets('screenshots: $name', (tester) async {
      await tester.runAsync(_fonts);
      tester.view.physicalSize = size * ratio;
      tester.view.devicePixelRatio = ratio;
      addTearDown(tester.view.reset);
      final s = _server(rehearsal: rehearsal);
      final catalog = JellyfinCatalog(s.client);
      final extras = await _extras(catalog);
      await tester.pumpWidget(
        MaterialApp(
          theme: Zoro.theme(),
          debugShowCheckedModeBanner: false,
          home: MediaQuery(
            data: MediaQueryData(
              size: size,
              devicePixelRatio: ratio,
              disableAnimations: true,
            ),
            child: RewindStoryScreen(
              catalog: catalog,
              extras: extras,
              year: 2026,
              phone: phone,
            ),
          ),
        ),
      );
      final ids = ((rehearsal?['screens'] ?? _story)['screens'] as List).map(
        (s) => (s as Map)['id'],
      );
      for (final (i, id) in ids.indexed) {
        expect(id, matches(RegExp(r'^[a-zA-Z0-9_-]+$')));
        await _settle(tester);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 300)),
        );
        await tester.pump();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile(
            Uri.file('$_out/$name-${i.toString().padLeft(2, '0')}-$id.png'),
          ),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      }
      await tester.pumpWidget(const SizedBox());
    }, skip: _out == null);
  }
}
