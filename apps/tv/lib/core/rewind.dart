// Zorofin Rewind: each viewer's own year in review, from the companion's
// `rewind` module (capability "rewind" v1). Contract:
// server/zorofin-companion/README.md ("Module: rewind") and the Apple client
// in apps/apple/Core/Sources/ZorofinCore/Rewind.swift. The app draws the
// `screens` route (the web story's words and order, as plain text), so TVs,
// phones and the browser tell the same story.

import 'errors.dart';
import 'jellyfin_client.dart';

const _root = ['Zorofin', 'Companion', 'rewind'];

bool _validItem(String id) =>
    id.isNotEmpty && id.length <= 64 && RegExp(r'^[0-9a-fA-F-]+$').hasMatch(id);
String? _text(Object? v, [int max = 400]) {
  if (v is! String || v.isEmpty) return null;
  return v.length > max ? v.substring(0, max) : v;
}

class RewindState {
  const RewindState({
    this.years = const [],
    this.year,
    this.available = false,
    this.invite = false,
    this.status,
    this.preview = false,
  });

  static const none = RewindState();

  factory RewindState.fromJson(Object? json) {
    if (json is! Map) return none;
    final years = [
      for (final y in json['years'] as List? ?? const [])
        if (y is int && y >= 2000 && y <= 2200) y,
    ];
    final raw = json['year'];
    final year = raw is int && years.contains(raw) ? raw : null;
    final available = json['available'] == true && year != null;
    return RewindState(
      years: years,
      year: year,
      available: available,
      invite: available && json['invite'] == true,
      status: _text(json['status'], 40),
      preview: json['preview'] == true,
    );
  }

  final List<int> years;
  final int? year;
  final bool available;

  /// True while a January invitation may be shown (at most twice).
  final bool invite;
  final String? status;
  final bool preview;

  /// "2026 Rewind" for menus and the Home card.
  String? get title => year == null ? null : '$year Rewind';

  RewindState copyWith({bool? invite}) => RewindState(
    years: years,
    year: year,
    available: available,
    invite: invite ?? this.invite,
    status: status,
    preview: preview,
  );
}

class RewindItem {
  const RewindItem({
    required this.name,
    this.itemId,
    this.kind = 'show',
    this.hours = '',
  });

  static RewindItem? fromJson(Object? json) {
    if (json is! Map) return null;
    final name = _text(json['name'], 200);
    if (name == null) return null;
    final id = json['itemId'];
    return RewindItem(
      name: name,
      itemId: id is String && _validItem(id) ? id : null,
      kind: _text(json['kind'], 20) ?? 'show',
      hours: _text(json['hours'], 20) ?? '',
    );
  }

  /// Jellyfin item id for its poster, when the title is still in the library.
  final String? itemId;
  final String name;
  final String kind;
  final String hours;
}

class RewindBar {
  const RewindBar(this.label, this.name, this.hours, this.share, this.peak);
  final String label;
  final String name;
  final String hours;
  final double share;
  final bool peak;
}

class RewindGenre {
  const RewindGenre(this.name, this.share, this.percent);
  final String name;
  final double share;
  final int percent;
}

enum RewindKind { intro, text, stat, hero, top, months, genres, badge, summary }

class RewindScreen {
  const RewindScreen({
    required this.id,
    required this.kind,
    this.section = 'overview',
    this.kicker,
    this.big,
    this.unit,
    this.lead,
    this.value,
    this.sub,
    this.tag,
    this.icon,
    this.accent = false,
    this.items = const [],
    this.bars = const [],
    this.genres = const [],
    this.facts = const [],
  });

