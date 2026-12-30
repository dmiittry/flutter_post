// Месячные ПЛ легковых и спецтехники: бланки, номера, месяцы, отдельный реестр без отправки на сайт.
import 'dart:convert';
import 'dart:io';

import 'package:agroup_post/core/api.dart';
import 'package:agroup_post/core/controller.dart';
import 'package:agroup_post/core/db.dart';
import 'package:agroup_post/core/local_waybills.dart';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'fake_site.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('ru'));

  late Directory tmp;
  late FakeSite site;
  late AppController app;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('post_local');
    site = FakeSite();
    app = AppController.test(LocalDb.memory(), site.client, tmp);
    app.api.credentials = const Credentials.token('test');
    app.setOutputDir(tmp.path);
    app.openAfterCreate = false;
  });
  tearDown(() {
    app.dispose();
    tmp.deleteSync(recursive: true);
  });

  final rozhin = LocalPerson(kind: LocalKind.spec, name: 'Иванов Пётр Сергеевич', license: '99 11 123456');
  final second = LocalPerson(kind: LocalKind.spec, name: 'Петров Иван Ильич');
  LocalWaybill make(LocalKind kind, int number, DateTime month, {String reg = 'Е111ЕЕ14', LocalPerson? two}) => LocalWaybill(
      kind: kind, number: number, month: month, brand: 'TOYOTA', regNumber: reg, carText: 'DOOSAN - $reg', driver1: rozhin, driver2: two,
      organization: 'ООО "А-Групп"', mechanic: 'Сидоров Сидор Сидорович', dispatcher: 'Софронова В. Д.', createdAt: DateTime(2026, 12, 30));

  Map<String, String> parts(File f) {
    final a = ZipDecoder().decodeBytes(f.readAsBytesSync());
    return {for (final x in a.files) if (x.name.endsWith('.xml')) x.name: utf8.decode(x.content)};
  }

  test('фамилия с инициалами и число дней в месяце', () {
    expect(nameWithInitials('Рожин Павел Витальевич'), 'Рожин П.В.');
    expect(nameWithInitials('Софронова В. Д.'), 'Софронова В.Д.');
    expect([for (final m in [1, 2, 4]) daysInMonth(DateTime(2027, m))], [31, 28, 30]);
    expect(daysInMonth(DateTime(2028, 2)), 29);
  });

  test('легковой: два экземпляра — этот и следующий месяц, разные номера, срок по последний день', () async {
    final w = await app.createLocalWaybill(make(LocalKind.car, app.nextLocalNumber(LocalKind.car), DateTime(2027, 1)));
    expect(w.numberText, 'Л-1, Л-2');
    expect(w.monthText, 'январь 2027 и февраль 2027');
    expect(File(w.file).parent.path, endsWith('Легковые'));
    final text = parts(File(w.file)).values.join();
    for (final s in ['Л-1', 'Л-2', '01.01.2027', '31.01.2027', '01.02.2027', '28.02.2027', 'Иванов Пётр Сергеевич', 'Иванов П.С.', 'Сидоров С.С.', '99 11 123456']) {
      expect(text, contains('>$s<'), reason: s);
    }
    expect(RegExp(r'\{[a-z_0-9]+\}').allMatches(text).map((m) => m[0]), isEmpty);
    // Дальше — номера Л-3, Л-4; январь и февраль у этой машины заняты.
    expect(app.nextLocalNumber(LocalKind.car), 3);
    expect(app.freeLocalMonth(LocalKind.car, 'Е111ЕЕ14', DateTime(2027, 1, 15)), DateTime(2027, 3));
    await expectLater(app.createLocalWaybill(make(LocalKind.car, 2, DateTime(2027, 5))), throwsA(isA<StateError>()));
  });

  test('спецтехника: на обороте столько дней, сколько в месяце; второй машинист по желанию', () async {
    for (final (month, days) in [(DateTime(2027, 2), 28), (DateTime(2028, 2), 29), (DateTime(2027, 4), 30), (DateTime(2027, 3), 31)]) {
      final w = await app.createLocalWaybill(make(LocalKind.spec, app.nextLocalNumber(LocalKind.spec), month, two: days == 31 ? second : null));
      final x = parts(File(w.file));
      final back = x['xl/worksheets/sheet2.xml']!;
      final rows = [for (final m in RegExp(r'<row r="(\d+)"').allMatches(back)) int.parse(m[1]!)];
      expect(rows.last, 2 + days * 2, reason: '$month');
      expect(x['xl/workbook.xml'], contains('\$M\$${2 + days * 2}<'));
      final merges = RegExp(r'<mergeCell ref="[A-Z]+\d+:[A-Z]+(\d+)"').allMatches(back).toList();
      expect(back, contains('<mergeCells count="${merges.length}"'));
      expect(merges.map((m) => int.parse(m[1]!)).every((r) => r <= 2 + days * 2), isTrue);
      final text = x.values.join();
      expect(RegExp(r'\{[a-z_0-9]+\}').allMatches(text).map((m) => m[0]), isEmpty);
      expect(text.contains('Петров Иван Ильич'), days == 31);
      final m2 = month.month.toString().padLeft(2, '0'), y2 = '${month.year % 100}';
      expect(text, contains('01.$m2.$y2-$days.$m2.$y2'));
    }
    expect(app.localWaybills.map((w) => w.numberText).toSet(), {'СТ-1', 'СТ-2', 'СТ-3', 'СТ-4'});
  });

  test('люди и ПЛ остаются на ПК: в очередь и на сайт ничего не уходит', () async {
    final p = app.saveLocalPerson(LocalPerson(kind: LocalKind.car, name: 'Тестов Тест Тестович'));
    expect(() => app.saveLocalPerson(LocalPerson(kind: LocalKind.car, name: 'тестов тест тестович')), throwsA(isA<StateError>()));
    app.saveLocalPerson(LocalPerson(id: p.id, kind: LocalKind.car, name: p.name, license: '14 14 000001'));
    expect(app.localPeople.single.license, '14 14 000001');
    final w = await app.createLocalWaybill(make(LocalKind.car, 41, DateTime(2026, 12)));
    expect(app.outbox, isEmpty);
    expect(app.registry, isEmpty);
    expect(site.requests.where((r) => !r.startsWith('GET')), isEmpty);
    File(w.file).deleteSync();
    expect(File(await app.reprintLocalWaybill(w)).existsSync(), isTrue);
    app.deleteLocalWaybill(w);
    expect(app.localWaybills, isEmpty);
    expect(File(w.file).existsSync(), isTrue);
  });
}
