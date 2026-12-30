import 'format.dart';
import 'models.dart';

/// Направление отчёта: руда из одного места в другое. Пункты узнаются по названию справочника сайта, поэтому
/// отчёт не зависит от кнопок маршрутов и приставок номеров на этом ПК.
class OreDirection {
  const OreDirection(this.title, this.from, this.to);
  final String title;

  /// Часть названия пункта погрузки и разгрузки, строчными («с. Тополиное» → «тополин»).
  final String from;
  final String to;
}

/// Отчёт — только по этим двум направлениям (решение владельца, 30.12.2026).
const oreDirections = [
  OreDirection('ПРОГНОЗ-СЕРЕБРО → ТОПОЛИНОЕ', 'прогноз', 'тополин'),
  OreDirection('ТОПОЛИНОЕ → НЕЖДАНКА', 'тополин', 'неждан'),
];
const oreCargo = 'руда';

/// Показатели одного направления на момент формирования.
class DirectionReport {
  DirectionReport({
    required this.direction,
    required this.issuedToday,
    required this.tripsToday,
    required this.tonsToday,
    required this.onLine,
    required this.trips,
    required this.tons,
    required this.avgFuel,
    required this.noTons,
    required this.noFuel,
  });

  final OreDirection direction;

  /// Выдано ПЛ за день.
  final int issuedToday;

  /// Сдано за день с тоннами: рейсы и тонны.
  final int tripsToday;
  final num tonsToday;

  /// Выданные и не сданные ПЛ.
  final List<RegistryEntry> onLine;

  /// Рейсы с начала сезона: ПЛ сдан и тонны заполнены. ПЛ без тонн рейсом не считается.
  final int trips;
  final num tons;

  /// Литров на рейс — по рейсам, где есть заправка. null — таких нет.
  final num? avgFuel;

  /// Сданы, но без тонн (в рейсы не вошли) и рейсы без ГСМ (не вошли в средний расход).
  final List<RegistryEntry> noTons;
  final List<RegistryEntry> noFuel;

  num? get avgTons => trips == 0 ? null : tons / trips;

  /// Машин на линии: у одной может быть два открытых ПЛ. ПЛ без ТС считается отдельной машиной.
  int get carsOnLine => {for (final e in onLine) e.carId ?? e.uuid}.length;
}

/// Отчёт на момент [at]: всё, что случилось позже, не учитывается — прошлый день можно пересобрать.
class OreReport {
  OreReport({required this.at, required this.season, required this.directions, this.wholeDay = false});
  final DateTime at;
  final String season;
  final List<DirectionReport> directions;

  /// Отчёт за прошедший день целиком, а не на текущую минуту.
  final bool wholeDay;
}

OreReport buildOreReport(
  Iterable<RegistryEntry> all, {
  required DateTime at,
  required int? seasonId,
  required String season,
  required Map<int, Ref> loadingPoints,
  required Map<int, Ref> unloadingPoints,
  required Map<int, Ref> cargo,
  bool wholeDay = false,
}) {
  Set<int> ids(Map<int, Ref> refs, String part) =>
      {for (final r in refs.values) if (r.name.toLowerCase().contains(part)) r.id};
  final day = DateTime(at.year, at.month, at.day);
  bool today(DateTime? t) => t != null && !t.isBefore(day) && !t.isAfter(at);
  final ore = ids(cargo, oreCargo);
  final rows = [for (final e in all) if ((seasonId == null || e.seasonId == seasonId) && ore.contains(e.cargoId)) e];

  DirectionReport one(OreDirection d) {
    final from = ids(loadingPoints, d.from), to = ids(unloadingPoints, d.to);
    var issued = 0, tripsToday = 0, trips = 0, fueled = 0;
    num tonsToday = 0, tons = 0, fuel = 0;
    final onLine = <RegistryEntry>[], noTons = <RegistryEntry>[], noFuel = <RegistryEntry>[];
    for (final e in rows) {
      if (!from.contains(e.loadingPointId) || !to.contains(e.unloadingPointId)) continue;
      if (e.issuedAt != null && e.issuedAt!.isAfter(at)) continue;
      if (today(e.issuedAt)) issued++;
      final back = e.returnedAt;
      if (back == null || back.isAfter(at)) {
        onLine.add(e);
        continue;
      }
      final t = e.tonn ?? 0;
      if (t <= 0) {
        noTons.add(e);
        continue;
      }
      trips++;
      tons += t;
      if (today(back)) {
        tripsToday++;
        tonsToday += t;
      }
      final f = e.fuel ?? 0;
      if (f > 0) {
        fueled++;
        fuel += f;
      } else {
        noFuel.add(e);
      }
    }
    return DirectionReport(
      direction: d,
      issuedToday: issued,
      tripsToday: tripsToday,
      tonsToday: tonsToday,
      onLine: onLine,
      trips: trips,
      tons: tons,
      avgFuel: fueled == 0 ? null : fuel / fueled,
      noTons: noTons,
      noFuel: noFuel,
    );
  }

  return OreReport(at: at, season: season, wholeDay: wholeDay, directions: [for (final d in oreDirections) one(d)]);
}

/// Текст для мессенджера.
String oreReportText(OreReport r, {String temperature = '', String dispatcher = ''}) {
  final b = StringBuffer()
    ..writeln('Отчёт за ${date(r.at)}${r.wholeDay ? '' : ', ${time(r.at)}'}')
    ..writeln('Руда${r.season.isEmpty ? '' : ', ${r.season}'}');
  for (final d in r.directions) {
    b
      ..writeln()
      ..writeln(d.direction.title)
      ..writeln(r.wholeDay ? 'За день:' : 'Сегодня:')
      ..writeln('  Выдано путевых: ${d.issuedToday}')
      ..writeln('  Перевезено: ${d.tripsToday == 0 ? '0 т' : '${tons(d.tonsToday)} т (${d.tripsToday} ${plural(d.tripsToday, 'рейс', 'рейса', 'рейсов')})'}')
      ..writeln('На линии: ${d.carsOnLine}${d.carsOnLine == 0 ? '' : ' ТС'}');
    if (d.trips == 0) {
      b.writeln('С начала сезона: рейсов ещё нет');
      continue;
    }
    b
      ..writeln('С начала сезона:')
      ..writeln('  Рейсов: ${d.trips}')
      ..writeln('  Перевезено: ${tons(d.tons)} т')
      ..writeln('  Средний тоннаж: ${tons(d.avgTons!)} т');
    if (d.avgFuel != null) b.writeln('  Средний расход ГСМ: ${d.avgFuel!.round()} л на рейс');
  }
  if (temperature.trim().isNotEmpty) b..writeln()..writeln('Температура: ${temperature.trim()} °C');
  if (dispatcher.trim().isNotEmpty) b..writeln()..writeln('Диспетчер: ${dispatcher.trim()}');
  return b.toString().trimRight();
}
