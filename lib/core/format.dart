import 'package:intl/intl.dart';

/// На сайте время хранится без часового пояса (USE_TZ = False, Asia/Yakutsk):
/// отправляем и принимаем «2026-12-09T14:30:00» — местное время.
String apiDateTime(DateTime t) => DateFormat("yyyy-MM-dd'T'HH:mm:ss").format(t);

String apiDate(DateTime t) => DateFormat('yyyy-MM-dd').format(t);

/// Время с сайта. Если вдруг пришло с поясом — переводим в местное.
DateTime? parseTime(Object? v) {
  if (v == null) return null;
  final s = v.toString().trim();
  if (s.isEmpty) return null;
  final t = DateTime.tryParse(s);
  if (t == null) return null;
  return t.isUtc || RegExp(r'([+-]\d\d:?\d\d|Z)$').hasMatch(s) ? t.toLocal() : t;
}

String dateTime(DateTime? t) => t == null ? '' : DateFormat('dd.MM.yyyy HH:mm').format(t);
String time(DateTime? t) => t == null ? '' : DateFormat('HH:mm').format(t);
String date(DateTime? t) => t == null ? '' : DateFormat('dd.MM.yyyy').format(t);

/// Дата из ввода диспетчера: «27.09.2025», «27.09.25», «27.09» или «27» (день текущего месяца) —
/// как в старой программе: в поле «День погрузки» достаточно набрать число.
/// [past] — дата из прошлого (погрузка, выгрузка): «30» 1-го числа — это 30-е прошлого месяца,
/// «28.12» в январе — прошлого года.
DateTime? parseUserDate(String input, {DateTime? now, bool past = false}) {
  final s = input.trim().replaceAll(',', '.').replaceAll('/', '.').replaceAll('-', '.');
  if (s.isEmpty) return null;
  final today = now ?? DateTime.now();
  final parts = s.split('.').where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty || parts.length > 3 || parts.any((p) => int.tryParse(p) == null)) return null;
  final d = int.parse(parts[0]);
  final m = parts.length > 1 ? int.parse(parts[1]) : today.month;
  var y = parts.length > 2 ? int.parse(parts[2]) : today.year;
  if (y < 100) y += 2000;
  if (m < 1 || m > 12 || d < 1 || d > 31) return null;
  final r = DateTime(y, m, d);
  final valid = r.month == m && r.day == d;
  if (!past || parts.length == 3) return valid ? r : null;
  if (valid && !r.isAfter(DateTime(today.year, today.month, today.day))) return r;
  if (parts.length == 2) {
    final prev = DateTime(y - 1, m, d);
    return prev.month == m ? prev : null;
  }
  // Только число: ближайший прошлый месяц, где оно есть (31-го — не в каждом).
  for (var back = 1; back <= 12; back++) {
    final c = DateTime(today.year, today.month - back, d);
    if (c.day == d) return c;
  }
  return null;
}

/// «100+200 + 50» → 350 (как в старом поле «Выдано ГСМ»). null — если ввод не число.
num? sumExpression(String input) {
  final s = input.replaceAll(' ', '').replaceAll(',', '.');
  if (s.isEmpty) return null;
  num total = 0;
  for (final part in s.split('+')) {
    final v = num.tryParse(part);
    if (v == null) return null;
    total += v;
  }
  return total;
}

/// Число из ввода («12,5» → «12.5») для сервера, или null.
String? decimalForApi(String input, {int maxDecimals = 3}) {
  final s = input.replaceAll(' ', '').replaceAll(',', '.').trim();
  if (s.isEmpty) return null;
  final re = RegExp('^\\d+(\\.\\d{1,$maxDecimals})?\$');
  return re.hasMatch(s) ? s : null;
}

/// Число с сервера («40.000») для показа: «40».
String num2text(Object? v) {
  if (v == null) return '';
  final n = num.tryParse(v.toString());
  if (n == null) return v.toString();
  if (n == n.roundToDouble()) return n.toInt().toString();
  return n.toString().replaceAll('.', ',');
}

final _tons = NumberFormat('#,##0.00', 'ru');

/// 1520.5 → «1 520,50».
String tons(num v) => _tons.format(v).replaceAll(' ', ' ');

String plural(int n, String one, String few, String many) {
  final n10 = n % 10, n100 = n % 100;
  if (n10 == 1 && n100 != 11) return one;
  if (n10 >= 2 && n10 <= 4 && (n100 < 12 || n100 > 14)) return few;
  return many;
}

/// «иванов иван иванович» → «Иванов Иван Иванович».
String titleCase(String s) => s
    .trim()
    .split(RegExp(r'\s+'))
    .where((p) => p.isNotEmpty)
    .map((p) => p[0].toUpperCase() + p.substring(1).toLowerCase())
    .join(' ');

/// Строка для поиска: нижний регистр, ё→е, без пробелов и дефисов (номера ТС «Н 144 НО 14» = «н144но14»).
String norm(String s) => s.toLowerCase().replaceAll('ё', 'е').replaceAll(RegExp(r'[\s\-_.]'), '');

/// Латиница в номере ТС → кириллица (A→А, B→В …): номер ищется, как его ни набери.
String normCar(String s) {
  const map = {'a': 'а', 'b': 'в', 'e': 'е', 'k': 'к', 'm': 'м', 'h': 'н', 'o': 'о', 'p': 'р', 'c': 'с', 't': 'т', 'y': 'у', 'x': 'х'};
  final n = norm(s);
  return n.split('').map((ch) => map[ch] ?? ch).join();
}
