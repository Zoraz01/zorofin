import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:zorofin_tv/core/jellyfin_client.dart';
import 'package:zorofin_tv/core/library_browse.dart';
import 'package:zorofin_tv/core/models.dart';
import 'package:zorofin_tv/core/requests.dart';
import 'package:zorofin_tv/core/server_address.dart';

void main() {
  test(
    'library options reach server before paging and defaults stay unchanged',
    () async {
      final sent = <http.Request>[];
      final server = ServerAddress.parse('https://example.test/base');
      final client = JellyfinClient(
        server: server,
        identity: const ClientIdentity(
          deviceId: 'fixture',
          deviceName: 'Fixture',
        ),
        session: Session(
          server: server,
          viewer: Viewer(id: 'viewer', name: 'Fixture'),
          token: 'fixture',
          deviceId: 'fixture',
        ),
        httpClient: MockClient((r) async {
          sent.add(r);
          return http.Response(
            jsonEncode({'Items': [], 'TotalRecordCount': 0}),
            200,
          );
        }),
      );
      await client.items(
        type: 'Series',
        start: 60,
        favorites: true,
        options: const LibraryBrowseOptions(
          sort: LibrarySort.year,
          genre: 'Science Fiction',
          unwatched: true,
        ),
      );
      final query = sent.last.url.queryParameters;
      expect(query['sortBy'], 'ProductionYear,SortName');
      expect(query['genres'], 'Science Fiction');
      expect(query['startIndex'], '60');
      expect(query['filters'], 'IsFavorite,IsUnplayed');
      expect(query['includeItemTypes'], 'Series');
      await client.items(type: 'Movie');
      expect(sent.last.url.queryParameters['sortBy'], 'DateCreated,SortName');
      expect(sent.last.url.queryParameters.containsKey('genres'), isFalse);
      expect(sent.last.url.queryParameters.containsKey('filters'), isFalse);
      await client.items(search: 'North', type: 'Series', start: 30);
      expect(sent.last.url.queryParameters['searchTerm'], 'North');
      expect(sent.last.url.queryParameters['includeItemTypes'], 'Series');
      expect(sent.last.url.queryParameters['startIndex'], '30');
    },
  );
  test(
    'only the requested seasons and quality override a queue warning',
    () async {
      final detail = RequestTitle.fromJson({
        'id': 10,
        'mediaType': 'tv',
        'mediaInfo': {
          'status': 5,
          'status4k': 4,
          'requests': [
            for (final id in [1, 2])
              {
                'id': id,
                'is4k': true,
                'status': 2,
                'seasons': [
                  {'seasonNumber': id},
                ],
              },
          ],
          'seasons': [
            {'seasonNumber': 1, 'status4k': 5},
            {'seasonNumber': 2, 'status4k': 3},
          ],
        },
      });
      RequestActivityItem request(int id, {int status = 2, bool? high}) =>
          RequestActivityItem.fromJson({
            'id': id,
            'type': 'tv',
            'tmdbId': 10,
            'mediaStatus': 'Partially Available',
            'requestStatus': status,
            'is4k': high,
          });
      const warning = RequestDownload(
        tmdbId: 10,
        source: 'sonarr',
        status: 'warning',
      );
      const legacy = RequestQueue([warning]);
      expect(legacy.label(request(2), compact: true), 'Partly available');
      expect(legacy.label(request(2)), 'Download needs attention');
      var lookups = 0;
      final rows = await legacy.resolveWarnings(
        [request(1), request(2), request(3, status: 1)],
        (kind, id) async {
          lookups++;
          return detail;
        },
      );
      expect(lookups, 1);
      expect(rows.first.statusLabel, 'Available');
      expect(legacy.label(rows.first), isNull);
      expect(legacy.label(rows[1]), 'Download needs attention');
      expect(rows.last.statusLabel, 'Pending approval');
      final unavailable = await legacy.resolveWarnings([
        request(1),
      ], (kind, id) async => throw StateError('offline'));
      expect(legacy.label(unavailable.single), 'Download needs attention');
      const mixed = RequestQueue([
        warning,
        RequestDownload(tmdbId: 10, source: 'sonarr', status: 'failed'),
      ]);
      expect(
        mixed.label(request(2), compact: true),
        'Download needs attention',
      );
      expect(request(1).isAvailableIn(detail), isTrue);
      expect(request(1, status: 1).isAvailableIn(detail), isFalse);
      expect(request(2).isAvailableIn(detail), isFalse);
      expect(request(3, high: true).isAvailableIn(detail), isFalse);
      expect(request(3, high: false).isAvailableIn(detail), isTrue);
      expect(request(3).isAvailableIn(detail), isFalse);
      const queue = RequestQueue([
        RequestDownload(tmdbId: 10, source: 'sonarr', status: 'downloading'),
        RequestDownload(
          tmdbId: 10,
          source: 'sonarr',
          status: 'completed importBlocked warning',
        ),
      ]);
      expect(queue.label(request(2)), 'Download needs attention');
      expect(queue.label(request(1, status: 3)), isNull);
    },
  );

  test('download zero, unknown, import and pending approval stay truthful', () {
    const zero = RequestDownload(
      tmdbId: 10,
      source: 'sonarr',
      status: 'downloading',
      progress: 0,
    );
    expect(zero.label, 'Downloading · 0%');
    expect(const RequestDownload(status: 'downloading').label, 'Downloading');
    expect(
      const RequestDownload(status: 'completed', progress: 100).label,
      'Adding to library',
    );
    const approved = RequestActivityItem(
      id: 1,
      type: 'tv',
      tmdbId: 10,
      requestStatus: 2,
      mediaStatus: 'Processing',
    );
    const pending = RequestActivityItem(
      id: 2,
      type: 'tv',
      tmdbId: 10,
      requestStatus: 1,
      mediaStatus: 'Pending',
    );
    final queue = RequestQueue([zero]);
    expect(approved.statusLabel, 'Processing');
    expect(queue.download(approved), same(zero));
    expect(pending.statusLabel, 'Pending approval');
    expect(queue.download(pending), isNull);
  });
}
