/// Дані, які віддає сервер «Відбій». Опис формату: backend/README.md.
///
/// Розбір суворий: неочікуваний формат — це помилка [FormatException],
/// а не «тривог немає».
library;

/// Охоплення регіону тривогою.
enum Coverage {
  /// Тривог немає.
  none,

  /// Тривога в частині області.
  partial,

  /// Тривога в усій області.
  active,
}

Coverage parseCoverage(String value) {
  switch (value) {
    case 'none':
      return Coverage.none;
    case 'partial':
      return Coverage.partial;
    case 'active':
      return Coverage.active;
  }
  // Невідомий статус не можна показати як «тривог немає».
  throw FormatException('status: невідоме значення $value');
}

Map<String, dynamic> _map(Object? value, String what) {
  if (value is Map<String, dynamic>) {
    return value;
  }
  throw FormatException('$what: очікувався об\'єкт');
}

List<Object?> _list(Object? value, String what) {
  if (value is List<Object?>) {
    return value;
  }
  throw FormatException('$what: очікувався список');
}

String _string(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is String) {
    return value;
  }
  throw FormatException('$key: очікувався рядок');
}

String? _stringOrNull(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value == null || value is String) {
    return value as String?;
  }
  throw FormatException('$key: очікувався рядок або null');
}

bool _bool(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is bool) {
    return value;
  }
  throw FormatException('$key: очікувалося true або false');
}

DateTime? _timeOrNull(Map<String, dynamic> json, String key) {
  final value = _stringOrNull(json, key);
  if (value == null) {
    return null;
  }
  final parsed = DateTime.tryParse(value);
  if (parsed == null) {
    throw FormatException('$key: не вдалося розібрати час');
  }
  return parsed.toUtc();
}

int? _intOrNull(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value == null || value is int) {
    return value as int?;
  }
  throw FormatException('$key: очікувалося ціле число або null');
}

DateTime _time(Map<String, dynamic> json, String key) {
  final parsed = _timeOrNull(json, key);
  if (parsed == null) {
    throw FormatException('$key: очікувався час');
  }
  return parsed;
}

List<String> _strings(Map<String, dynamic> json, String key) {
  return [
    for (final item in _list(json[key], key))
      if (item is String) item else throw FormatException('$key: очікувався рядок'),
  ];
}

/// Одна чинна тривога в межах регіону, як її віддало джерело.
class AlertItem {
  const AlertItem({
    required this.locationUid,
    required this.locationTitle,
    required this.locationType,
    required this.raion,
    required this.alertType,
    required this.alertLevel,
    required this.startedAt,
  });

  factory AlertItem.fromJson(Map<String, dynamic> json) {
    return AlertItem(
      locationUid: _stringOrNull(json, 'location_uid'),
      locationTitle: _stringOrNull(json, 'location_title'),
      locationType: _string(json, 'location_type'),
      raion: _stringOrNull(json, 'location_raion'),
      alertType: _string(json, 'alert_type'),
      alertLevel: _stringOrNull(json, 'alert_level'),
      startedAt: _timeOrNull(json, 'started_at'),
    );
  }

  final String? locationUid;
  final String? locationTitle;

  /// oblast, city, raion або hromada.
  final String locationType;
  final String? raion;
  final String alertType;

  /// red, yellow або null.
  final String? alertLevel;
  final DateTime? startedAt;
}

/// Один тип загрози в межах регіону. Є лише в джерелах, які його повідомляють.
class ThreatSummary {
  const ThreatSummary({
    required this.type,
    required this.label,
    required this.level,
    required this.startedAt,
    required this.locations,
    required this.sourceMessages,
  });

  factory ThreatSummary.fromJson(Map<String, dynamic> json) {
    return ThreatSummary(
      type: _string(json, 'threat_type'),
      label: _string(json, 'label'),
      level: _stringOrNull(json, 'level'),
      startedAt: _timeOrNull(json, 'started_at'),
      locations: _strings(json, 'locations'),
      sourceMessages: _strings(json, 'source_messages'),
    );
  }

  final String type;
  final String label;
  final String? level;
  final DateTime? startedAt;
  final List<String> locations;

