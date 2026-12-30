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
    required this.issued,
    required this.periodTrips,
    required this.periodTons,
    required this.onLine,
    required this.trips,
    required this.tons,
    required this.avgFuel,
    required this.noTons,
    required this.noFuel,
  });

  final OreDirection direction;

  /// Выдано ПЛ за период.
  final int issued;

  /// Сдано за период с тоннами: рейсы и тонны.
  final int periodTrips;
  final num periodTons;

  /// Выданные и не сданные ПЛ на конец периода.
  final List<RegistryEntry> onLine;

  /// Рейсы с начала сезона по конец периода: ПЛ сдан и тонны заполнены. ПЛ без тонн рейсом не считается.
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

/// Отчёт за период [from]–[to]. Что случилось позже [to], не учитывается: «на линии» и «с начала сезона» — как было
/// на конец периода, поэтому вчерашний отчёт можно собрать и сегодня.
class OreReport {
  OreReport({required this.from, required this.to, required this.season, required this.directions, this.live = true});
  final DateTime from;
  final DateTime to;
  final String season;
  final List<DirectionReport> directions;

  /// Конец периода — момент формирования, а не выбранное время в прошлом.
  final bool live;

  bool get _fromMidnight => from.hour == 0 && from.minute == 0;
  bool get _toMidnight => to.hour == 23 && to.minute == 59;
  bool get _oneDay => date(from) == date(to);

  /// Обычный отчёт: с начала сегодняшнего дня по сейчас.
  bool get isToday => live && _oneDay && _fromMidnight;

  /// «30.12.2026, 19:12», «29.12.2026» (день целиком), «25.12.2026 – 27.12.2026» или со временем.
  String get periodText {
    if (_oneDay && _fromMidnight) return _toMidnight && !live ? date(from) : '${date(to)}, ${time(to)}';
    if (_fromMidnight && _toMidnight) return '${date(from)} – ${date(to)}';
    return '${date(from)} ${time(from)} – ${date(to)} ${time(to)}';
  }
}

OreReport buildOreReport(
  Iterable<RegistryEntry> all, {
  required DateTime from,
  required DateTime to,
  required int? seasonId,
  required String season,
  required Map<int, Ref> loadingPoints,
  required Map<int, Ref> unloadingPoints,
  required Map<int, Ref> cargo,
  bool live = true,
}) {
  Set<int> ids(Map<int, Ref> refs, String part) =>
      {for (final r in refs.values) if (r.name.toLowerCase().contains(part)) r.id};
  bool inPeriod(DateTime? t) => t != null && !t.isBefore(from) && !t.isAfter(to);
  final ore = ids(cargo, oreCargo);
  final rows = [for (final e in all) if ((seasonId == null || e.seasonId == seasonId) && ore.contains(e.cargoId)) e];

  DirectionReport one(OreDirection d) {
    final load = ids(loadingPoints, d.from), unload = ids(unloadingPoints, d.to);
    var issued = 0, periodTrips = 0, trips = 0, fueled = 0;
    num periodTons = 0, tons = 0, fuel = 0;
    final onLine = <RegistryEntry>[], noTons = <RegistryEntry>[], noFuel = <RegistryEntry>[];
    for (final e in rows) {
      if (!load.contains(e.loadingPointId) || !unload.contains(e.unloadingPointId)) continue;
      if (e.issuedAt != null && e.issuedAt!.isAfter(to)) continue;
      if (inPeriod(e.issuedAt)) issued++;
      final back = e.returnedAt;
      if (back == null || back.isAfter(to)) {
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
      if (inPeriod(back)) {
        periodTrips++;
        periodTons += t;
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
      issued: issued,
      periodTrips: periodTrips,
      periodTons: periodTons,
      onLine: onLine,
      trips: trips,
      tons: tons,
      avgFuel: fueled == 0 ? null : fuel / fueled,
      noTons: noTons,
      noFuel: noFuel,
    );
  }

  return OreReport(from: from, to: to, season: season, live: live, directions: [for (final d in oreDirections) one(d)]);
}

/// Текст для мессенджера.
String oreReportText(OreReport r, {String temperature = '', String dispatcher = ''}) {
  final b = StringBuffer()
    ..writeln('Отчёт за ${r.periodText}')
    ..writeln('Руда${r.season.isEmpty ? '' : ', ${r.season}'}');
  for (final d in r.directions) {
    b
      ..writeln()
      ..writeln(d.direction.title)
      ..writeln(r.isToday ? 'Сегодня:' : 'За период:')
      ..writeln('  Выдано путевых: ${d.issued}')
      ..writeln('  Перевезено: ${d.periodTrips == 0 ? '0 т' : '${tons(d.periodTons)} т (${d.periodTrips} ${plural(d.periodTrips, 'рейс', 'рейса', 'рейсов')})'}')
      ..writeln('На линии${r.live ? '' : ' на ${date(r.to)} ${time(r.to)}'}: ${d.carsOnLine}${d.carsOnLine == 0 ? '' : ' ТС'}');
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
