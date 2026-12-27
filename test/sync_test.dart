// Сверка с сайтом, удаление ПЛ, справочники без связи.
import 'dart:io';

import 'package:agroup_post/core/api.dart';
import 'package:agroup_post/core/controller.dart';
import 'package:agroup_post/core/db.dart';
import 'package:agroup_post/core/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'fake_site.dart';

void main() {
  setUpAll(() => initializeDateFormatting('ru'));

  late Directory tmp;
  late FakeSite site;
  late AppController app;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('post_sync');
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

  WaybillDraft draft(String number, {int driverId = 1, int? carId}) {
    final d = app.driverById[driverId]!;
    return WaybillDraft(
      route: app.currentRoute,
      numberPl: number,
      dateFrom: DateTime(2026, 12, 9),
      dateTo: DateTime(2026, 12, 19),
      driver: d,
      car: app.carById[carId ?? d.carIds.first],
      contractor: app.contractorOfDriver(d),
      loadingPlace: 'НГОК',
      unloadingPlace: 'Нежданка',
      distance: '120',
      marsh: 'НГОК-Нежданка',
      dispatcher: app.dispatcher,
    );
  }

  Map<String, dynamic> siteRow(int id, String no) => {
        'id': id, 'numberPL': no, 'driver': 1, 'number': 10, 'marsh': 'НН-Р', 'updated_at': '2026-12-01T09:00:00',
        'dataPOPL': '2026-12-01T09:00:00',
      };

  test('ПЛ, удалённый на сайте, исчезает на посту при сверке; пропущенный — догружается', () async {
    site.registry.addAll([siteRow(1, 'НН-Р-1'), siteRow(2, 'НН-Р-2'), siteRow(3, 'НН-Р-3')]);
    await app.refreshAll(fullRegistry: true);
    expect(app.registry.map((e) => e.numberPL), containsAll(['НН-Р-1', 'НН-Р-2', 'НН-Р-3']));

    // На сайте ПЛ 2 удалили, а ПЛ 4 добавили «задним числом» (старый updated_at — обычная выборка его не видит).
    site.registry.removeWhere((r) => r['id'] == 2);
    site.registry.add(siteRow(4, 'НН-Р-4'));
    await app.refreshAll();
    final numbers = app.registry.map((e) => e.numberPL).toSet();
    expect(numbers.contains('НН-Р-2'), isFalse);
    expect(numbers.contains('НН-Р-4'), isTrue);
    expect(site.requests, contains('GET registries/ids/'));
  });

  test('удаление ПЛ: без связи — сразу пропадает и ждёт в очереди, со связью — удаляется на сайте', () async {
    await app.createWaybill(draft('1'));
    await app.createWaybill(draft('2'));
    await app.syncNow();
    expect(site.registry, hasLength(2));

    site.offline = true;
    app.deleteRegistry(app.registry.firstWhere((e) => e.numberPL == '1'));
    await pumpEventQueue();
    expect(app.registry.map((e) => e.numberPL), ['2']);
    expect(app.outbox.single.op, 'registry_delete');
    expect(site.registry, hasLength(2));

    site.offline = false;
    await app.syncNow();
    expect(app.outbox, isEmpty);
    expect(site.registry.map((r) => r['numberPL']), ['2']);
    expect(app.registry.map((e) => e.numberPL), ['2']);
  });

  test('ещё не отправленный ПЛ удаляется только на посту; ПЛ с заправками сайт не даёт удалить', () async {
    site.offline = true;
    await app.createWaybill(draft('5'));
    app.deleteRegistry(app.registry.single);
    expect(app.registry, isEmpty);
    expect(app.outbox, isEmpty);
    await pumpEventQueue();

    site.offline = false;
    await app.createWaybill(draft('6'));
    await app.syncNow();
    expect(site.registry.map((r) => r['numberPL']), ['6']);
    site.registry.single['fuel_lock'] = true;
    app.deleteRegistry(app.registry.single);
    await app.syncNow();
    // ПЛ вернулся в реестр с причиной, запись в очереди — с ошибкой.
    final e = app.registry.single;
    expect(e.numberPL, '6');
    expect(e.error, contains('заправки ГСМ'));
    expect(app.outbox.single.failed, isTrue);
    app.cancelOutbox(app.outbox.single);
    expect(app.outbox, isEmpty);
    expect(app.registry.single.deleted, isFalse);
  });

  test('водитель и ТС без связи: временный номер, ПЛ на нового водителя уходит после него', () async {
    site.offline = true;
    final car = await app.saveCar(null, {'number': 'Х777ХХ14', 'marka': 5, 'model': 6});
    expect(car.id, lessThan(0));
    final d = await app.saveDriver(null, {'full_name': 'СИДОРОВ СИДОР', 'cars': [car.id], 'contractor': 100});
    expect(d.id, lessThan(0));
    expect(app.searchDrivers('сидор').single.id, d.id);
    await app.createWaybill(draft('7', driverId: d.id, carId: car.id));
    expect(app.outbox.map((o) => o.op), ['ref_create', 'ref_create', 'registry_create']);

    // Связь вернулась: сначала ТС, потом водитель (с настоящим id ТС), потом ПЛ с настоящими id.
    site.offline = false;
    await app.syncNow();
    expect(app.outbox, isEmpty);
    final siteCar = site.refs['cars/']!.firstWhere((c) => c['number'] == 'Х777ХХ14');
    final siteDriver = site.refs['drivers/']!.firstWhere((x) => x['full_name'] == 'СИДОРОВ СИДОР');
    expect(siteDriver['cars'], [siteCar['id']]);
    final pl = site.registry.firstWhere((r) => r['numberPL'] == '7');
    expect(pl['driver'], siteDriver['id']);
    expect(pl['number'], siteCar['id']);
    expect(app.registry.single.driverId, siteDriver['id']);
    expect(app.driverById[siteDriver['id']]?.fullName, 'СИДОРОВ СИДОР');
    expect(app.drivers.where((x) => x.id < 0), isEmpty);

    // Правка без связи переживает обновление справочников и уходит PATCH-ем.
    site.offline = true;
    await app.saveDriver(siteDriver['id'] as int, {'phone_1': '+7 914 000-00-00'});
    site.offline = false;
    await app.sync.pullRefs();
    expect(app.db.ref(RefKind.drivers, siteDriver['id'] as int)!['phone_1'], '+7 914 000-00-00');
    await app.syncNow();
    expect(siteDriver['phone_1'], '+7 914 000-00-00');
    expect(app.outbox, isEmpty);
  });

  test('со связью справочник сохраняется сразу, ошибка сайта — здесь же', () async {
    final d = await app.saveDriver(null, {'full_name': 'НОВИКОВ НИКИТА', 'cars': [10]});
    expect(d.id, greaterThan(0));
    expect(app.outbox, isEmpty);
    await expectLater(app.saveDriver(null, {'full_name': 'ПЛОХОЙ'}), throwsA(isA<ApiError>()));
  });

  test('ПЛ удалили, пока он создавался на сайте, — удаляется и там', () async {
    final created = app.createWaybill(draft('8')); // запрос на сайт уходит сразу
    await created;
    app.deleteRegistry(app.registry.single); // ответ сайта ещё не обработан
    await pumpEventQueue();
    await app.syncNow();
    expect(app.registry, isEmpty);
    expect(app.outbox, isEmpty);
    expect(site.registry, isEmpty);
  });

  test('сезон реестра: копия только выбранного сезона, обмен и сверка — тоже по нему', () async {
    site.registry.addAll([
      {...siteRow(1, 'А-1'), 'season': 1},
      {...siteRow(2, 'А-2'), 'season': 2},
      {...siteRow(3, 'А-3'), 'season': 2},
    ]);
    await app.refreshAll(fullRegistry: true);
    expect(app.registry, hasLength(3));

    await app.setSyncSeason(2);
    expect(app.registry.map((e) => e.numberPL).toSet(), {'А-2', 'А-3'});
    expect(site.requests.where((r) => r.startsWith('GET registries/')).last, contains('registries/'));

    // ПЛ сезона 1 на сайте меняется — сюда не приходит; ПЛ сезона 2 удалили — уходит при сверке.
    site.registry.add({...siteRow(4, 'А-4'), 'season': 1, 'updated_at': '2026-12-02T09:00:00'});
    site.registry.removeWhere((r) => r['id'] == 3);
    await app.refreshAll();
    expect(app.registry.map((e) => e.numberPL).toSet(), {'А-2'});

    // Обратно на все сезоны.
    await app.setSyncSeason(null);
    expect(app.registry.map((e) => e.numberPL).toSet(), {'А-1', 'А-2', 'А-4'});
  });

  test('правка расстояния, тонн и ТТН из карточки уходит на сайт', () async {
    await app.createWaybill(draft('9'));
    await app.syncNow();
    final e = app.registry.single;
    app.editRegistry(e, {'distance': '130.5', 'tonn': '41.2', 'numberTN': 'Т_12/26_77'});
    await app.syncNow();
    final row = site.registry.single;
    expect(row['distance'], '130.5');
    expect(row['tonn'], '41.2');
    expect(row['numberTN'], 'Т_12/26_77');
    expect(app.registry.single.distance, 130.5);
  });

  test('бортовой номер: поиск ТС и водителя по нему, правка уходит на сайт', () async {
    expect(app.carById[11]!.board, '15');
    expect(app.carById[11]!.title, 'А001АА14 (борт 15)');
    expect(app.searchCars('15').first.id, 11);
    expect(app.searchDrivers('15').single.id, 2); // водитель этой машины
    site.offline = true;
    await app.saveCar(11, {'board_number': '16'});
    expect(app.carById[11]!.board, '16');
    site.offline = false;
    await app.syncNow();
    expect(site.refs['cars/']!.firstWhere((c) => c['id'] == 11)['board_number'], '16');
  });

  test('пункт погрузки без связи: временный id в маршруте заменяется настоящим', () async {
    site.offline = true;
    final lp = await app.saveRef(RefKind.loadingPoints, null, {'name': 'Прогноз', 'short_name': 'П'});
    expect(lp.id, lessThan(0));
    app.saveRoute(app.currentRoute.copy()
      ..loadingPointId = lp.id
      ..unloadingPointId = 8
      ..cargoId = 19);
    expect(app.routeCode(app.currentRoute), 'ПН-С');
    site.offline = false;
    await app.syncNow();
    final real = site.refs['loading-points/']!.firstWhere((x) => x['name'] == 'Прогноз')['id'] as int;
    expect(app.currentRoute.loadingPointId, real);
    expect(app.loadingPoints[real]!.shortName, 'П');
    expect(app.outbox, isEmpty);
  });

  test('ПЛ с другим грузом, чем в маршруте: код и номер по нему, маршрут не меняется', () async {
    app.saveRoute(app.currentRoute.copy()
      ..loadingPointId = 7
      ..unloadingPointId = 8
      ..cargoId = 9);
    final route = app.currentRoute;
    final once = route.copy()..cargoId = 19;
    app.applyRouteCode(once);
    expect(once.prefix, 'НН-С-');
    final d = draft('НН-С-${app.nextNumber(once)}');
    await app.createWaybill(WaybillDraft(
      route: once, numberPl: d.numberPl, dateFrom: d.dateFrom, dateTo: d.dateTo, driver: d.driver, car: d.car,
      contractor: d.contractor, dispatcher: '', marsh: '', cargo: 'Сборный груз'));
    await app.syncNow();
    final row = site.registry.single;
    expect(row['numberPL'], 'НН-С-1');
    expect(row['marsh'], 'НН-С');
    expect(row['gruz'], 19);
    expect(app.currentRoute.cargoId, 9);
    expect(app.currentRoute.prefix, 'НН-Р-');
  });
}