  /// Формулювання джерела без змін.
  final List<String> sourceMessages;
}

/// Звідки дані про тривогу й наскільки вони свіжі.
class SourceInfo {
  const SourceInfo({
    required this.name,
    required this.url,
    required this.checkedAt,
    required this.stale,
  });

  factory SourceInfo.fromJson(Map<String, dynamic> json) {
    return SourceInfo(
      name: _string(json, 'name'),
      url: _string(json, 'url'),
      checkedAt: _time(json, 'checked_at'),
      stale: _bool(json, 'stale'),
    );
  }

  final String name;
  final String url;

  /// Коли джерело востаннє підтвердило дані серверу.
  final DateTime checkedAt;

  /// Сервер давно не отримував підтвердження від джерела.
  final bool stale;
}

/// Статус регіону.
class RegionStatus {
  const RegionStatus({
    required this.uid,
    required this.title,
    required this.coverage,
    required this.alertLevel,
    required this.alertTypes,
    required this.startedAt,
    required this.alerts,
    required this.threats,
    required this.notes,
    required this.source,
    required this.disclaimer,
  });

  factory RegionStatus.fromJson(Object? data) {
    final json = _map(data, 'відповідь');
    final region = _map(json['region'], 'region');
    final summary = _map(json['summary'], 'summary');
    return RegionStatus(
      uid: _string(region, 'uid'),
      title: _string(region, 'title'),
      coverage: parseCoverage(_string(json, 'status')),
      alertLevel: _stringOrNull(json, 'alert_level'),
      alertTypes: _strings(json, 'alert_types'),
      startedAt: _timeOrNull(json, 'started_at'),
      alerts: [
        for (final item in _list(json['alerts'], 'alerts'))
          AlertItem.fromJson(_map(item, 'alerts')),
      ],
      threats: [
        for (final item in _list(summary['threats'], 'threats'))
          ThreatSummary.fromJson(_map(item, 'threats')),
      ],
      notes: _strings(summary, 'notes'),
      source: SourceInfo.fromJson(_map(json['source'], 'source')),
      disclaimer: _stringOrNull(json, 'disclaimer'),
    );
  }


  final String uid;
  final String title;
  final Coverage coverage;

  /// Найвищий рівень серед тривог, що визначають статус: red, yellow або null.
  final String? alertLevel;
  final List<String> alertTypes;

  /// Відколи триває цей статус.
  final DateTime? startedAt;
  final List<AlertItem> alerts;
  final List<ThreatSummary> threats;

  /// Примітки джерела до тривог.
  final List<String> notes;
  final SourceInfo source;

  /// Застереження джерела, якщо воно є.
  final String? disclaimer;
}

/// Telegram-канал із переліку сервера.
class Channel {
  const Channel({
    required this.id,
    required this.title,
    required this.description,
    required this.national,
    required this.url,
    required this.previewUrl,
    this.official = false,
    this.category,
    this.subscribers,
    this.mediaId,
    this.language,
    this.score,
  });

  factory Channel.fromJson(Map<String, dynamic> json) {
    return Channel(
      id: _string(json, 'id'),
      title: _string(json, 'title'),
      description: _string(json, 'description'),
      national: _string(json, 'scope') == 'national',
      url: _string(json, 'url'),
      previewUrl: _string(json, 'preview_url'),
      official: _string(json, 'kind') == 'official',
      category: _stringOrNull(json, 'category'),
      subscribers: _intOrNull(json, 'subscribers'),
      mediaId: _stringOrNull(json, 'media_id'),
      language: _stringOrNull(json, 'language'),
      score: _intOrNull(json, 'score'),
    );
  }

  static List<Channel> listFromJson(Object? data) {
    final json = _map(data, 'відповідь');
    return [
      for (final item in _list(json['channels'], 'channels'))
        Channel.fromJson(_map(item, 'channels')),
    ];
  }

  final String id;
  final String title;
  final String description;

  /// Загальнонаціональний канал, а не канал регіону.
  final bool national;
  final String url;