  /// Null for a malformed screen or a kind from a newer companion.
  static RewindScreen? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = _text(json['id'], 60);
    final kind = RewindKind.values
        .where((k) => k.name == json['kind'])
        .firstOrNull;
    if (id == null || kind == null) return null;
    double share(Object? v) =>
        v is num ? v.toDouble().clamp(0, 1).toDouble() : 0;
    return RewindScreen(
      id: id,
      kind: kind,
      section: _text(json['section'], 20) ?? 'overview',
      kicker: _text(json['kicker']),
      big: _text(json['big'], 40),
      unit: _text(json['unit'], 40),
      lead: _text(json['lead']),
      value: _text(json['value']),
      sub: _text(json['sub']),
      tag: _text(json['tag'], 60),
      icon: _text(json['icon'], 40),
      accent: json['accent'] == true,
      items: [
        for (final i in (json['items'] as List? ?? const []).take(5))
          ?RewindItem.fromJson(i),
      ],
      bars: [
        for (final b in (json['bars'] as List? ?? const []).take(24))
          if (b is Map)
            RewindBar(
              _text(b['label'], 4) ?? '',
              _text(b['name'], 20) ?? '',
              _text(b['hours'], 20) ?? '',
              share(b['share']),
              b['peak'] == true,
            ),
      ],
      genres: [
        for (final g in (json['genres'] as List? ?? const []).take(8))
          if (g is Map && _text(g['name'], 60) != null)
            RewindGenre(
              _text(g['name'], 60)!,
              share(g['share']),
              (g['percent'] as num?)?.toInt() ?? 0,
            ),
      ],
      facts: [
        for (final f in (json['facts'] as List? ?? const []).take(4))
          if (f is Map && _text(f['label'], 40) != null)
            (
              label: _text(f['label'], 40)!,
              value: _text(f['value'], 120) ?? '',
            ),
      ],
    );
  }

  final String id;
  final RewindKind kind;
  final String section;
  final String? kicker;
  final String? big;
  final String? unit;
  final String? lead;
  final String? value;
  final String? sub;
  final String? tag;

  /// Persona id (live, comfort, binger…) or award id (movie, gems…).
  final String? icon;
  final bool accent;
  final List<RewindItem> items;
  final List<RewindBar> bars;
  final List<RewindGenre> genres;
  final List<({String label, String value})> facts;
}

class RewindStory {
  const RewindStory({
    required this.year,
    required this.screens,
    this.preview = false,
  });

  static RewindStory? fromJson(Object? json) {
    if (json is! Map || json['year'] is! int) return null;
    final screens = [
      for (final s in (json['screens'] as List? ?? const []).take(30))
        ?RewindScreen.fromJson(s),
    ];
    if (screens.isEmpty) return null;
    return RewindStory(
      year: json['year'] as int,
      screens: screens,
      preview: json['preview'] == true,
    );
  }

  final int year;
  final bool preview;
  final List<RewindScreen> screens;
}

extension RewindClient on JellyfinClient {
  /// [RewindState.none] when the server has no rewind module.
  Future<RewindState> rewindState() async {
    try {
      return RewindState.fromJson(
        await requestJson([..._root, 'state'], extensionToken: true),
      );
    } on ClientError catch (e) {
      if (e.status == 404) return RewindState.none;
      rethrow;
    }
  }

  /// `claim` counts an invitation; false when the server declined it.
  Future<bool> rewindAction(String action, int year) async {
    const actions = ['claim', 'later', 'dismiss', 'start', 'complete'];
    if (!actions.contains(action)) {
      throw const ClientError(ClientErrorKind.invalidResponse);
    }
    final json = await requestJson(
      [..._root, 'state'],
      method: 'POST',
      body: {'year': year, 'action': action},
      extensionToken: true,
    );
    if (json is! Map) return false;
    return action == 'claim' ? json['claimed'] == true : json['ok'] == true;
  }

  Future<RewindStory> rewindScreens(int year) async {
    final story = RewindStory.fromJson(
      await requestJson(
        [..._root, 'screens'],
        query: {'year': '$year'},
        extensionToken: true,
      ),
    );
    if (story == null || story.year != year) {
      throw const ClientError(ClientErrorKind.invalidResponse);
    }
    return story;
  }
}
