// Кадры для видеоинструкции (video/post-guide): настоящие экраны программы на вымышленных данных
// и координаты нужных кнопок/полей (rects.json), чтобы рамки и клики в ролике попадали точно.
// Запуск: VIDEO_SHOTS_DIR=$PWD/video/post-guide/assets/shots flutter test test/video_shots_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:agroup_post/core/api.dart';
import 'package:agroup_post/core/controller.dart';
import 'package:agroup_post/core/db.dart';
import 'package:agroup_post/core/models.dart';
import 'package:agroup_post/main.dart';
import 'package:agroup_post/ui/contractors_page.dart';
import 'package:agroup_post/ui/home.dart';
import 'package:agroup_post/ui/queue_dialog.dart';
import 'package:agroup_post/ui/registry_page.dart';
import 'package:agroup_post/ui/settings_page.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'fake_site.dart';

Future<void> _font(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    final file = File(f);
    if (file.existsSync()) loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
  }
  await loader.load();
}

String _api(DateTime t) =>
    '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}'
    'T${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:00';

void main() {
  final out = Platform.environment['VIDEO_SHOTS_DIR'];

  testWidgets('кадры видеоинструкции', (tester) async {
    final rootKey = GlobalKey();
    final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? '/Users/agroup/Documents/flutter';
    const sys = '/System/Library/Fonts/Supplemental';
    if (!File('$sys/Arial.ttf').existsSync()) {
      markTestSkipped('Кадры снимаются на Mac (нужен Arial).');
      return;
    }
    await tester.runAsync(() async {
      await initializeDateFormatting('ru');
      for (final family in ['Segoe UI', 'Arial', 'Roboto']) {
        await _font(family, ['$sys/Arial.ttf', '$sys/Arial Bold.ttf']);
      }
      await _font('MaterialIcons', ['$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
    });
    debugDisableShadows = false;
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    tester.view.devicePixelRatio = 1;

    // ------------------------------------------------ вымышленные справочники и реестр
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    DateTime at(int daysAgo, int hour, [int minute = 0]) => today.subtract(Duration(days: daysAgo)).add(Duration(hours: hour, minutes: minute));
    final site = FakeSite();
    const contractors = {1: 'ООО «Северный путь»', 2: 'ИП Кузьмин А. В.', 3: 'А-Групп'};
    final cars = {
      101: ('А001АА14', 5, 1),
      102: ('Н222НО14', 5, 2),
      103: ('В777ВВ14', 6, 3),
      104: ('Е555ЕЕ14', 7, 2),
      105: ('К310КМ14', 8, 1),
      106: ('М908МР14', 7, 3),
      107: ('Н124РТ14', 5, 3),
    };
    final drivers = {
      1: ('СИДОРОВ ОЛЕГ ПЕТРОВИЧ', 101, 1, '1414 102030', '101-202-303 44', '+7 914 100-20-30'),
      2: ('НИКОЛАЕВ НИКОЛАЙ ИВАНОВИЧ', 102, 2, '1414 223344', '102-203-304 55', '+7 914 200-30-40'),
      3: ('ЕГОРОВ СЕМЁН ВИКТОРОВИЧ', 103, 3, '1414 334455', '103-204-305 66', '+7 914 300-40-50'),
      4: ('ЁЛКИН ПЁТР АНДРЕЕВИЧ', 104, 2, '1414 445566', '104-205-306 77', '+7 914 400-50-60'),
      5: ('БОРИСОВ МАКСИМ ЮРЬЕВИЧ', 105, 1, '1414 556677', '105-206-307 88', '+7 914 500-60-70'),
      6: ('ЗАХАРОВ ИЛЬЯ ОЛЕГОВИЧ', 106, 3, '1414 667788', '106-207-308 99', '+7 914 600-70-80'),
      7: ('ФЁДОРОВ АРТЁМ СЕРГЕЕВИЧ', 107, 3, '1414 778899', '107-208-309 00', '+7 914 700-80-90'),
    };
    site.refs
      ..['drivers/'] = [
        for (final e in drivers.entries)
          {'id': e.key, 'full_name': e.value.$1, 'driver_license': e.value.$4, 'snils': e.value.$5, 'phone_1': e.value.$6,
            'cars': [e.value.$2], 'contractor': e.value.$3, 'status': 'approved'},
      ]
      ..['cars/'] = [for (final e in cars.entries) {'id': e.key, 'number': e.value.$1, 'marka': e.value.$2, 'pod': e.value.$3}]
      ..['podryads/'] = [
        for (final e in contractors.entries)
          {'id': e.key, 'org_name': e.value, 'inn': '14000000000${e.key}',
            'drivers': [for (final d in drivers.entries) if (d.value.$3 == e.key) d.key],
            'cars': [for (final c in cars.entries) if (c.value.$3 == e.key) c.key], 'status': 'APPROVED'},
      ]
      ..['car-markas/'] = [
        {'id': 5, 'name': 'SHACMAN'}, {'id': 6, 'name': 'VOLVO'}, {'id': 7, 'name': 'КАМАЗ'}, {'id': 8, 'name': 'HOWO'},
      ]
      ..['loading-points/'] = [{'id': 7, 'name': 'НГОК'}, {'id': 17, 'name': 'Якутск'}]
      ..['unloading-points/'] = [{'id': 8, 'name': 'Нежданка'}, {'id': 18, 'name': 'Тополиное'}]
      ..['gruzes/'] = [{'id': 9, 'name': 'Руда'}, {'id': 19, 'name': 'Сборный груз'}]
      ..['organizations/'] = [{'id': 1, 'name': 'ООО «А-Групп»', 'short_name': 'А-Групп'}]
      ..['customers/'] = [{'id': 1, 'name': 'ООО «Нежданинское»'}];
    var nextId = 1;
    Map<String, dynamic> pl(String no, int driver, DateTime issued,
        {DateTime? returned, String ttn = '', String? tonn, String? fuel, String marsh = 'НГОК-Нежданка', String dispatcher = 'Николаева С. С.'}) {
      final d = drivers[driver]!;
      return {
        'id': nextId++, 'numberPL': no, 'dispatcher': dispatcher, 'driver': driver, 'number': d.$2, 'pod': d.$3,
        'marsh': marsh, 'loading_point': marsh.startsWith('НГОК') ? 7 : 17, 'unloading_point': marsh.startsWith('НГОК') ? 8 : 18,
        'gruz': marsh.startsWith('НГОК') ? 9 : 19, 'dataPOPL': _api(issued), 'dataSDPL': returned == null ? null : _api(returned),
        'numberTN': ttn, 'tonn': tonn, 'fuel_consumption': fuel, 'updated_at': _api(returned ?? issued),
        if (returned != null) 'loading_time': _api(issued.add(const Duration(hours: 5))),
        if (returned != null) 'unloading_time': _api(returned.subtract(const Duration(hours: 3))),
      };
    }

    final mm = '${now.month.toString().padLeft(2, '0')}/${(now.year % 100).toString().padLeft(2, '0')}';
    site.registry.addAll([
      pl('НГОК-124', 1, at(5, 9), returned: at(4, 7, 20), ttn: 'Т_${mm}_436', tonn: '40.100', fuel: '305.00'),
      pl('НГОК-125', 6, at(4, 10), returned: at(3, 8, 10), ttn: 'Т_${mm}_437', tonn: '39.800', fuel: '298.50'),
      pl('ЯК-14', 3, at(3, 11), returned: at(2, 9), marsh: 'Якутск', ttn: 'Т_${mm}_438', tonn: '18.000'),
      pl('НГОК-126', 7, at(2, 9, 30)), // ТС Н124РТ14 так и не сдало — предупреждение при новой выдаче
      pl('НГОК-127', 3, at(2, 12), returned: at(1, 18), ttn: 'Т_${mm}_440', tonn: '41.000', fuel: '312.00'),
      pl('НГОК-128', 1, at(1, 9), returned: at(0, 6, 30), ttn: 'Т_${mm}_441', tonn: '40.500', fuel: '310.00'),
      pl('НГОК-129', 4, at(1, 19)),
      pl('НГОК-130', 2, at(0, 7, 40), dispatcher: 'Софронова В. Д.'),
      pl('НГОК-131', 5, at(0, 8, 10), dispatcher: 'Софронова В. Д.'),
    ]);

    final dir = (await tester.runAsync(() => Directory.systemTemp.createTemp('post_video_')))!;
    final app = AppController.test(LocalDb.memory(), site.client, dir);
    app.api.baseUrl = 'https://agroup14.ru'; // подставной сайт отвечает на любой адрес
    // Папка бланков как на Windows: файлы пишутся во временную папку теста (текущий каталог).
    final cwd = Directory.current;
    Directory.current = dir;
    addTearDown(() => Directory.current = cwd);
    app.setOutputDir(r'C:\Users\Диспетчер\Documents\Путевые листы');
    app.openAfterCreate = false;
    app.saveRoute(RoutePreset(key: 'ngok', name: 'НГОК-Нежданка', prefix: 'НГОК-', ttnPrefix: 'Т_', marsh: 'НГОК-Нежданка',
        loadingPointId: 7, unloadingPointId: 8, cargoId: 9, organizationId: 1, customerId: 1, distance: '120', color: 1));
    app.saveRoute(RoutePreset(key: 'ykt', name: 'Якутск', prefix: 'ЯК-', ttnPrefix: 'Т_', marsh: 'Якутск',
        loadingPointId: 17, unloadingPointId: 18, cargoId: 19, color: 2));
    app.selectRoute('ngok');

    // ------------------------------------------------ съёмка
    final rects = <String, Map<String, List<double>>>{};
    var marks = <String, List<double>>{};
    void mark(String name, Finder f) {
      final r = tester.getRect(f.first);
      marks[name] = [r.left, r.top, r.width, r.height].map((v) => (v * 10).roundToDouble() / 10).toList();
    }

    void markIf(String name, Finder f) {
      if (f.evaluate().isNotEmpty) mark(name, f);
    }

    Future<void> shot(String name) async {
      await tester.pumpAndSettle();
      rects[name] = marks;
      marks = {};
      if (out == null) return;
      final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(rootKey));
      await tester.runAsync(() async {
        final image = await boundary.toImage();
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        await Directory(out).create(recursive: true);
        await File('$out/$name.png').writeAsBytes(png!.buffer.asUint8List());
      });
    }

    BuildContext ctx() => tester.element(find.byType(HomeShell));
    Future<void> clearToasts() async {
      ScaffoldMessenger.of(ctx()).clearSnackBars();
      await tester.pumpAndSettle();
    }

    Future<void> closeDialog() async {
      Navigator.of(ctx()).pop();
      await tester.pumpAndSettle();
    }

    Finder field(String label) => find.widgetWithText(TextField, label);
    Finder rail(String label) => find.descendant(of: find.byType(NavigationRail), matching: find.text(label));
    Future<void> tab(String label) async {
      await tester.tap(rail(label));
      await tester.pumpAndSettle();
    }

    Future<void> type(Finder f, String text, {bool enter = false}) async {
      await tester.tap(f);
      await tester.pump();
      await tester.enterText(f, text);
      await tester.pump();
      if (enter) await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(RepaintBoundary(key: rootKey, child: ChangeNotifierProvider.value(value: app, child: const PostApp())));
    await tester.pumpAndSettle();

    // 1. Вход.
    mark('mode', find.text('Логин и пароль'));
    mark('login', field('Логин на сайте'));
    mark('password', field('Пароль'));
    mark('enter', find.byType(FilledButton).last);
    await shot('login');
    await tester.enterText(field('Логин на сайте'), 'dispatcher2');
    await tester.enterText(field('Пароль'), 'demo-password');
    mark('login', field('Логин на сайте'));
    mark('password', field('Пароль'));
    mark('enter', find.byType(FilledButton).last);
    await shot('login-filled');

    app.api.credentials = const Credentials.token('demo');
    app.me = {'id': 3, 'username': 'dispatcher2', 'first_name': 'Диспетчер', 'last_name': ''};
    await tester.runAsync(() => app.refreshAll(fullRegistry: true));
    app.dispatcher = '';
    app.notifyListeners();
    await tester.pumpAndSettle();

    // 2. Главный экран и диспетчер.
    mark('rail', find.byType(NavigationRail));
    mark('online', find.textContaining('На связи'));
    mark('queue', find.text('Очередь'));
    mark('refresh', find.byTooltip('Обновить справочники и реестр'));
    mark('dispatcher', find.text('Укажите диспетчера'));
    mark('routes', find.text('Маршрут'));
    mark('recent', find.text('Последние ПЛ'));
    await shot('home');
    await tester.tap(find.text('Укажите диспетчера'));
    await tester.pumpAndSettle();
    mark('dialog', find.byType(Dialog));
    await shot('dispatcher');
    await tester.enterText(find.descendant(of: find.byType(Dialog), matching: find.byType(TextField)).first, 'Софронова В. Д.');
    await tester.pumpAndSettle();
    mark('dialog', find.byType(Dialog));
    await shot('dispatcher-typed');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    if (find.byType(Dialog).evaluate().isNotEmpty) {
      await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.byType(FilledButton)).last);
      await tester.pumpAndSettle();
    }
    await clearToasts();
    mark('dispatcher', find.text('Софронова В. Д.').first);
    await shot('home-dispatcher');

    // 3. Путевой лист: маршрут и водитель.
    mark('ngok', find.text('НГОК-Нежданка').first);
    mark('ykt', find.text('Якутск').first);
    mark('number', field('Номер ПЛ'));
    await shot('wb-route');
    final search = field('ФИО или номер машины');
    await type(search, 'сидор');
    mark('search', search);
    mark('hits', find.text('Сидоров Олег Петрович').first);
    await shot('wb-hits');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    mark('search', search);
    mark('card', find.text('ФИО водителя'));
    mark('history', find.textContaining('История ТС'));
    await shot('wb-driver');
    await tester.ensureVisible(find.text('Создать путевой лист'));
    await tester.pumpAndSettle();
    mark('number', field('Номер ПЛ'));
    mark('dates', field('Срок действия с'));
    mark('trip', find.text('Данные рейса для бланка'));
    mark('create', find.text('Создать путевой лист'));
    await shot('wb-number');
    await tester.tap(find.text('Данные рейса для бланка'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(field('Расстояние, км'));
    await tester.pumpAndSettle();
    mark('trip', find.text('Данные рейса для бланка'));
    mark('distance', field('Расстояние, км'));
    await shot('wb-trip');
    await tester.ensureVisible(find.text('Данные рейса для бланка'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Данные рейса для бланка'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Создать путевой лист'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Создать путевой лист'));
    for (var i = 0; i < 40 && find.textContaining('создан и записан').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    markIf('toast', find.textContaining('создан и записан'));
    markIf('status', find.textContaining('создан: '));
    mark('recent', find.text('Последние ПЛ'));
    mark('number', field('Номер ПЛ'));
    await shot('wb-created');
    await clearToasts();

    // Машина не сдала прошлый ПЛ — предупреждение.
    await type(search, 'н124', enter: true);
    mark('banner', find.textContaining('ТС не сдало ПЛ'));
    mark('history', find.textContaining('История ТС'));
    await shot('wb-warning');
    await tester.ensureVisible(find.text('Создать путевой лист'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Создать путевой лист'));
    await tester.pumpAndSettle();
    mark('confirm', find.byType(AlertDialog));
    await shot('wb-confirm');
    await tester.tap(find.text('Отмена').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Очистить').first);
    await tester.pumpAndSettle();

    // 4. Реестр ПЛ и приём.
    await tab('Реестр ПЛ');
    mark('accept', find.text('Приём ПЛ'));
    mark('search', find.byType(TextField).at(6));
    mark('filters', find.text('Не сданы'));
    mark('table', find.text('№ ПЛ').first);
    await shot('reg');
    await tester.tap(find.text('Не сданы'));
    await tester.pumpAndSettle();
    mark('filters', find.text('Не сданы'));
    await shot('reg-open');
    await tester.tap(find.text('Все'));
    await tester.pumpAndSettle();

    final plNo = field('Номер путёвки');
    await type(plNo, '129', enter: true);
    mark('number', plNo);
    mark('found', find.text('ПЛ НГОК-129'));
    mark('foundCar', find.textContaining('Заправлено по программе'));
    mark('ttn', field('Номер ТТН'));
    await shot('acc-found');
    await tester.enterText(field('Номер ТТН'), '442');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.enterText(field('День погрузки'), '${now.subtract(const Duration(days: 1)).day}');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.enterText(field('День выгрузки'), '${now.day}');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.enterText(field('Кол-во тонн'), '41,2');
    await tester.pumpAndSettle();
    mark('ttn', field('Номер ТТН'));
    mark('days', field('День погрузки'));
    mark('unload', field('День выгрузки'));
    mark('tonn', field('Кол-во тонн'));
    mark('note', field('Примечание'));
    mark('save', find.text('Сохранить').first);
    await shot('acc-filled');
    await tester.tap(find.text('Сохранить').first);
    await tester.pumpAndSettle();
    markIf('toast', find.byType(SnackBar));
    markIf('msg', find.textContaining('сохранён, ТТН'));
    mark('number', plNo);
    mark('row', find.text('НГОК-129').last);
    await shot('acc-saved');
    await clearToasts();

    // Карточка ПЛ.
    showRegistryCard(ctx(), app.registry.firstWhere((e) => e.numberPL == 'НГОК-129'));
    await tester.pumpAndSettle();
    mark('card', find.byType(Dialog));
    mark('buttons', find.text('Сменить водителя'));
    mark('print', find.text('Бланк ПЛ'));
    await shot('reg-card');
    await closeDialog();

    // 5. Водители, подрядчики, ТС.
    await tab('Водители');
    await tester.tap(find.text('Сидоров Олег Петрович').first);
    await tester.pumpAndSettle();
    mark('search', find.byType(TextField).first);
    mark('add', find.byIcon(Icons.add).first);
    mark('edit', find.text('Изменить'));
    mark('pls', find.textContaining('Путевые листы водителя'));
    await shot('drivers');
    await tab('Подрядчики');
    await tester.tap(find.text('ООО «Северный путь»').first);
    await tester.pumpAndSettle();
    await shot('contractors');
    await tab('ТС');
    await tester.tap(find.text('Н124РТ14').first);
    await tester.pumpAndSettle();
    await shot('cars');
    showCarDialog(ctx(), app.carById[107]);
    await tester.pumpAndSettle();
    await shot('car-edit');
    await closeDialog();

    // 6. Отчёт за смену.
    await tab('Отчёт');
    mark('shift', find.text('1 смена (08–20)'));
    mark('date', find.textContaining('Дата:'));
    mark('copy', find.byTooltip('Скопировать'));
    mark('csv', find.text('Список водителей для Excel'));
    mark('text', find.text('Текст отчёта'));
    await shot('report');

    // 7. Без интернета: запись ждёт в очереди.
    site.offline = true;
    final e131 = app.registry.firstWhere((e) => e.numberPL == 'НГОК-131');
    app.accept(e131, Acceptance(numberTN: 'Т_${mm}_443', tonn: '39.6'));
    await tester.runAsync(() => app.syncNow());
    await tester.pumpAndSettle();
    await tab('Реестр ПЛ');
    mark('offline', find.byIcon(Icons.cloud_off_outlined));
    mark('queue', find.textContaining('Очередь'));
    await shot('offline');
    showQueueDialog(ctx());
    await tester.pumpAndSettle();
    mark('dialog', find.byType(Dialog));
    await shot('queue');
    await closeDialog();
    site.offline = false;
    await tester.runAsync(() => app.syncNow());
    await tester.pumpAndSettle();

    // 8. Настройки.
    await tab('Настройки');
    mark('routes', find.text('Маршруты'));
    mark('addRoute', find.text('Маршрут').last);
    mark('blank', find.text('Бланк путевого листа'));
    mark('folder', field('Папка для путевых листов'));
    await shot('settings');
    showRouteDialog(ctx(), app.routes.firstWhere((r) => r.key == 'ngok').copy());
    await tester.pumpAndSettle();
    mark('dialog', find.byType(Dialog));
    await shot('route-edit');
    await closeDialog();
    await tester.scrollUntilVisible(find.text('Проверить обновления'), 300, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    mark('update', find.text('Проверить обновления'));
    await shot('settings-2');

    if (out != null) {
      await tester.runAsync(() => File('$out/rects.json')
          .writeAsString(const JsonEncoder.withIndent(' ').convert({'size': [1440, 900], 'shots': rects})));
    }
    // ignore: avoid_print
    print('кадров: ${rects.length}');
    debugDisableShadows = true;
  });
}