  /// Сторінка вебперегляду Telegram: її застосунок показує у вікні стрічки.
  final String previewUrl;

  /// Канал органу влади або служби. Решта — неофіційні канали та медіа.
  final bool official;

  /// news, monitoring, city_life, official або media. Є лише в базі місць.
  final String? category;
  final int? subscribers;

  /// Ідентифікатор у Реєстрі суб'єктів у сфері медіа Нацради, якщо канал його вказує.
  final String? mediaId;

  /// Мова дописів за останньою перевіркою: uk, ru або mixed.
  final String? language;

  /// Рейтинг 0–100 з бази місць.
  final int? score;
}

List<Channel> _channels(Object? value, String what) {
  return [for (final item in _list(value, what)) Channel.fromJson(_map(item, what))];
}

/// Сайт органу влади чи медіа. Відкривається в браузері.
class PlaceLink {
  const PlaceLink({required this.title, required this.kind, required this.url});

  factory PlaceLink.fromJson(Map<String, dynamic> json) {
    return PlaceLink(
      title: _string(json, 'title'),
      kind: _string(json, 'kind'),
      url: _string(json, 'url'),
    );
  }

  final String title;

  /// council_site, authority_site, media_site, public_broadcaster або emergency_service.
  final String kind;
  final String url;
}

List<PlaceLink> _links(Object? value, String what) {
  return [for (final item in _list(value, what)) PlaceLink.fromJson(_map(item, what))];
}

/// Місто (громада) або район Києва зі своїми каналами й сайтами.
class Place {
  const Place({
    required this.id,
    required this.name,
    required this.kind,
    required this.raion,
    required this.raionUid,
    required this.hromadaUid,
    required this.occupied,
    required this.channels,
    required this.links,
  });

  factory Place.fromJson(Map<String, dynamic> json) {
    return Place(
      id: _string(json, 'id'),
      name: _string(json, 'name'),
      kind: _string(json, 'kind'),
      raion: _stringOrNull(json, 'raion'),
      raionUid: _stringOrNull(json, 'raion_uid'),
      hromadaUid: _stringOrNull(json, 'hromada_uid'),
      occupied: _bool(json, 'occupied'),
      channels: _channels(json['channels'], 'channels'),
      links: _links(json['links'], 'links'),
    );
  }

  final String id;
  final String name;

  /// oblast_center, city або district.
  final String kind;
  final String? raion;

  /// Район міста в джерелі тривог.
  final String? raionUid;

  /// Громада міста в джерелі тривог. Без неї статус міста — це статус району й області.
  final String? hromadaUid;
  final bool occupied;

  /// Спершу офіційні канали, далі неофіційні за рейтингом.
  final List<Channel> channels;
  final List<PlaceLink> links;

  bool get isOblastCenter => kind == 'oblast_center';

  /// Те саме місто без ідентифікаторів району й громади: статус лише за областю.
  Place withoutAreaIds() => Place(
    id: id,
    name: name,
    kind: kind,
    raion: raion,
    raionUid: null,
    hromadaUid: null,
    occupied: occupied,
    channels: channels,
    links: links,
  );
}

/// База джерел області: канали всієї області, її міста й загальнонаціональні канали.
class RegionPlaces {
  const RegionPlaces({
    required this.uid,
    required this.title,
    required this.checkedAt,
    required this.oblastChannels,
    required this.oblastLinks,
    required this.places,
    required this.national,
    required this.note,
  });

  factory RegionPlaces.fromJson(Object? data) {
    final json = _map(data, 'відповідь');
    final region = _map(json['region'], 'region');
    final oblast = _map(json['oblast'], 'oblast');
    return RegionPlaces(
      uid: _string(region, 'uid'),
      title: _string(region, 'title'),
      checkedAt: _stringOrNull(json, 'checked_at'),
      oblastChannels: _channels(oblast['channels'], 'oblast.channels'),
      oblastLinks: _links(oblast['links'], 'oblast.links'),
      places: [
        for (final item in _list(json['places'], 'places')) Place.fromJson(_map(item, 'places')),
      ],
      national: _channels(json['national'], 'national'),
      note: _string(json, 'note'),
    );
  }

