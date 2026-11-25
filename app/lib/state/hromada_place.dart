import '../api/models.dart';
import '../geo/oblast_geo.dart';

/// Префікс ідентифікатора громади, для якої в базі немає окремого міста.
const hromadaPlacePrefix = 'h-';

/// Екран для громади, на яку натиснули на карті області.
///
/// Якщо в базі є місто з цією громадою, це місто з його каналами (обласний центр
/// першим). Інакше — громада сама по собі: без власних каналів, зате зі статусом
/// саме для неї й каналами області. Так кожне село має свій екран через громаду.
/// null — у громади немає ідентифікатора в джерелі тривог.
Place? placeForHromada(OblastGeo geo, Hromada hromada, RegionPlaces? places) {
  final uid = hromada.uid;
  if (uid == null) {
    return null;
  }
  final cities = [...?places?.places.where((p) => p.hromadaUid == uid)]
    ..sort((a, b) => (a.isOblastCenter ? 0 : 1) - (b.isOblastCenter ? 0 : 1));
  if (cities.isNotEmpty) {
    return cities.first;
  }
  final raion = geo.raions.where((r) => r.uid != null && r.uid == hromada.raionUid).firstOrNull;
  return Place(
    id: '$hromadaPlacePrefix$uid',
    name: hromada.title,
    kind: 'hromada',
    raion: raion?.title,
    raionUid: hromada.raionUid,
    hromadaUid: uid,
    occupied: false,
    channels: const [],
    links: const [],
  );
}

/// Місце з «Моїх міст» за ідентифікатором: місто з бази або громада з карти.
Place? placeById(String id, OblastGeo? geo, RegionPlaces? places) {
  final city = places?.places.where((p) => p.id == id).firstOrNull;
  if (city != null) {
    return city;
  }
  if (geo == null || !id.startsWith(hromadaPlacePrefix)) {
    return null;
  }
  final hromada = geo.hromadaByUid(id.substring(hromadaPlacePrefix.length));
  return hromada == null ? null : placeForHromada(geo, hromada, places);
}
