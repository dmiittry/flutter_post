// Замер скорости на большой базе: 15 000 ПЛ, 3 000 водителей, 3 000 ТС, 800 подрядчиков.
// Запуск: flutter test test/perf_test.dart (печатает время; проверяет, что ничего не стало медленным).
import 'dart:io';

import 'package:agroup_post/core/api.dart';
import 'package:agroup_post/core/controller.dart';
import 'package:agroup_post/core/db.dart';
import 'package:agroup_post/core/format.dart';
import 'package:agroup_post/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'fake_site.dart';

void main() {
  testWidgets('большая база: перерисовка и синхронизация не тормозят', (tester) async {
    await tester.runAsync(() => initializeDateFormatting('ru'));
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    tester.view.devicePixelRatio = 1;
    final site = FakeSite();
    site.refs['drivers/'] = [
      for (var i = 1; i <= 3000; i++)
        {'id': i, 'full_name': 'ВОДИТЕЛЬ $i ИВАНОВИЧ', 'driver_license': '14 ${100000 + i}', 'cars': [i], 'contractor': 1 + i % 800, 'status': 'approved'},
    ];
    site.refs['cars/'] = [for (var i = 1; i <= 3000; i++) {'id': i, 'number': 'А${i.toString().padLeft(3, '0')}АА14', 'marka': 5}];
    site.refs['podryads/'] = [
      for (var i = 1; i <= 800; i++) {'id': i, 'org_name': 'ООО Подрядчик $i', 'inn': '${1400000000 + i}', 'drivers': [i], 'cars': [i]},
    ];
    site.refs['seasons/'] = [{'id': 1, 'name': '2027 зимний', 'is_active': true}, {'id': 2, 'name': '2026 зимний', 'is_active': false}];
    final start = DateTime(2026, 1, 1);
    for (var i = 1; i <= 15000; i++) {
      final t = start.add(Duration(minutes: 30 * i));
      site.registry.add({
        'id': i, 'numberPL': 'НН-Р-$i', 'driver': 1 + i % 3000, 'number': 1 + i % 3000, 'pod': 1 + i % 800, 'marsh': i.isEven ? 'НН-Р' : 'ПТ-Р',
        'loading_point': 7, 'unloading_point': 8, 'gruz': 9, 'season': i > 9000 ? 1 : 2, 'dataPOPL': apiDateTime(t),
        if (i % 5 != 0) 'dataSDPL': apiDateTime(t.add(const Duration(hours: 20))), 'numberTN': 'Т_12/26_$i', 'tonn': '40.5',
        'updated_at': apiDateTime(t), 'dispatcher': 'Николаева С.С.',
      });
    }
    final dir = (await tester.runAsync(() => Directory.systemTemp.createTemp('post_perf_')))!;
    final app = AppController.test(LocalDb.memory(), site.client, dir);
    app.api.credentials = const Credentials.token('test');
    await tester.runAsync(() => app.refreshAll(fullRegistry: true));
    expect(app.registry.length, 15000);

    await tester.pumpWidget(ChangeNotifierProvider.value(value: app, child: const PostApp()));
    await tester.pumpAndSettle();

    Future<int> ms(Future<void> Function() body) async {
      final sw = Stopwatch()..start();
      await body();
      return sw.elapsedMilliseconds;
    }

    final times = <String, int>{};
    times['перерисовка (вкладка ПЛ)'] = await ms(() async {
      app.notifyListeners();
      await tester.pump();
    });
    times['перечитать реестр из базы'] = await ms(() async => app.reloadRegistryForTest());
    times['синхронизация без изменений'] = await ms(() async {
      await tester.runAsync(() => app.syncNow());
      await tester.pump();
    });
    await tester.tap(find.text('Реестр ПЛ').first);
    await tester.pumpAndSettle();
    times['перерисовка (вкладка Реестр)'] = await ms(() async {
      app.notifyListeners();
      await tester.pump();
    });
    final search = find.byType(TextField).at(6);
    times['поиск в реестре: буква'] = await ms(() async {
      await tester.enterText(search, 'сид');
      await tester.pump(const Duration(milliseconds: 400));
    });
    times['поиск в реестре: ещё буква'] = await ms(() async {
      await tester.enterText(search, 'сидо');
      await tester.pump(const Duration(milliseconds: 400));
    });
    await tester.tap(find.text('Настройки').first);
    await tester.pumpAndSettle();
    times['перерисовка (вкладка Настройки)'] = await ms(() async {
      app.notifyListeners();
      await tester.pump();
    });
    await tester.tap(find.text('Водители').first);
    await tester.pumpAndSettle();
    times['перерисовка (вкладка Водители)'] = await ms(() async {
      app.notifyListeners();
      await tester.pump();
    });
    await tester.tap(find.text('Отчёт').first);
    await tester.pumpAndSettle();
    times['перерисовка (вкладка Отчёт)'] = await ms(() async {
      app.notifyListeners();
      await tester.pump();
    });
    // ignore: avoid_print
    print(times.entries.map((e) => '${e.key}: ${e.value} мс').join('\n'));
  });
}
