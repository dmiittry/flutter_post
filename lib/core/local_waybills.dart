import 'dart:typed_data';

import 'format.dart';
import 'waybill.dart';

/// Вид месячного путевого листа. Эти ПЛ и люди живут только в базе этого ПК — на сайт не уходят.
enum LocalKind {
  car('Легковой', 'Легковые', 'Л-', 'Водитель', 'assets/pl_car.xlsx', ['легк']),
  spec('Спецтехника', 'Спецтехника', 'СТ-', 'Машинист', 'assets/pl_spec.xlsx',
      ['спец', 'кран', 'бульд', 'экск', 'погруз', 'грейд', 'трактор', 'каток', 'буров']);

  const LocalKind(this.title, this.folder, this.prefix, this.person, this.asset, this.models);
  final String title;

  /// Подпапка в папке путевых листов.
  final String folder;
  final String prefix;
  final String person;
  final String asset;

  /// По каким словам в «Виде ТС» портала узнаются машины этого вида.
  final List<String> models;

  bool fits(String model) => models.any(model.toLowerCase().contains);

  /// У легкового в файле два экземпляра: выбранный месяц и следующий.
  int get copies => this == car ? 2 : 1;
}

/// Водитель легкового или машинист спецтехники (вносит диспетчер, только на этом ПК).
class LocalPerson {
  LocalPerson({this.id, required this.kind, required this.name, this.license = '', this.snils = ''});
  factory LocalPerson.fromJson(Map<String, dynamic> j, {int? id}) => LocalPerson(
        id: id ?? j['id'] as int?,
        kind: LocalKind.values.byName('${j['kind']}'),
        name: '${j['name'] ?? ''}',
        license: '${j['license'] ?? ''}',
        snils: '${j['snils'] ?? ''}',
      );

  final int? id;
  final LocalKind kind;
  final String name;
  final String license;
  final String snils;

  Map<String, dynamic> toJson() => {'id': id, 'kind': kind.name, 'name': name, 'license': license, 'snils': snils};
}

/// «Рожин Павел Витальевич» → «Рожин П.В.». Уже сокращённое или одно слово — как есть.
String nameWithInitials(String full) {
  if (full.contains('.')) return full.trim().replaceAll(RegExp(r'\.\s+'), '.');
  final p = full.trim().split(RegExp(r'\s+'));
  if (p.length < 2) return full.trim();
  return '${p.first} ${p.skip(1).take(2).map((w) => '${w[0].toUpperCase()}.').join()}';
}

DateTime monthStart(DateTime d) => DateTime(d.year, d.month);
DateTime nextMonth(DateTime d, [int n = 1]) => DateTime(d.year, d.month + n);
int daysInMonth(DateTime d) => DateTime(d.year, d.month + 1, 0).day;

const _months = ['январь', 'февраль', 'март', 'апрель', 'май', 'июнь', 'июль', 'август', 'сентябрь', 'октябрь', 'ноябрь', 'декабрь'];
String monthTitle(DateTime d) => '${_months[d.month - 1]} ${d.year}';

/// Месячный ПЛ в отдельном реестре. Легковой — сразу два номера и два месяца в одном файле.
class LocalWaybill {
  LocalWaybill({
    this.id,
    required this.kind,
    required this.number,
    required this.month,
    required this.brand,
    required this.regNumber,
    required this.carText,
    required this.driver1,
    this.driver2,
    this.organization = '',
    this.mechanic = '',
    this.dispatcher = '',
    this.file = '',
    required this.createdAt,
  });

  factory LocalWaybill.fromJson(Map<String, dynamic> j, {int? id}) => LocalWaybill(
        id: id,
        kind: LocalKind.values.byName('${j['kind']}'),
        number: j['number'] as int,
        month: DateTime.parse('${j['month']}'),
        brand: '${j['brand'] ?? ''}',
        regNumber: '${j['reg'] ?? ''}',
        carText: '${j['car_text'] ?? ''}',
        driver1: LocalPerson.fromJson(Map<String, dynamic>.from(j['driver1'] as Map)),
        driver2: j['driver2'] == null ? null : LocalPerson.fromJson(Map<String, dynamic>.from(j['driver2'] as Map)),
        organization: '${j['organization'] ?? ''}',
        mechanic: '${j['mechanic'] ?? ''}',
        dispatcher: '${j['dispatcher'] ?? ''}',
        file: '${j['file'] ?? ''}',
        createdAt: DateTime.parse('${j['created_at']}'),
      );

  final int? id;
  final LocalKind kind;

  /// Номер первого экземпляра; у легкового второй — следующий.
  final int number;

  /// Первое число первого месяца.
  final DateTime month;
  final String brand;
  final String regNumber;

  /// «Doosan DX450LCA-7M - 14 РВ 3719» — строка «Марка и гос. номер» у спецтехники.
  final String carText;
  final LocalPerson driver1;
  final LocalPerson? driver2;
  final String organization;
  final String mechanic;
  final String dispatcher;
  final String file;
  final DateTime createdAt;

  List<int> get numbers => [for (var i = 0; i < kind.copies; i++) number + i];
  List<DateTime> get months => [for (var i = 0; i < kind.copies; i++) nextMonth(month, i)];
  String get numberText => numbers.map((n) => '${kind.prefix}$n').join(', ');
  String get monthText => months.map(monthTitle).join(' и ');
  String get people => [driver1.name, ?driver2?.name].join(', ');

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        'number': number,
        'month': apiDate(month),
        'brand': brand,
        'reg': regNumber,
        'car_text': carText,
        'driver1': driver1.toJson(),
        'driver2': driver2?.toJson(),
        'organization': organization,
        'mechanic': mechanic,
        'dispatcher': dispatcher,
        'file': file,
        'created_at': createdAt.toIso8601String(),
      };

  String get fileName => 'ПЛ $numberText $regNumber ${months.map((m) => '${m.month.toString().padLeft(2, '0')}.${m.year}').join('-')}.xlsx'
      .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
}

/// Заполнить бланк месячного ПЛ. Срок — всегда с первого по последнее число месяца.
Uint8List fillLocalWaybill(List<int> template, LocalWaybill w) {
  final values = <String, String>{
    'organization': w.organization,
    'brand': w.brand,
    'reg_number': w.regNumber,
    'car_text': w.carText,
    'driver1': w.driver1.name,
    'driver1_short': nameWithInitials(w.driver1.name),
    'license1': w.driver1.license,
    'snils1': w.driver1.snils,
    'driver2': w.driver2?.name ?? '',
    'license2': w.driver2?.license ?? '',
    'mechanic': nameWithInitials(w.mechanic),
    'dispatcher': nameWithInitials(w.dispatcher),
  };
  for (var i = 0; i < w.months.length; i++) {
    final m = w.months[i];
    values['number_${i + 1}'] = '${w.kind.prefix}${w.numbers[i]}';
    values['from_${i + 1}'] = date(m);
    values['to_${i + 1}'] = date(DateTime(m.year, m.month, daysInMonth(m)));
  }
  final last = DateTime(w.month.year, w.month.month, daysInMonth(w.month));
  String yy(DateTime d) => '${date(d).substring(0, 6)}${(d.year % 100).toString().padLeft(2, '0')}';
  values['period'] = '${yy(w.month)}-${yy(last)}';
  // Оборот спецтехники: 2 строки шапки и по 2 строки (смены) на день — лишние дни месяца убираются.
  return fillTemplate(template, values,
      trim: w.kind == LocalKind.spec ? (sheet: 'xl/worksheets/sheet2.xml', lastRow: 2 + 2 * daysInMonth(w.month), oldRow: 64) : null);
}
