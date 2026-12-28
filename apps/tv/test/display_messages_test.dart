import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zorofin_tv/app_state.dart';
import 'package:zorofin_tv/core/display_messages.dart';
import 'package:zorofin_tv/core/catalog.dart';
import 'package:zorofin_tv/core/jellyfin_client.dart';
import 'package:zorofin_tv/core/models.dart';
import 'package:zorofin_tv/core/server_address.dart';
import 'package:zorofin_tv/core/server_extras.dart';
import 'package:zorofin_tv/core/session_store.dart';
import 'package:zorofin_tv/core/sync_play_connection.dart';
import 'package:zorofin_tv/extras_state.dart';
import 'package:zorofin_tv/message_layer.dart';

class Channel implements SyncPlayConnection {
  final incoming = StreamController<Map<String, dynamic>>();
  final sent = <String>[];
  @override
  Stream<Map<String, dynamic>> get messages => incoming.stream;
  @override
  Future<void> close() async {
    await incoming.close();
  }

  @override
  void send(String text) => sent.add(text);
}

SupportReply row(String id, [String version = 'v1']) => SupportReply(
  id: id,
  issueType: 'Subtitles',
  message: 'Ready',
  status: 'open',
  updatedAt: version,
  ticketId: 'Tparent1',
);

void main() {
  testWidgets(
    'session hint and poll reconcile through one inbox with exact receipt and history',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final server = ServerAddress.parse('https://example.test/base');
      final inbox = <SupportReply>[row('Thistory')];
      final receipts = <Uri>[];
      final channels = <Channel>[];
      final client = JellyfinClient(
        server: server,
        identity: const ClientIdentity(deviceId: 'dev', deviceName: 'Test'),
        session: Session(
          server: server,
          viewer: Viewer(id: 'test', name: 'Test'),
          token: 'synthetic',
          deviceId: 'dev',
        ),
        httpClient: MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/Zorofin/Capabilities')) {
            return http.Response(
              jsonEncode({
                'schemaVersion': 1,
                'features': {
                  for (final name in ['support', 'notifications'])
                    name: {'enabled': true, 'version': 1},
                },
              }),
              200,
            );
          }
          if (path.endsWith('/support/notifications')) {
            return http.Response(jsonEncode({'notifications': inbox}), 200);
          }
          if (path.endsWith('/support/notifications/Tfirst11/read')) {
            receipts.add(request.url);
            inbox.removeWhere((r) => r.id == 'Tfirst11');
            return http.Response('', 204);
          }
          if (path.endsWith('/support/tickets/Tparent1')) {
            return http.Response(
              jsonEncode({
                'id': 'Tparent1',
                'messages': [
                  {'role': 'viewer', 'text': 'Help'},
                  {'role': 'support', 'text': 'Ready'},
                ],
              }),
              200,
            );
          }
          return http.Response('', 404);
        }),
      );
      final extras = ExtrasState(
        catalog: JellyfinCatalog(client),
        storage: await SharedPreferences.getInstance(),
        connect: (_) async {
          final channel = Channel();
          channels.add(channel);
          return channel;
        },
      );
      addTearDown(extras.dispose);
      extras.start();
      await tester.pump();
      expect(extras.banners, isEmpty);
      expect(extras.unreadCount, 1);
      inbox.add(row('Tfirst11'));
      for (var i = 0; i < 2; i++) {
        channels.last.incoming.add({
          'MessageType': 'GeneralCommand',
          'Data': {
            'Name': 'DisplayMessage',
            'Arguments': {'Header': 'Zorofin support', 'Text': 'Ready'},
          },
        });
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await extras.refreshNotifications(force: true);
      expect(extras.banners, hasLength(1));
      expect(extras.unreadCount, 2);
      expect(receipts, isEmpty);
      await extras.openBanner(extras.replies.last);
      expect(extras.banners, hasLength(1));
      expect(extras.expandedText, contains('You · Help'));
      expect(receipts.single.queryParameters['updatedAt'], 'v1');
      extras.dismissBanner();
      extras.suspend();
      inbox.add(row('Tsecond1'));
      extras.start();
      await tester.pump();
      expect(extras.banners.single.id, 'Tsecond1');
      expect(extras.readReplies.single.id, 'Tfirst11');
      expect(extras.unreadCount, 2);
      extras.suspend();
    },
  );

  test(
    'silent first snapshot, repeated text, reordered snapshots, changed version and account reset',
    () {
      final a = row('Tfirst11'), b = row('Tsecond1');
      final baseline = ReplyBaseline();
      expect(baseline.receive([a]), isEmpty);
      expect(baseline.receive([a, b, b]), [b]);
      expect(baseline.receive([b, a]), isEmpty);
      expect(baseline.receive([row(a.id, 'v2')]), hasLength(1));
      expect(ReplyBaseline().receive([a, b]), isEmpty);
    },
  );
  testWidgets(
    'wire command, capability, keepalive, reconnect and cancellation',
    (tester) async {
      final server = ServerAddress.parse('https://example.test/jf');
      final requests = <http.Request>[];
      final client = JellyfinClient(
        server: server,
        identity: const ClientIdentity(deviceId: 'dev', deviceName: 'Test'),
        session: Session(
          server: server,
          viewer: Viewer(id: 'test', name: 'Test'),
          token: 'synthetic',
          deviceId: 'dev',
        ),
        httpClient: MockClient((r) async {
          requests.add(r);
          return http.Response('', 204);
        }),
      );
      final channels = <Channel>[];
      final events = <DisplayMessage?>[];
      final socket = DisplayConnection(
        client,
        events.add,
        connect: (_) async {
          final channel = Channel();
          channels.add(channel);
          return channel;
        },
      );
      unawaited(socket.run());
      await tester.pump();
      expect(requests.single.url.path, '/jf/Sessions/Capabilities/Full');
      expect(jsonDecode(requests.single.body)['SupportedCommands'], [
        'DisplayMessage',
      ]);
      final channel = channels.single;
      channel.incoming.add({'MessageType': 'ForceKeepAlive'});
      for (final name in ['Pause', 'DisplayMessage']) {
        channel.incoming.add({
          'MessageType': 'GeneralCommand',
          'Data': {
            'Name': name,
            'Arguments': {
              'Text': 'Fixed',
              'Header': 'Zorofin support',
              'TimeoutMs': '12000',
            },
          },
        });
      }
      await tester.pump();
      expect(events.single?.support, true);
      expect(channel.sent.single, contains('KeepAlive'));
      await channel.close();
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      expect(channels, hasLength(2));
      expect(events.last, isNull);
      socket.dispose();
      await tester.pump(const Duration(minutes: 2));
      expect(channels, hasLength(2));
      await client.acknowledgeReply('Tfirst11', '2026-07-04T00:00:00.000Z');
      expect(
        requests.last.url.queryParameters['updatedAt'],
        '2026-07-04T00:00:00.000Z',
      );
      expect(requests.last.method, 'POST');
      expect(requests.last.url.path, '/jf/support/notifications/Tfirst11/read');
      await expectLater(client.supportThread('../tickets'), throwsA(anything));
      expect(requests, hasLength(3));
    },
  );
  for (final phone in [false, true]) {
    testWidgets(
      'compact queue over active route, focus, timeout, open, dismiss and sign out phone=$phone',
      (tester) async {
        tester.view.physicalSize = phone
            ? const Size(390, 844)
            : const Size(1920, 1080);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({});
        final state = AppState(await SessionStore.open(), deviceName: 'Test')
          ..openPreview();
        final extras = ExtrasState(
          catalog: state.catalog!,
          storage: state.storage,
        );
        final focus = FocusNode();
        addTearDown(focus.dispose);
        final a = row('Tfirst11'), b = row('Tsecond1');
        extras.banners.addAll([a, b]);
        state.messageSource.value = extras;
        await tester.pumpWidget(
          MaterialApp(
            home: MessageLayer(
              state: state,
              phone: phone,
              child: Focus(
                focusNode: focus,
                autofocus: true,
                child: const Text('Live TV'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(focus.hasPrimaryFocus, true);
        expect(
          find.textContaining('Ready', findRichText: true),
          findsOneWidget,
        );
        final notice = find.textContaining('Ready', findRichText: true);
        final original = tester.getCenter(notice);
        extras.showingRewind = true;
        await tester.pump();
        if (phone) {
          expect(tester.getCenter(notice), original);
        } else {
          expect(tester.getCenter(notice).dy, greaterThan(original.dy));
        }
        extras.showingRewind = false;
        await tester.pump();
        expect(tester.getCenter(notice), original);
        expect(focus.hasPrimaryFocus, true);
        await tester.pump(const Duration(seconds: 13));
        expect(extras.banners, [b]);
        expect(extras.isReplyRead(a), false);
        await tester.pumpAndSettle();
        if (phone) {
          await tester.tap(find.textContaining('Ready', findRichText: true));
        } else {
          await tester.sendKeyEvent(LogicalKeyboardKey.info);
        }
        await tester.pumpAndSettle();
        expect(extras.isReplyRead(b), true);
        expect(extras.expandedText, 'Ready');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(extras.banners, isEmpty);
        expect(focus.hasPrimaryFocus, true);
        extras.banners.add(a);
        await state.signOut();
        await tester.pump();
        expect(find.textContaining('Ready', findRichText: true), findsNothing);
        await tester.pumpWidget(const SizedBox());
        extras.dispose();
      },
    );
  }
}