  final String uid;
  final String title;

  /// Дата останньої автоматичної перевірки каналів, рядок РРРР-ММ-ДД.
  final String? checkedAt;
  final List<Channel> oblastChannels;
  final List<PlaceLink> oblastLinks;
  final List<Place> places;
  final List<Channel> national;
  final String note;

  /// Канали для картки області: спершу обласні, далі загальнонаціональні.
  List<Channel> get regionChannels => [...oblastChannels, ...national];

  /// База без ідентифікаторів районів і громад (вони від іншого джерела тривог).
  RegionPlaces withoutAreaIds() => RegionPlaces(
    uid: uid,
    title: title,
    checkedAt: checkedAt,
    oblastChannels: oblastChannels,
    oblastLinks: oblastLinks,
    places: [for (final p in places) p.withoutAreaIds()],
    national: national,
    note: note,
  );
}

/// Стан області на карті України.
class MapOblast {
  const MapOblast({
    required this.uid,
    required this.title,
    required this.coverage,
    required this.alertLevel,
    required this.startedAt,
  });

  factory MapOblast.fromJson(Map<String, dynamic> json) {
    final covered = _bool(json, 'covered');
    final status = _stringOrNull(json, 'status');
    if (covered && status == null) {
      throw const FormatException('status: очікувався статус області');
    }
    return MapOblast(
      uid: _string(json, 'uid'),
      title: _string(json, 'title'),
      coverage: covered ? parseCoverage(status!) : null,
      alertLevel: _stringOrNull(json, 'alert_level'),
      startedAt: _timeOrNull(json, 'started_at'),
    );
  }

  final String uid;
  final String title;

  /// null, якщо джерело не має даних про регіон: його статус невідомий.
  final Coverage? coverage;
  final String? alertLevel;
  final DateTime? startedAt;
}

/// Локація з чинною тривогою: область, місто, район або громада.
class MapArea {
  const MapArea({
    required this.uid,
    required this.title,
    required this.type,
    required this.oblastUid,
    required this.alertLevel,
    required this.alertTypes,
    required this.startedAt,
  });

  factory MapArea.fromJson(Map<String, dynamic> json) {
    return MapArea(
      uid: _string(json, 'uid'),
      title: _stringOrNull(json, 'title'),
      type: _string(json, 'type'),
      oblastUid: _string(json, 'oblast_uid'),
      alertLevel: _stringOrNull(json, 'alert_level'),
      alertTypes: _strings(json, 'alert_types'),
      startedAt: _timeOrNull(json, 'started_at'),
    );
  }

  final String uid;
  final String? title;

  /// oblast, city, raion або hromada.
  final String type;
  final String oblastUid;
  final String? alertLevel;
  final List<String> alertTypes;
  final DateTime? startedAt;
}

/// Дані для карти: стан усіх областей і локації з тривогою.
class MapStatus {
  MapStatus({
    required this.oblasts,
    required this.areas,
    required this.source,
    required this.disclaimer,
  }) : _areaByUid = {for (final area in areas) area.uid: area},
       _oblastByUid = {for (final oblast in oblasts) oblast.uid: oblast};

  factory MapStatus.fromJson(Object? data) {
    final json = _map(data, 'відповідь');
    return MapStatus(
      oblasts: [
        for (final item in _list(json['oblasts'], 'oblasts'))
          MapOblast.fromJson(_map(item, 'oblasts')),
      ],
      areas: [
        for (final item in _list(json['areas'], 'areas'))
          MapArea.fromJson(_map(item, 'areas')),
      ],
      source: SourceInfo.fromJson(_map(json['source'], 'source')),
      disclaimer: _stringOrNull(json, 'disclaimer'),
    );
  }

  final List<MapOblast> oblasts;
  final List<MapArea> areas;
  final SourceInfo source;
  final String? disclaimer;
  final Map<String, MapArea> _areaByUid;
  final Map<String, MapOblast> _oblastByUid;

  MapArea? area(String uid) => _areaByUid[uid];

  MapOblast? oblast(String uid) => _oblastByUid[uid];
}
