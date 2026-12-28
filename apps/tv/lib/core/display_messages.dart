import 'dart:async';
import 'jellyfin_client.dart';
import 'server_extras.dart';
import 'sync_play.dart';

class DisplayMessage {
  const DisplayMessage(this.header, this.text);
  final String header, text;
  bool get support => header.toLowerCase() == 'zorofin support';
  static DisplayMessage? parse(Map<String, dynamic> packet) {
    final data = packet['Data'];
    if (packet['MessageType'] != 'GeneralCommand' ||
        data is! Map ||
        data['Name'] != 'DisplayMessage') {
      return null;
    }
    final args = data['Arguments'];
    if (args is! Map) return null;
    final text = args['Text'], title = args['Header'];
    if (text is! String || text.trim().isEmpty || text.length > 16384) {
      return null;
    }
    return DisplayMessage(
      title is String && title.isNotEmpty && title.length <= 100
          ? title
          : 'Server message',
      text,
    );
  }
}

/// Keep receipt state separate from the transient display baseline.
class ReplyBaseline {
  bool _ready = false;
  final _known = <String>{};
  List<SupportReply> receive(List<SupportReply> rows) {
    final result = [
      for (final r in rows)
        if (_known.add('${r.id}|${r.updatedAt}') && _ready) r,
    ];
    _ready = true;
    return result;
  }
}

/// Independent from Watch Together. No shared player commands or group joins.
class DisplayConnection {
  DisplayConnection(
    this.client,
    this.deliver, {
    this.connect = connectSyncPlay,
  });
  final JellyfinClient client;
  final SyncPlayConnector connect;
  final void Function(DisplayMessage?) deliver;
  SyncPlayConnection? _socket;
  Timer? _retry;
  int _attempt = 0;
  bool _stopped = false;
  Future<void> run() async {
    if (_stopped) return;
    try {
      final socket = await connect(client);
      if (_stopped) {
        await socket.close();
        return;
      }
      _socket = socket;
      try {
        await client.requestText(
          ['Sessions', 'Capabilities', 'Full'],
          method: 'POST',
          body: {
            'SupportedCommands': ['DisplayMessage'],
            'PlayableMediaTypes': ['Video', 'Audio'],
            'SupportsMediaControl': false,
          },
        );
      } catch (_) {
        /* Some servers do not allow registration. */
      }
      if (_stopped) return;
      if (_attempt > 0) deliver(null);
      await for (final packet in socket.messages) {
        if (_stopped) return;
        _attempt = 0;
        if (packet['MessageType'] == 'ForceKeepAlive') {
          socket.send('{"MessageType":"KeepAlive"}');
        }
        final notice = DisplayMessage.parse(packet);
        if (notice != null) deliver(notice);
      }
    } catch (_) {
      // Keep polling on older or unreachable servers.
    } finally {
      final old = _socket;
      _socket = null;
      try {
        await old?.close();
      } catch (_) {}
      if (!_stopped) {
        _attempt = (_attempt + 1).clamp(1, 6);
        _retry = Timer(Duration(seconds: 1 << _attempt), run);
      }
    }
  }

  void dispose() {
    _stopped = true;
    _retry?.cancel();
    final old = _socket;
    _socket = null;
    unawaited(old?.close().catchError((_) {}));
  }
}
