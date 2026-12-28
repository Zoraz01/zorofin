import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zorofin_tv/app_state.dart';
import 'package:zorofin_tv/core/errors.dart';
import 'package:zorofin_tv/core/jellyfin_client.dart';
import 'package:zorofin_tv/core/models.dart';
import 'package:zorofin_tv/core/requests.dart';
import 'package:zorofin_tv/core/server_address.dart';
import 'package:zorofin_tv/core/session_store.dart';
import 'package:zorofin_tv/main.dart';
import 'package:zorofin_tv/ui/screens/requests_screen.dart';

const identity = ClientIdentity(deviceId: 'dev-1', deviceName: 'Test TV');

void main() {
  final server = ServerAddress.parse('https://example.com/jf');
  final session = Session(
    server: server,
    viewer: Viewer(id: 'u1', name: 'Zo'),
    token: 'tok',
    deviceId: 'dev-1',
  );

  group('submission', () {
    late List<http.Request> posts;
    late http.Response Function() postResponse;
    late Map<String, dynamic> movie;

    JellyfinClient client() => JellyfinClient(
      server: server,
      identity: identity,
      session: session,
      httpClient: MockClient((r) async {
        final path = r.url.path;
        if (path.endsWith('user-status')) {
          return http.Response(
            jsonEncode({'active': true, 'userFound': true}),
            200,
          );
        }
        if (path.endsWith('quota')) {
          return http.Response(
            jsonEncode({
              'movie': {'limit': 5, 'used': 1, 'days': 7},
            }),
            200,
          );
        }
        if (path.endsWith('/movie/42')) {
          return http.Response(jsonEncode(movie), 200);
        }
        if (path.endsWith('/request') && r.method == 'POST') {
          posts.add(r);
          return postResponse();
        }
        return http.Response('', 404);
      }),
    );

    Future<RequestSubmissionService> service() async {
      SharedPreferences.setMockInitialValues({});
      final c = client();
      return RequestSubmissionService(
        c,
        RequestJournal(
          read: (await SharedPreferences.getInstance()).getString,
          write: (await SharedPreferences.getInstance()).setString,
          server: server.url.toString(),
          viewerId: 'u1',
        ),
      );
    }

    setUp(() {
      posts = [];
      movie = {'id': 42, 'title': 'Northbound', 'mediaType': 'movie'};
      postResponse = () =>
          http.Response(jsonEncode({'id': 7, 'status': 1}), 201);
    });

    test('checks the title and limit, then posts once', () async {
      final s = await service();
      final receipt = await s.submit(
        RequestIntent(kind: RequestKind.movie, id: 42),
      );
      expect(receipt.id, 7);
      expect(jsonDecode(posts.single.body), {
        'mediaType': 'movie',
        'mediaId': 42,
        'is4k': false,
      });
      // The receipt blocks a duplicate on this device.
      await expectLater(
        s.submit(RequestIntent(kind: RequestKind.movie, id: 42)),
        throwsA(RequestFailure.alreadyRequested),
      );
      expect(posts, hasLength(1));
    });

    test('a lost response is unconfirmed and never resent', () async {
      postResponse = () => http.Response('', 502);
      final s = await service();
      await expectLater(
        s.submit(RequestIntent(kind: RequestKind.movie, id: 42)),
        throwsA(RequestFailure.unconfirmed),
      );
      await expectLater(
        s.submit(RequestIntent(kind: RequestKind.movie, id: 42)),
        throwsA(RequestFailure.unconfirmed),
      );
      expect(posts, hasLength(1));
      // Another attempt is allowed only after a minute has passed.
      await expectLater(
        s.allowAnotherAttempt(RequestKind.movie, 42),
        throwsA(RequestFailure.inProgress),
      );
    });

    test('an explicit refusal clears the receipt', () async {
      postResponse = () => http.Response('', 429);
      final s = await service();
      await expectLater(
        s.submit(RequestIntent(kind: RequestKind.movie, id: 42)),
        throwsA(RequestFailure.rejected),
      );
      expect(s.journal.entries(), isEmpty);
    });

    test('an available movie cannot be requested', () async {
      movie['mediaInfo'] = {'status': 5};
      final s = await service();
      await expectLater(
        s.submit(RequestIntent(kind: RequestKind.movie, id: 42)),
        throwsA(RequestFailure.alreadyRequested),
      );
      expect(posts, isEmpty);
    });
  });

  test('TV requests need every missing season unless partial is on', () {
    final title = RequestTitle(
      id: 9,
      mediaType: 'tv',
      seasons: const [
        RequestSeason(seasonNumber: 1, episodeCount: 8),
        RequestSeason(seasonNumber: 2, episodeCount: 8),
      ],
      mediaInfo: const RequestMediaInfo(
        status: 4,
        seasons: [RequestSeason(seasonNumber: 1, status: 5)],
      ),
    );
    const whole = RequestSeasonSettings(partialRequestsEnabled: false);
    RequestIntent intent(List<int> seasons) =>
        RequestIntent(kind: RequestKind.tv, id: 9, seasons: seasons);
    intent([2]).validate(title, settings: whole);
    expect(
      () => intent([1, 2]).validate(title, settings: whole),
      throwsA(RequestFailure.invalidSelection),
    );
    expect(
      () => intent([2]).validate(
        title,
        settings: whole,
        quota: const RequestQuota(tv: RequestQuotaLimit(limit: 3, used: 3)),
      ),
      throwsA(RequestFailure.quota),
    );
  });

  test('artwork comes only from TMDB', () {
    expect(
      RequestArtwork.path('/abc.jpg').toString(),
      'https://image.tmdb.org/t/p/w342/abc.jpg',
    );
    expect(RequestArtwork.path('../x.jpg'), isNull);
    expect(
      RequestArtwork.absolute('https://evil.example/t/p/w500/abc.jpg'),
      isNull,
    );
  });

  testWidgets('preview Requests browses and opens a title', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final state = AppState(await SessionStore.open(), deviceName: 'Test TV');
    await tester.pumpWidget(ZorofinTvApp(state: state));
    state.openPreview();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Requests'));
    await tester.pumpAndSettle();
    expect(find.text('Discover'), findsOneWidget);
    expect(find.text('My requests'), findsOneWidget);
    expect(find.text('Trending now'), findsOneWidget);

    await tester.tap(find.text('Northbound').first);
    await tester.pumpAndSettle();
    expect(find.text('Request movie'), findsOneWidget);
    expect(find.textContaining('fictional title'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('Browse request categories'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Coming soon on TV'));
    await tester.pumpAndSettle();
    expect(find.text('Coming soon on TV'), findsOneWidget);
    expect(find.text('Wild Blue'), findsWidgets);

    // Genre, studio and network tiles open a sorted browse page.
    await tester.tap(find.text('Discover'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Tideline Studios'),
      300,
      scrollable: find
          .descendant(
            of: find.byType(RequestsScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Studios'), findsOneWidget);
    await tester.tap(find.text('Tideline Studios'));
    await tester.pumpAndSettle();
    expect(find.text('STUDIO · MOVIES'), findsOneWidget);
    expect(find.text('Top rated'), findsOneWidget);
    expect(find.text('Hide available'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Back to Discover'));
    await tester.pumpAndSettle();
    expect(find.text('STUDIO · MOVIES'), findsNothing);
  });

  group('browse', () {
    test('tiles keep valid, unique entries in order', () {
      final tiles = RequestBrowseTiles.fromJson({
        'movieGenres': [
          {'id': 28, 'name': 'Action', 'backdropPath': '/a.jpg'},
          {'id': 28, 'name': 'Action again'},
          {'id': 0, 'name': 'Zero'},
          {'id': 12, 'name': '  '},
          'junk',
          {'id': 35, 'name': 'Comedy'},
        ],
        'studios': [
          {'id': 2, 'name': 'Disney', 'logoPath': '/d.png'},
        ],
        'networks': 'not a list',
      });
      expect(tiles.movieGenres.map((g) => g.name), ['Action', 'Comedy']);
      expect(tiles.movieGenres.first.backdropPath, '/a.jpg');
      expect(tiles.tvGenres, isEmpty);
      expect(tiles.studios.single.logoPath, '/d.png');
      expect(tiles.networks, isEmpty);
    });

    test('targets only pair studios with movies and networks with TV', () {
      const studio = RequestCompanyTile(2, 'Disney');
      final target = RequestBrowseTarget.studio(studio);
      expect(target.kicker, 'Studio · Movies');
      expect(target.query, {'sort': 'popular', 'studio': '2'});
      expect(target.sorted(RequestBrowseSort.top).query['sort'], 'top');
      expect(target.isValid, isTrue);
      expect(
        const RequestBrowseTarget(
          kind: RequestKind.tv,
          filter: RequestBrowseFilter.studio,
          id: 2,
          name: 'Disney',
        ).isValid,
        isFalse,
      );
      expect(
        RequestBrowseTarget.network(const RequestCompanyTile(213, 'N')).kind,
        RequestKind.tv,
      );
    });

    test('catalog pages read the plugin route and fill in the kind', () async {
      final seen = <Uri>[];
      final client = JellyfinClient(
        server: server,
        identity: identity,
        session: session,
        httpClient: MockClient((r) async {
          seen.add(r.url);
          return http.Response(
            jsonEncode({
              'results': [
                {'id': 5, 'name': 'Show'},
              ],
              'totalPages': 3,
            }),
            200,
          );
        }),
      );
      final page = await client.requestCatalog(
        RequestBrowseTarget.network(const RequestCompanyTile(213, 'Netflix')),
        page: 2,
      );
      expect(seen.single.path, '/jf/Zorofin/Requests/catalog/tv');
      expect(seen.single.queryParameters, {
        'sort': 'popular',
        'network': '213',
        'page': '2',
      });
      expect(page.results.single.kind, RequestKind.tv);
      expect(page.totalPages, 3);
      await expectLater(
        client.requestCatalog(
          RequestBrowseTarget.genre(
            const RequestGenreTile(1, 'Action'),
            RequestKind.movie,
          ),
          page: 501,
        ),
        throwsA(isA<ClientError>()),
      );
    });

    test('artwork for tiles comes only from TMDB', () {
      expect(
        RequestArtwork.backdrop('/b.jpg').toString(),
        'https://image.tmdb.org/t/p/w780/b.jpg',
      );
      expect(
        RequestArtwork.logo('/l.png').toString(),
        'https://image.tmdb.org/t/p/w500_filter(duotone,ffffff,bababa)/l.png',
      );
      expect(RequestArtwork.logo('../l.png'), isNull);
    });
  });
}
