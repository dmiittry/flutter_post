import 'format.dart';
import 'models.dart';

/// Состояние ТС, которое сейчас не в рейсе (как в старом отчёте): по дням с последней сдачи ПЛ.
enum IdleKind {
  idle('простой'),
  repair('ремонт'),
  home('домой');

  const IdleKind(this.label);
  final String label;
}

class IdleCar {
  IdleCar(this.last, this.days, this.kind);
  final RegistryEntry last;
  final int days;
  final IdleKind kind;
}

/// Смена: 1 — день 08:00–20:00 сегодня; 2 — ночь 20:00 вчера – 08:00 сегодня.
class ShiftWindow {
  ShiftWindow(this.start, this.end);

  factory ShiftWindow.of(int shift, DateTime day) {
    final d = DateTime(day.year, day.month, day.day);
    return shift == 1
        ? ShiftWindow(d.add(const Duration(hours: 8)), d.add(const Duration(hours: 20)))
        : ShiftWindow(d.subtract(const Duration(hours: 4)), d.add(const Duration(hours: 8)));
  }

  final DateTime start;
  final DateTime end;

  bool contains(DateTime? t) => t != null && !t.isBefore(start) && t.isBefore(end);
}

/// Отчёт по маршруту — то, что старая программа печатала кнопкой «Создать отчёт».
class RouteReport {
  RouteReport({
    required this.route,
    required this.issued,
    required this.arrived,
    required this.tonsShift,
    required this.tonsMonth,
    required this.tonsTotal,
    required this.onLine,
    required this.idle,
    required this.cars,
  });

  final RoutePreset route;

  /// Выдано путёвок за смену.
  final int issued;

  /// Приехали (сдали ПЛ с тоннами) за смену.
  final int arrived;
  final num tonsShift;
  final num tonsMonth;
  final num tonsTotal;

  /// ПЛ без даты сдачи — машины на линии.
  final List<RegistryEntry> onLine;

  /// Машины не на линии: простой / ремонт / домой.
  final List<IdleCar> idle;

  /// Сколько всего разных ТС работало на маршруте.
  final int cars;

  int idleCount(IdleKind k) => idle.where((c) => c.kind == k).length;
}

RouteReport buildReport(RoutePreset route, Iterable<RegistryEntry> all, {required int shift, required DateTime now}) {
  final rows = all.where(route.matches).toList()
    ..sort((a, b) => (a.issuedAt ?? DateTime(1900)).compareTo(b.issuedAt ?? DateTime(1900)));
  final window = ShiftWindow.of(shift, now);
  var issued = 0, arrived = 0;
  num tShift = 0, tMonth = 0, tTotal = 0;
  final onLine = <RegistryEntry>[];
  final lastByCar = <int, RegistryEntry>{};
  for (final e in rows) {
    if (window.contains(e.issuedAt)) issued++;
    final t = e.tonn;
    if (t != null) {
      tTotal += t;
      if (window.contains(e.returnedAt)) {
        tShift += t;
        arrived++;
      }
      final r = e.returnedAt;
      if (r != null && r.year == now.year && r.month == now.month) tMonth += t;
    }
    if (!e.returned) onLine.add(e);
    if (e.carId != null) lastByCar[e.carId!] = e;
  }
  final onLineCars = {for (final e in onLine) ?e.carId};
  final today = DateTime(now.year, now.month, now.day);
  final idle = <IdleCar>[];
  for (final e in lastByCar.values) {
    if (onLineCars.contains(e.carId)) continue;
    final r = e.returnedAt;
    if (r == null) continue;
    final days = today.difference(DateTime(r.year, r.month, r.day)).inDays;
    final kind = days > 10 ? IdleKind.home : (days > 1 ? IdleKind.repair : IdleKind.idle);
    idle.add(IdleCar(e, days, kind));
  }
  idle.sort((a, b) => a.days.compareTo(b.days));
  return RouteReport(
    route: route,
    issued: issued,
    arrived: arrived,
    tonsShift: tShift,
    tonsMonth: tMonth,
    tonsTotal: tTotal,
    onLine: onLine,
    idle: idle,
    cars: lastByCar.length,
  );
}

/// Текст для мессенджера (жирный — *звёздочками*, как в старой программе).
String reportText(List<RouteReport> reports,
    {required int shift, required DateTime now, String temperature = '', String dispatcher = ''}) {
  final b = StringBuffer()
    ..writeln(date(now))
    ..writeln('Отчёт за $shift смену');
  var line = 0;
  for (final r in reports) {
    line += r.onLine.length;
    b
      ..writeln()
      ..writeln(r.route.name)
      ..writeln('Выдано путёвок: ${r.issued} шт')
      ..writeln('Приехали: ${r.arrived} ТС')
      ..writeln('Груз за смену: *${tons(r.tonsShift)}* т')
      ..writeln('Груз за месяц: *${tons(r.tonsMonth)}* т')
      ..writeln('Всего груза: *${tons(r.tonsTotal)}* т')
      ..writeln('На линии: *${r.onLine.length}*')
      ..writeln('Простой: ${r.idleCount(IdleKind.idle)}, ремонт: ${r.idleCount(IdleKind.repair)}, '
          'домой: ${r.idleCount(IdleKind.home)}');
  }
  if (reports.length > 1) {
    b
      ..writeln()
      ..writeln('Всего ТС на линии: *$line*');
  }
  if (temperature.trim().isNotEmpty) {
    b
      ..writeln()
      ..writeln('Температура сегодня: ${temperature.trim()} °C');
  }
  if (dispatcher.trim().isNotEmpty) {
    b
      ..writeln()
      ..writeln('Диспетчер: ${dispatcher.trim()}');
  }
  return b.toString().trimRight();
}
