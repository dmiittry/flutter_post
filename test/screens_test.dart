// Все вкладки и окна программы с данными: отрисовываются без ошибок вёрстки.
// Снимки в PNG (посмотреть вёрстку без запуска на Windows): SCREENS_DIR=/путь flutter test test/screens_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:agroup_post/core/api.dart';
import 'package:agroup_post/core/controller.dart';
import 'package:agroup_post/core/db.dart';
import 'package:agroup_post/core/format.dart';
import 'package:agroup_post/core/models.dart';
import 'package:agroup_post/core/updater.dart';
import 'package:agroup_post/main.dart';
import 'package:agroup_post/ui/contractors_page.dart';
import 'package:agroup_post/ui/drivers_page.dart';
import 'package:agroup_post/ui/home.dart';
import 'package:agroup_post/ui/queue_dialog.dart';
import 'package:agroup_post/ui/registry_page.dart';
import 'package:agroup_post/ui/settings_page.dart';
import 'package:agroup_post/ui/update.dart';
import 'package:agroup_post/ui/widgets.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'fake_site.dart';

/// Загрузить шрифт из первых найденных файлов. false — файлов нет.
Future<bool> _font(String family, List<String> files) async {
  final loader = FontLoader(family);
  var found = false;
  for (final f in files) {
    final file = File(f);
    if (file.existsSync()) {
      loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
      found = true;
    }
  }
  await loader.load();
  return found;
}

/// Настоящий шрифт с кириллицей: Arial на Mac, Segoe UI/Arial на Windows.
/// Без него тест рисует текст служебными квадратами и проверка вёрстки теряет смысл.
const _textFonts = [
  ['/System/Library/Fonts/Supplemental/Arial.ttf', '/System/Library/Fonts/Supplemental/Arial Bold.ttf'],
  [r'C:\Windows\Fonts\segoeui.ttf', r'C:\Windows\Fonts\segoeuib.ttf'],
  [r'C:\Windows\Fonts\arial.ttf', r'C:\Windows\Fonts\arialbd.ttf'],
];

