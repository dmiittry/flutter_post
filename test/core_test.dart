import 'dart:convert';
import 'dart:io';

import 'package:agroup_post/core/api.dart';
import 'package:agroup_post/core/controller.dart';
import 'package:agroup_post/core/db.dart';
import 'package:agroup_post/core/format.dart';
import 'package:agroup_post/core/models.dart';
import 'package:agroup_post/core/report.dart';
import 'package:agroup_post/core/waybill.dart';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'fake_site.dart';

void main() {
  setUpAll(() => initializeDateFormatting('ru'));

  group('ввод и форматы', () {
    test('дата из поля: число, день.месяц, полная', () {
      final now = DateTime(2026, 9, 15);
      expect(parseUserDate('27', now: now), DateTime(2026, 9, 27));
      expect(parseUserDate('3.10', now: now), DateTime(2026, 10, 3));
      expect(parseUserDate('01.02.25', now: now), DateTime(2025, 2, 1));
      expect(parseUserDate('31.02', now: now), isNull);
      expect(parseUserDate('abc', now: now), isNull);
      // Погрузка и выгрузка — в прошлом: число больше сегодняшнего — прошлый месяц, день.месяц — прошлый год.
      expect(parseUserDate('5', now: now, past: true), DateTime(2026, 9, 5));
      expect(parseUserDate('15', now: now, past: true), DateTime(2026, 9, 15));
      expect(parseUserDate('27', now: now, past: true), DateTime(2026, 8, 27));
      expect(parseUserDate('31', now: DateTime(2026, 3, 2), past: true), DateTime(2026, 1, 31)); // в феврале нет 31-го
      expect(parseUserDate('30', now: DateTime(2027, 1, 1), past: true), DateTime(2026, 12, 30));
      expect(parseUserDate('28.12', now: DateTime(2027, 1, 5), past: true), DateTime(2026, 12, 28));
      expect(parseUserDate('01.02.27', now: now, past: true), DateTime(2027, 2, 1)); // полная дата — как написано
      expect(parseUserDate('45', now: now, past: true), isNull);
    });

    test('числа, ФИО, номера ТС', () {
      expect(decimalForApi('40,5'), '40.5');
      expect(decimalForApi('40.1234'), isNull);
      expect(num2text('40.000'), '40');
      expect(titleCase('ИВАНОВ иван'), 'Иванов Иван');
      expect(normCar('h 144 ho 14'), normCar('Н144НО14'));
      expect(sumExpression('100+ 50,5'), 150.5);
    });

    test('номер ПЛ по порядку с приставкой маршрута', () {
      final numbers = ['НГОК-12', 'нгок-125', 'НГОК-7', 'ПРОГНОЗ-500', '900', 'НГОК-абв'];
      expect(nextPlNumber(numbers, 'НГОК-'), 126);
      expect(nextPlNumber(numbers, 'Якутск-'), 1);
      expect(nextPlNumber(['12', '15', 'А-3'], ''), 16);
    });

    test('код маршрута как на сайте: буквы погрузки и разгрузки, «-», буква груза', () {
      Ref ref(String name, [String short = '']) => Ref({'id': 1, 'name': name, 'short_name': short});
      expect(routeCodeOf(ref('Прогноз', 'П'), ref('Тополиная', 'Т'), ref('Руда', 'Р')), 'ПТ-Р');
      expect(routeCodeOf(ref('НГОК'), ref('Нежданка'), ref('руда Серебро')), 'НН-С'); // без буквы — первая заглавная
      expect(routeCodeOf(ref('НГОК'), null, ref('Руда')), '');
      expect(firstCapital('пос. Хандыга'), 'Х');
    });

    test('номер ТТН: приставка, месяц и год погрузки', () {
      expect(ttnStart('ТН_', DateTime(2027, 1, 5)), 'ТН_01/27_');
      expect(formatTtn('1234', 'Т_', DateTime(2026, 9, 3)), 'Т_09/26_1234');
      expect(formatTtn('Т_08/26_77', 'Т_', DateTime(2026, 9, 3)), 'Т_08/26_77');
      expect(formatTtn('  ', 'Т_', null), '');
    });

    test('маршрут узнаёт свои ПЛ', () {
      RegistryEntry e(Map<String, dynamic> j) => RegistryEntry('u', j);
      final byPrefix = RoutePreset(key: 'a', name: 'НГОК', prefix: 'НГОК-');
      expect(byPrefix.matches(e({'numberPL': 'нгок-15'})), isTrue);
      expect(byPrefix.matches(e({'numberPL': 'НГОК-15а'})), isFalse);
      final byPoints = RoutePreset(key: 'b', name: 'Якутск', loadingPointId: 7, unloadingPointId: 8);
      expect(byPoints.matches(e({'loading_point': 7, 'unloading_point': 8})), isTrue);
      expect(byPoints.matches(e({'loading_point': 7})), isFalse);
      final byMarsh = RoutePreset(key: 'c', name: 'ТОП', marsh: 'ТОП-НГОК');
      expect(byMarsh.matches(e({'marsh': 'топ-нгок '})), isTrue);
      expect(RoutePreset(key: 'd', name: 'пусто').matches(e({'numberPL': '1'})), isFalse);
    });
  });

  group('бланк путевого листа', () {
    final template = File('assets/shablon.xlsx').readAsBytesSync();

    test('в шаблоне есть все метки', () {
      expect(
        templatePlaceholders(template),
        containsAll(['number_pl', 'date_from', 'date_to', 'driver_name', 'driver_license', 'snils', 'number_car', 'brand',
          'second_driver_name', 'loading place', 'unloading place', 'cargo', 'dispatcher', 'organization', 'customer']),
      );
    });

    test('метки заменены, спецсимволы экранированы, Excel пересчитает формулы', () {
      final out = fillWaybill(
        template,
        WaybillForm(
          numberPl: 'НГОК-126',
          dateFrom: '09.12.2026',
          dateTo: '19.12.2026',
          organization: 'ООО "А-Групп" <ИНН 1400>',
          driverName: 'Иванов Иван Иванович',
          numberCar: 'Н144НО14',
          loadingPlace: 'НГОК',
        ),
      );
      expect(templatePlaceholders(out), isEmpty);
      final a = ZipDecoder().decodeBytes(out);
      final strings = utf8.decode(a.findFile('xl/sharedStrings.xml')!.content);
      expect(strings, contains('НГОК-126'));
      expect(strings, contains('ООО &quot;А-Групп&quot; &lt;ИНН 1400&gt;'));
      expect(utf8.decode(a.findFile('xl/workbook.xml')!.content), contains('fullCalcOnLoad="1"'));
      // Все остальные части книги (стили, печать) на месте.
      expect(a.files.map((f) => f.name).toSet(), ZipDecoder().decodeBytes(template).files.map((f) => f.name).toSet());
    });

    test('испорченный шаблон — понятная ошибка; имя файла без запрещённых символов', () {
      expect(() => fillWaybill(utf8.encode('не xlsx'), WaybillForm(numberPl: '1', dateFrom: '', dateTo: '')),
          throwsA(isA<WaybillError>()));
      final name = waybillFileName('НГОК/12', '09.12.2026');
      expect(name, isNot(contains('/')));
      expect(name, endsWith('.xlsx'));
    });
  });

  group('отчёт по руде', () {
    Map<int, Ref> refs(Map<int, String> m) => {for (final e in m.entries) e.key: Ref({'id': e.key, 'name': e.value})};
    final loading = refs({1: 'Прогноз-Серебро', 2: 'с. Тополиное', 3: 'пгт. Нижний-Бестях'});
    final unloading = refs({1: 'с. Тополиное', 2: 'ГОК "Нежданинское"'});
    final cargo = refs({1: 'Руда', 2: 'ТМЦ'});
    var id = 0;
    RegistryEntry pl(String issued, {String? back, num? tonn, num? fuel, int car = 1, int lp = 1, int up = 1, int cg = 1, int season = 4}) =>
        RegistryEntry('u${++id}', {
          'id': id, 'numberPL': 'ПТ-Р-$id', 'number': car, 'loading_point': lp, 'unloading_point': up, 'gruz': cg, 'season': season,
          'dataPOPL': issued, 'dataSDPL': ?back, 'tonn': ?tonn, 'fuel_consumption': ?fuel,
        });
    final all = [
      pl('2026-12-29T20:00:00', back: '2026-12-30T03:00:00', tonn: 40, fuel: 600), // сдан ночью — сегодняшний
      pl('2026-12-30T01:00:00', back: '2026-12-30T18:00:00', tonn: 44, fuel: 500),
      pl('2026-12-28T10:00:00', back: '2026-12-29T10:00:00', tonn: 42), // без ГСМ — рейс, но не в среднем расходе
      pl('2026-12-29T10:00:00', back: '2026-12-30T11:00:00', fuel: 700), // без тонн — не рейс
      pl('2026-12-30T09:00:00', car: 7), // на линии
      pl('2026-12-30T10:00:00', car: 7), // та же машина, второй открытый ПЛ
      pl('2026-12-30T12:00:00', car: 8),
      pl('2026-12-30T19:30:00', car: 9), // выдан позже момента отчёта
      pl('2025-12-30T10:00:00', back: '2025-12-31T10:00:00', tonn: 1000, season: 1), // прошлая зима
      pl('2026-12-30T10:00:00', cg: 2), // не руда
      pl('2026-12-30T10:00:00', lp: 3), // другое направление
    ];
    OreReport at(DateTime to, {DateTime? from, bool live = true}) => buildOreReport(all,
        from: from ?? DateTime(to.year, to.month, to.day), to: to, live: live,
        seasonId: 4, season: 'Зимник 2027', loadingPoints: loading, unloadingPoints: unloading, cargo: cargo);

    test('на момент: за день, на линии, рейсы только с тоннами, прошлый сезон не входит', () {
      final r = at(DateTime(2026, 12, 30, 19, 12));
      final d = r.directions.first;
      expect((d.issued, d.periodTrips, d.periodTons), (4, 2, 84));
      expect(d.carsOnLine, 2); // машин две, открытых ПЛ три
      expect(d.onLine, hasLength(3));
      expect((d.trips, d.tons, d.avgTons, d.avgFuel), (3, 126, 42, 550));
      expect((d.noTons.length, d.noFuel.length), (1, 1));
      expect(r.directions.last.trips, 0);
    });

    test('прошедший день — целиком, как было на его конец', () {
      final d = at(DateTime(2026, 12, 29, 23, 59, 59), live: false).directions.first;
      expect((d.issued, d.periodTrips, d.periodTons, d.trips), (2, 1, 42, 1));
      expect(d.onLine, hasLength(2)); // сдадут их только 30-го
    });

    test('период: несколько дней и произвольные часы', () {
      final week = at(DateTime(2026, 12, 30, 19, 12), from: DateTime(2026, 12, 28)).directions.first;
      expect((week.issued, week.periodTrips, week.periodTons), (7, 3, 126));
      // Ночь с 29-го 20:00 по 30-е 08:00: выдано два, сдан один.
      final night = at(DateTime(2026, 12, 30, 8, 0, 59), from: DateTime(2026, 12, 29, 20), live: false).directions.first;
      expect((night.issued, night.periodTrips, night.periodTons), (2, 1, 40));
    });

    test('заголовок периода', () {
      String head(DateTime from, DateTime to, {bool live = false}) =>
          oreReportText(at(to, from: from, live: live)).split('\n').first;
      expect(head(DateTime(2026, 12, 29), DateTime(2026, 12, 29, 23, 59, 59)), 'Отчёт за 29.12.2026');
      expect(head(DateTime(2026, 12, 25), DateTime(2026, 12, 27, 23, 59, 59)), 'Отчёт за 25.12.2026 – 27.12.2026');
      expect(head(DateTime(2026, 12, 29, 20), DateTime(2026, 12, 30, 8)), 'Отчёт за 29.12.2026 20:00 – 30.12.2026 08:00');
      expect(head(DateTime(2026, 12, 24), DateTime(2026, 12, 30, 19, 12), live: true),
          'Отчёт за 24.12.2026 00:00 – 30.12.2026 19:12');
      final past = oreReportText(at(DateTime(2026, 12, 29, 23, 59, 59), live: false));
      expect(past, contains('За период:'));
      expect(past, contains('На линии на 29.12.2026 23:59: 1 ТС'));
    });

    test('текст: время, рейсы, «на линии» — только машины', () {
      expect(oreReportText(at(DateTime(2026, 12, 30, 19, 12)), dispatcher: 'Софронова В. Д.').split('\n'), [
        'Отчёт за 30.12.2026, 19:12',
        'Руда, Зимник 2027',
        '',
        'ПРОГНОЗ-СЕРЕБРО → ТОПОЛИНОЕ',
        'Сегодня:',
        '  Выдано путевых: 4',
        '  Перевезено: 84,00 т (2 рейса)',
        'На линии: 2 ТС',
        'С начала сезона:',
        '  Рейсов: 3',
        '  Перевезено: 126,00 т',
        '  Средний тоннаж: 42,00 т',
        '  Средний расход ГСМ: 550 л на рейс',
        '',
        'ТОПОЛИНОЕ → НЕЖДАНКА',
        'Сегодня:',
        '  Выдано путевых: 0',
        '  Перевезено: 0 т',
        'На линии: 0',
        'С начала сезона: рейсов ещё нет',
        '',
        'Диспетчер: Софронова В. Д.',
      ]);
    });
  });

  group('программа и сайт', () {
    late Directory tmp;
    late FakeSite site;
    late AppController app;

    setUp(() async {
      tmp = Directory.systemTemp.createTempSync('post_test');
      site = FakeSite();
      app = AppController.test(LocalDb.memory(), site.client, tmp);
      app.api.credentials = const Credentials.token('test');
      app.setOutputDir(tmp.path);
      app.setTemplatePath(File('assets/shablon.xlsx').absolute.path);
      app.openAfterCreate = false;
      await app.refreshAll(fullRegistry: true);
    });
    tearDown(() {
      app.dispose();
      tmp.deleteSync(recursive: true);
    });

    WaybillDraft draft(RoutePreset route, String number, {int driverId = 1}) {
      final d = app.driverById[driverId]!;
      return WaybillDraft(
        route: route,
        numberPl: number,
        dateFrom: DateTime(2026, 12, 9),
        dateTo: DateTime(2026, 12, 19),
        driver: d,
        car: app.carById[d.carIds.first],
        contractor: app.contractorOfDriver(d),
        loadingPlace: 'НГОК',
        unloadingPlace: 'Нежданка',
        distance: '120,5',
        marsh: 'НГОК-Нежданка',
        dispatcher: app.dispatcher,
      );
    }

    test('справочники и поиск водителя по ФИО и номеру ТС', () {
      expect(app.drivers, hasLength(2));
      expect(app.searchDrivers('иванов').single.id, 1);
      expect(app.searchDrivers('h144').single.id, 1); // латиница в номере
      expect(app.searchDrivers('петр').single.id, 2); // ё → е
      expect(app.carMarka(10), 'SHACMAN');
      expect(app.contractorOfDriver(app.driverById[1]!)?.title, 'ИП Иванов');
    });

    test('ПЛ без связи: бланк сразу, запись ждёт в очереди и уходит один раз', () async {
      final route = RoutePreset(key: 'r', name: 'НГОК', prefix: 'НГОК-', loadingPointId: 7, unloadingPointId: 8, cargoId: 9);
      app.saveRoute(route);
      app.selectRoute('r');
      expect(app.currentRoute.prefix, 'НН-Р-'); // приставка сама: НГОК + Нежданка + руда
      expect(app.nextNumber(app.currentRoute), 1);

      app.dispatcher = '  Софронов   В.Д. ';
      site.offline = true;
      final path = await app.createWaybill(draft(app.currentRoute, 'НН-Р-1'));
      expect(app.registry.single.dispatcher, 'Софронов В.Д.');
      await pumpEventQueue();
      expect(File(path).existsSync(), isTrue);
      expect(path, endsWith('Путевой лист НН-Р-1 от 09.12.2026.xlsx'));
      expect(app.registry.single.pending, isTrue);
      expect(app.outbox.single.op, 'registry_create');
      expect(app.nextNumber(app.currentRoute), 2);
      await expectLater(app.createWaybill(draft(app.currentRoute, 'нн-р-1')), throwsA(isA<StateError>()));

      // Приём до отправки — вливается в создание.
      app.accept(app.registry.single, Acceptance(numberTN: 'Т_12/26_55', tonn: '40.5', comment: '', returnedAt: DateTime(2026, 12, 9, 18)));
      await pumpEventQueue();
      expect(app.outbox, hasLength(1));

      site.offline = false;
      await app.syncNow();
      expect(app.outbox, isEmpty);
      expect(site.registry, hasLength(1));
      final sent = site.registry.single;
      expect(sent['numberPL'], 'НН-Р-1');
      expect(sent['marsh'], 'НН-Р'); // маршрут в реестре — сам, как на сайте
      expect(sent['driver'], 1);
      expect(sent['number'], 10);
      expect(sent['pod'], 100);
      expect(sent['loading_point'], 7);
      expect(sent['gruz'], 9);
      expect(sent['distance'], '120.5');
      expect(sent['dispatcher'], 'Софронов В.Д.');
      expect(sent['tonn'], '40.5');
      expect(sent['dataSDPL'], '2026-12-09T18:00:00');
      expect(sent['created_by'], isNull); // me не загружен: вход не выполнялся
      final e = app.registry.single;
      expect(e.id, 1);
      expect(e.pending, isFalse);
      expect(e.returned, isTrue);

      // Повтор той же отправки (ответ потерялся) не создаёт дубль.
      await app.syncNow();
      expect(site.registry, hasLength(1));
    });

    test('номер ПЛ по маршруту в сезоне: ПТ-Р-1, ПТ-Р-2…, новый сезон — снова с 1', () async {
      site.refs['loading-points/'] = [{'id': 7, 'name': 'Прогноз', 'short_name': 'П'}];
      site.refs['unloading-points/'] = [{'id': 8, 'name': 'Тополиная', 'short_name': 'Т'}];
      site.refs['gruzes/'] = [{'id': 9, 'name': 'Руда', 'short_name': 'Р'}];
      site.refs['seasons/'] = [
        {'id': 1, 'name': '2026 зимний', 'date_start': '2026-01-01', 'date_end': '2026-04-30', 'is_active': true},
        {'id': 2, 'name': '2027 зимний', 'date_start': '2026-12-01', 'date_end': '2027-04-30', 'is_active': true},
      ];
      site.registry.addAll([
        {'id': 40, 'numberPL': 'ПТ-Р-57', 'season': 1, 'dataPOPL': '2026-03-01T08:00:00', 'updated_at': '2026-03-01T08:00:00'},
        {'id': 41, 'numberPL': 'ПТ-Р-1', 'season': 1, 'dataPOPL': '2026-01-10T08:00:00', 'updated_at': '2026-01-10T08:00:00'},
      ]);
      await app.refreshAll(fullRegistry: true);
      app.saveRoute(RoutePreset(key: 'pt', name: 'Тополиная', prefix: 'ТН-', loadingPointId: 7, unloadingPointId: 8, cargoId: 9, seasonId: 2));
      app.selectRoute('pt');
      final route = app.currentRoute;
      expect(route.marsh, 'ПТ-Р');
      expect(route.prefix, 'ПТ-Р-');
      expect(app.nextNumber(route), 1); // в «2027 зимнем» ПЛ этого маршрута ещё нет

      // ПТ-Р-1 есть только в прошлом сезоне — в новом такой номер свободен.
      await app.createWaybill(draft(route, 'ПТ-Р-1'));
      expect(app.registry.firstWhere((e) => e.numberPL == 'ПТ-Р-1' && e.seasonId == 2).marsh, 'ПТ-Р');
      expect(app.nextNumber(route), 2);
      await expectLater(app.createWaybill(draft(route, 'ПТ-Р-1')), throwsA(isA<StateError>()));
      await app.createWaybill(draft(route, 'ПТ-Р-2'));
      expect(app.nextNumber(route), 3);

      // Тот же маршрут в прошлом сезоне продолжает его счёт.
      expect(app.nextNumber(route.copy()..seasonId = 1), 58);
      // Маршрут ПЛ (для приставки ТТН) — по приставке номера.
      expect(app.routeOf(app.findByNumber('ПТ-Р-2')!).key, 'pt');
      await app.syncNow();
      expect(site.registry.where((r) => r['season'] == 2).map((r) => r['numberPL']), ['ПТ-Р-1', 'ПТ-Р-2']);
    });

    test('отправка в город пачкой: только сданные, без связи — в очередь, один запрос, история', () async {
      app.dispatcher = 'Софронов В.Д.';
      final route = app.currentRoute;
      site.offline = true;
      await app.createWaybill(draft(route, '1'));
      await app.createWaybill(draft(route, '2', driverId: 2));
      await app.createWaybill(draft(route, '3'));
      final byNo = {for (final e in app.registry) e.numberPL: e};
      app.accept(byNo['1']!, Acceptance(numberTN: '5', returnedAt: DateTime(2026, 12, 10, 9)));
      app.accept(byNo['2']!, Acceptance(numberTN: '6', returnedAt: DateTime(2026, 12, 10, 10)));
      await pumpEventQueue();

      // ПЛ 3 не сдан — пропускается.
      final n = app.sendToCity(app.registry, comment: 'пачка 5, с Петровым');
      expect(n, 2);
      final sent = app.registry.where((e) => e.sent).map((e) => e.numberPL).toList()..sort();
      expect(sent, ['1', '2']);
      expect(app.registry.firstWhere((e) => e.numberPL == '1').dispatchInfo, contains('Отправлен в город (Софронов В.Д.): пачка 5, с Петровым'));
      expect(app.outbox.last.op, 'registry_send_city');
      expect(app.sendToCity(app.registry), 0); // уже отправлены

      site.offline = false;
      site.requests.clear();
      await app.syncNow();
      expect(app.outbox, isEmpty);
      // Пачка — одним запросом на сайт, без правки каждого ПЛ (повтор той же пачки сайт не дублирует).
      expect(site.requests.where((r) => r.contains('send-to-city')), everyElement('POST registries/send-to-city/'));
      expect(site.requests.where((r) => r.startsWith('PATCH')), isEmpty);
      final onSite = {for (final r in site.registry) r['numberPL']: r};
      expect(onSite['1']!['sent_to_city_at'], isNotNull);
      expect(onSite['3']!['sent_to_city_at'], isNull);
      expect('${onSite['2']!['dispatch_info']}'.split('\n'), hasLength(1));
      expect('Отправлен в город'.allMatches('${onSite['1']!['dispatch_info']}'), hasLength(1));
      final e1 = app.registry.firstWhere((e) => e.numberPL == '1');
      expect(e1.pending, isFalse);
      expect(e1.sent, isTrue);

      // Отмена — тоже строкой в истории.
      app.sendToCity([e1], cancel: true, comment: 'ошибся');
      await app.syncNow();
      expect(onSite['1']!['sent_to_city_at'], isNull);
      expect('${onSite['1']!['dispatch_info']}', contains('Отправка в город отменена (Софронов В.Д.): ошибся'));
      expect(app.registry.firstWhere((e) => e.numberPL == '1').sent, isFalse);
    });

    test('правка уже отправленного ПЛ — PATCH; несколько правок без связи объединяются', () async {
      final route = app.currentRoute;
      await app.createWaybill(draft(route, '77'));
      await app.syncNow();
      expect(site.registry.single['id'], 1);

      site.offline = true;
      app.editRegistry(app.registry.single, {'driver2': 2});
      app.accept(app.registry.single, Acceptance(numberTN: '5', tonn: '38', comment: 'перегруз', returnedAt: DateTime(2026, 12, 10, 9)));
      await pumpEventQueue();
      expect(app.outbox.single.op, 'registry_patch');
      expect(app.registry.single.data['driver2'], 2);

      site.offline = false;
      site.requests.clear();
      await app.syncNow();
      expect(site.requests.where((r) => r.startsWith('PATCH')), ['PATCH registries/1/']);
      expect(site.registry.single['driver2'], 2);
      expect(site.registry.single['comment'], 'перегруз');
      expect(app.findForAcceptance('77')?.numberPL, '77');
    });

    test('сайт не принял — ошибка видна, исправление снимает её и отправляет', () async {
      await app.createWaybill(draft(app.currentRoute, 'ПЛОХОЙ'));
      await app.syncNow();
      final e = app.registry.single;
      expect(e.error, contains('Недопустимый номер'));
      expect(app.outbox.single.failed, isTrue);

      app.editRegistry(e, {'numberPL': 'ХОРОШИЙ-1'});
      await app.syncNow();
      expect(app.outbox, isEmpty);
      expect(site.registry.single['numberPL'], 'ХОРОШИЙ-1');
      expect(app.registry.single.error, isNull);
    });

    test('смена диспетчера: недавние сверху, из реестра, убрать из списка, без диспетчера — поле не шлётся', () async {
      site.registry.add({'id': 60, 'numberPL': '60', 'dispatcher': 'Николаева С.С.', 'dataPOPL': '2026-12-08T08:00:00', 'updated_at': '2026-12-08T08:00:00'});
      await app.refreshAll(); // ПЛ «задним числом» — его догружает сверка по id
      expect(app.dispatcherNames, ['Николаева С.С.']);
      app.dispatcher = 'Иванова А.П.';
      app.dispatcher = 'Софронов В.Д.';
      app.dispatcher = 'иванова а.п.';
      expect(app.dispatcher, 'иванова а.п.');
      expect(app.dispatcherNames, ['иванова а.п.', 'Софронов В.Д.', 'Николаева С.С.']);
      app.forgetDispatcher('Николаева С.С.');
      expect(app.dispatcherNames, ['иванова а.п.', 'Софронов В.Д.']);
      app.dispatcher = 'Николаева С.С.'; // выбрали снова — вернулась в список
      expect(app.dispatcherNames.first, 'Николаева С.С.');

      app.dispatcher = '';
      expect(app.dispatcher, '');
      await app.createWaybill(draft(app.currentRoute, '61'));
      await app.syncNow();
      expect(site.registry.last['numberPL'], '61');
      expect(site.registry.last.containsKey('dispatcher'), isFalse);

      // Исправить диспетчера в уже отправленном ПЛ.
      app.editRegistry(app.registry.firstWhere((e) => e.numberPL == '61'), {'dispatcher': 'Софронов В.Д.'});
      await app.syncNow();
      expect(site.registry.last['dispatcher'], 'Софронов В.Д.');
    });

    test('отмена неотправленного ПЛ убирает его из реестра ПК', () async {
      site.offline = true;
      await app.createWaybill(draft(app.currentRoute, '5'));
      await pumpEventQueue();
      app.cancelOutbox(app.outbox.single);
      expect(app.registry, isEmpty);
      expect(app.outbox, isEmpty);
    });

    test('ПЛ, выданный на другом ПК, появляется при сверке', () async {
      site.registry.add({'id': 50, 'numberPL': 'НГОК-9', 'driver': 2, 'number': 11, 'dataPOPL': '2026-12-09T08:00:00', 'updated_at': apiDateTime(DateTime.now())});
      await app.syncNow();
      expect(app.registry.single.numberPL, 'НГОК-9');
      expect(app.carHistory(11).single.id, 50);
      expect(app.notices.value, contains('НГОК-9'));
    });
  });
}