void main() {
  final out = Platform.environment['SCREENS_DIR'];

  testWidgets('экраны', (tester) async {
    final rootKey = GlobalKey();
    final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? '/Users/agroup/Documents/flutter';
    final files = _textFonts.firstWhere((f) => File(f.first).existsSync(), orElse: () => const []);
    if (files.isEmpty) {
      markTestSkipped('Нет шрифта Arial/Segoe UI — вёрстку проверить нельзя.');
      return;
    }
    await tester.runAsync(() async {
      await initializeDateFormatting('ru');
      for (final family in ['Segoe UI', 'Arial', 'Roboto']) {
        await _font(family, files);
      }
      await _font('MaterialIcons', ['$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
    });
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    tester.view.devicePixelRatio = 1;

    final dir = (await tester.runAsync(() => Directory.systemTemp.createTemp('post_screens_')))!;
    final site = FakeSite();
    final now = DateTime.now();
    String at(int daysAgo, int hour) => apiDateTimeLocal(now.subtract(Duration(days: daysAgo)), hour);
    site.registry.addAll([
      {'id': 1, 'numberPL': 'НН-Р-120', 'dispatcher': 'Николаева С.С.', 'driver': 1, 'number': 10, 'pod': 100, 'marsh': 'НН-Р', 'loading_point': 7, 'unloading_point': 8, 'gruz': 9,
        'dataPOPL': at(3, 9), 'dataSDPL': at(1, 18), 'numberTN': 'Т_12/26_501', 'tonn': '40.500', 'fuel_consumption': '310.00', 'updated_at': at(1, 18)},
      {'id': 2, 'numberPL': 'НН-Р-121', 'driver': 2, 'number': 11, 'marsh': 'НН-Р', 'loading_point': 7, 'unloading_point': 8, 'gruz': 9,
        'dataPOPL': at(0, 9), 'updated_at': at(0, 9)},
    ]);
    final app = AppController.test(LocalDb.memory(), site.client, dir);
    app.api.credentials = const Credentials.token('test');
    app.me = {'id': 3, 'username': 'dispatcher', 'first_name': 'Диспетчер'};
    app.setOutputDir(dir.path);
    app.dispatcher = 'Софронов В.Д.';
    app.openAfterCreate = false;
    final route = RoutePreset(key: 'ngok', name: 'НГОК-Нежданка', prefix: 'НГОК-', ttnPrefix: 'Т_', marsh: 'НГОК-Нежданка',
        loadingPointId: 7, unloadingPointId: 8, cargoId: 9, distance: '120');
    app.saveRoute(route);
    app.saveRoute(RoutePreset(key: 'ykt', name: 'Якутск', prefix: 'ЯК-', color: 2));
    app.selectRoute('ngok');
    await tester.runAsync(() => app.refreshAll(fullRegistry: true));
    site.offline = true;

    Future<void> shot(String name) async {
      await tester.pumpAndSettle();
      if (out == null) return;
      final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(rootKey));
      await tester.runAsync(() async {
        final image = await boundary.toImage();
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        await Directory(out).create(recursive: true);
        await File('$out/$name.png').writeAsBytes(png!.buffer.asUint8List());
      });
    }

    await tester.pumpWidget(RepaintBoundary(key: rootKey, child: ChangeNotifierProvider.value(value: app, child: const PostApp())));
    await shot('01_putevoy');
    expect(find.text('НН-Р-122'), findsOneWidget); // следующий номер маршрута

    // Двойной щелчок по ПЛ в «Последних ПЛ» — он открыт на вкладке «Реестр ПЛ» в приёме, с приставкой ТТН маршрута.
    await tester.tap(find.text('НН-Р-121'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('НН-Р-121'));
    await tester.pumpAndSettle();
    final opened = tester.state<AcceptancePanelState>(find.byType(AcceptancePanel));
    expect(opened.entry?.numberPL, 'НН-Р-121');
    expect(find.text('Приставка маршрута «НГОК-Нежданка» — наберите только число'), findsOneWidget);
    expect(find.textContaining('Т_${DateTime.now().month.toString().padLeft(2, '0')}/'), findsWidgets); // Т_12/26_ в поле ТТН
    expect(find.text('Сезон'), findsWidgets); // фильтр реестра по сезону
    await tester.tap(find.text('Путевой лист').first);
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, 'ФИО или номер машины'), 'h144');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await shot('02_putevoy_voditel');
    expect(find.textContaining('ИП Иванов'), findsWidgets);

    // Груз на один ПЛ, не как в маршруте: код и номер ПЛ — по нему.
    await tester.ensureVisible(find.text('Данные рейса для бланка'));
    await tester.tap(find.text('Данные рейса для бланка'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('wb-cg-9')));
    await tester.tap(find.byKey(const ValueKey('wb-cg-9')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Сборный груз (С)').last);
    await tester.pumpAndSettle();
    await shot('02b_drugoy_gruz');
    expect(tester.widget<TextField>(find.widgetWithText(TextField, 'Номер ПЛ')).controller!.text, 'НН-С-1');
    expect(find.text('Как в маршруте'), findsOneWidget);
    await tester.tap(find.text('Как в маршруте'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.widgetWithText(TextField, 'Номер ПЛ')).controller!.text, 'НН-Р-122');
    await tester.ensureVisible(find.text('Данные рейса для бланка'));
    await tester.tap(find.text('Данные рейса для бланка'));
    await tester.pumpAndSettle();

    // Глобальный поиск в шапке: бортовой номер 15 → ТС А001АА14 на вкладке «ТС».
    await tester.tap(find.byKey(const ValueKey('global-search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '15');
    await tester.pumpAndSettle();
    await shot('02c_poisk');
    await tester.tap(find.text('А001АА14 (борт 15)').last);
    await tester.pumpAndSettle();
    expect(find.text('Бортовой номер'), findsOneWidget);
    await shot('02d_ts_iz_poiska');

    // «Пункты и грузы»: новый пункт погрузки.
    await tester.tap(find.text('Пункты и грузы').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Добавить: пункт погрузки'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('place-name')), 'Прогноз');
    await tester.enterText(find.byKey(const ValueKey('place-letter')), 'п');
    await shot('02e_punkt');
    await tester.tap(find.text('Сохранить').last);
    await tester.pumpAndSettle();
    expect(app.loadingPoints.values.where((r) => r.name == 'Прогноз').single.shortName, 'П');
    await tester.tap(find.text('Прогноз (П)').first);
    await shot('02f_punkty');

    await tester.tap(find.text('Реестр ПЛ'));
    await shot('03_reestr');
    expect(find.byKey(const ValueKey('registry-count')), findsOneWidget);

    // Отправка в город: «Выделить сданные» → «Отправить в город» → комментарий → строки другого цвета.
    await tester.tap(find.text('Выделить сданные'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отправить в город (1)'));
    await tester.pumpAndSettle();
    await shot('03b_v_gorod');
    await tester.enterText(find.widgetWithText(TextField, 'Комментарий'), 'пачка 5, с Петровым');
    await tester.tap(find.text('Отправить'));
    await tester.pumpAndSettle();
    expect(app.registry.firstWhere((e) => e.numberPL == 'НН-Р-120').sent, isTrue);
    expect(app.outbox.last.op, 'registry_send_city');
    await tester.tap(find.text('Отправлены'));
    await shot('03c_otpravleny');
    expect(find.text('НН-Р-120'), findsWidgets);

    // Фильтр по нескольким маршрутам с поиском.
    await tester.tap(find.byKey(const ValueKey('route-filter')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('route-search')), 'нн');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отметить найденные'));
    await shot('03d_marshruty');
    await tester.tap(find.text('Показать'));
    await tester.pumpAndSettle();
    expect(find.text('Маршруты: НН-Р'), findsOneWidget);
    await tester.tap(find.byTooltip('Все маршруты'));
    await tester.pumpAndSettle();
    expect(find.text('Маршруты: все'), findsOneWidget);
    await tester.tap(find.text('Все').first);
    await tester.pumpAndSettle();
    expect(find.text('НН-Р-121'), findsWidgets);
    final reg = tester.state<AcceptancePanelState>(find.byType(AcceptancePanel));
    reg.open(app.registry.firstWhere((e) => e.numberPL == 'НН-Р-121'));
    await shot('04_priem');

    final ctx = tester.element(find.byType(HomeShell));
    showRegistryCard(ctx, app.registry.first);
    await shot('05_kartochka');
    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Софронов В.Д.').first);
    await shot('05b_dispetcher');
    await tester.tap(find.text('Николаева С.С.').last);
    await tester.pumpAndSettle();
    expect(app.dispatcher, 'Николаева С.С.');

    await tester.tap(find.text('Водители'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Иванов Иван Иванович').first);
    await shot('06_voditeli');
    showDriverDialog(ctx, app.driverById[1]);
    await shot('07_voditel_pravka');
    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Подрядчики'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ИП Иванов').first);
    await shot('08_podryadchiki');
    showContractorDialog(ctx, null);
    await shot('09_podryadchik_novyy');
    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.text('ТС'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Н144НО14').first);
    await shot('10_ts');
    showCarDialog(ctx, app.carById[10]);
    await shot('11_ts_pravka');
    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Отчёт').first);
    await tester.pumpAndSettle();
    expect(find.text('Текст отчёта'), findsNothing); // отчёт появляется только по кнопке
    await tester.tap(find.byKey(const ValueKey('build-report')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await shot('12_otchet');
    expect(find.textContaining('Выдано путевых: '), findsOneWidget);
    // Время «до» вписали руками, «Вчера» и «По текущее время».
    await tester.tap(find.byKey(const ValueKey('report-to-time')));
    await tester.pumpAndSettle();
    await shot('12b_vremya');
    await tester.enterText(find.byType(TextField).at(find.byType(TextField).evaluate().length - 2), '00');
    await tester.enterText(find.byType(TextField).last, '00');
    await tester.tap(find.text('ОК'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('report-to-time')), matching: find.text('00:00')), findsOneWidget);
    expect(find.text('Текст отчёта'), findsNothing); // период сменился — отчёт нужно собрать заново
    await tester.tap(find.text('Вчера'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('build-report')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await shot('12c_vchera');
    expect(find.textContaining('За период:'), findsOneWidget);
    await tester.tap(find.text('Сегодня'));
    await tester.pumpAndSettle();

    // Месячные ПЛ: машинист заводится из формы, ПЛ — в отдельный реестр, на сайт не уходит.
    final queued = app.outboxCount;
    await tester.tap(find.text('Легковые и\nспецтехника').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Спецтехника').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(PickerField, 'ТС с портала'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'а001');
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('А001АА14').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Новый: машинист').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('person-name')), 'иванов пётр сергеевич');
    await tester.tap(find.byKey(const ValueKey('save-person')));
    await tester.pumpAndSettle();
    await shot('17_spectehnika');
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('create-local')));
      await Future<void>.delayed(const Duration(milliseconds: 600));
    });
    await shot('18_spec_reestr');
    expect(app.localWaybills.single.numberText, 'СТ-1');
    expect(File(app.localWaybills.single.file).existsSync(), isTrue);
    expect(app.outboxCount, queued);
    await tester.tap(find.text('Легковой').first);
    await shot('19_legkovoy');
    await tester.tap(find.text('Водители и\nмашинисты').first);
    await shot('20_lyudi');
    expect(find.text('Иванов Пётр Сергеевич'), findsWidgets);

    await tester.tap(find.text('Настройки'));
    await shot('13_nastroyki');
    showRouteDialog(ctx, app.currentRoute.copy());
    await shot('14_marshrut');
    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sync-season')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('sync-season')));
    await shot('13b_sezon');

    // Маршрут поправили в «Настройках» — «Путевой лист» берёт новые данные сразу, без переключения маршрута.
    app.saveRoute(app.currentRoute.copy()..validityDays = 3);
    await tester.tap(find.text('Путевой лист').first);
    await tester.pumpAndSettle();
    final from = parseUserDate(tester.widget<TextField>(find.widgetWithText(TextField, 'Срок действия с')).controller!.text)!;
    expect(tester.widget<TextField>(find.widgetWithText(TextField, 'по')).controller!.text, date(from.add(const Duration(days: 3))));
    await tester.tap(find.text('Настройки').first);
    await tester.pumpAndSettle();

    // Карточка ПЛ: расстояние, тонны и ТТН правятся кнопками.
    showRegistryCard(ctx, app.registry.firstWhere((e) => e.numberPL == 'НН-Р-120'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('edit-distance')));
    await tester.tap(find.byKey(const ValueKey('edit-distance')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('ask-value')), '135,5');
    await tester.tap(find.text('Сохранить').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edit-ttn')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('ask-value')), '777');
    await tester.tap(find.text('Сохранить').last);
    await tester.pumpAndSettle();
    await shot('05c_kartochka_pravka');
    final e120 = app.registry.firstWhere((e) => e.numberPL == 'НН-Р-120');
    expect(e120.distance, 135.5);
    expect(e120.numberTN, endsWith('_777'));
    expect(find.text('135,5 км'), findsOneWidget);
    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();

    // Без связи: ПЛ ждёт в очереди.
    app.accept(app.registry.firstWhere((e) => e.numberPL == 'НН-Р-121'), Acceptance(numberTN: 'Т_12/26_502', tonn: '39'));
    await tester.runAsync(() => app.syncNow());
    showQueueDialog(ctx);
    await shot('15_ochered');
    expect(find.textContaining('Приём ПЛ НН-Р-121'), findsOneWidget);
    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();

    // Обновление качается в фоне: окно сворачивается, в шапке — проценты.
    app.update = UpdateInfo(
        version: '1.0.3', file: 'post-agroup-setup-1.0.3.exe', size: 12 * 1024 * 1024, sha256: '0' * 64,
        minVersion: '1.0.0', notes: 'Удаление ПЛ, фильтр маршрутов, докачка обновления', publishedAt: '',
        url: Uri.parse('https://agroup14.ru/downloads/post/post-agroup-setup-1.0.3.exe'));
    app.updateProgress = 0.45;
    app.updateGot = (12 * 1024 * 1024 * 0.45).round();
    app.updateError = 'Связь прервалась на 45% — загрузка продолжится сама';
    app.notifyListeners();
    showUpdateDialog(ctx);
    await shot('16_obnovlenie');
    expect(find.text('Обновление 1.0.3: 45%'), findsOneWidget);
    expect(find.text('Свернуть'), findsOneWidget);
    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();
    app.update = null;
    app.updateError = null;
    app.notifyListeners();
  });
}

String apiDateTimeLocal(DateTime day, int hour) =>
    '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}T${hour.toString().padLeft(2, '0')}:00:00';
