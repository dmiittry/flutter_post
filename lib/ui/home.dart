import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/controller.dart';
import '../core/format.dart';
import '../core/models.dart';
import 'contractors_page.dart';
import 'dispatcher_dialog.dart';
import 'drivers_page.dart';
import 'monthly_page.dart';
import 'people_page.dart';
import 'places_page.dart';
import 'queue_dialog.dart';
import 'registry_page.dart';
import 'report_page.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'update.dart';
import 'waybill_page.dart';
import 'widgets.dart';

/// Главное окно: вкладки слева, сверху — связь с сайтом, очередь и обновление.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _Tab {
  const _Tab(this.title, this.icon, this.page);
  final String title;
  final IconData icon;
  final Widget page;
}

class _HomeShellState extends State<HomeShell> {
  int index = 0;
  late final AppController app = context.read<AppController>();

  static const tabs = [
    _Tab('Путевой лист', Icons.note_add_outlined, WaybillPage()),
    _Tab('Реестр ПЛ', Icons.table_rows_outlined, RegistryPage()),
    _Tab('Легковые и\nспецтехника', Icons.directions_car_outlined, MonthlyPage()),
    _Tab('Водители и\nмашинисты', Icons.groups_outlined, PeoplePage()),
    _Tab('Водители', Icons.badge_outlined, DriversPage()),
    _Tab('Подрядчики', Icons.business_outlined, ContractorsPage()),
    _Tab('ТС', Icons.local_shipping_outlined, CarsPage()),
    _Tab('Пункты и грузы', Icons.place_outlined, PlacesPage()),
    _Tab('Отчёт', Icons.summarize_outlined, ReportPage()),
    _Tab('Настройки', Icons.settings_outlined, SettingsPage()),
  ];

  @override
  void initState() {
    super.initState();
    app.notices.addListener(_notice);
    app.openInRegistry.addListener(_openInRegistry);
    app.openRef.addListener(_openRef);
  }

  @override
  void dispose() {
    app.notices.removeListener(_notice);
    app.openInRegistry.removeListener(_openInRegistry);
    app.openRef.removeListener(_openRef);
    super.dispose();
  }

  /// ПЛ из «Последних ПЛ» — на вкладку «Реестр ПЛ», в приём (там правка ТТН, дней, тонн и карточка ПЛ).
  void _openInRegistry() {
    final e = app.openInRegistry.value;
    if (e == null || !mounted) return;
    app.openInRegistry.value = null;
    final i = tabs.indexWhere((t) => t.page is RegistryPage);
    setState(() => index = i);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AcceptancePanel.globalKey.currentState?.open(e);
    });
  }

  /// Глобальный поиск выбрал водителя, ТС или подрядчика — открыть его вкладку (запись выберет сама вкладка).
  void _openRef() {
    final v = app.openRef.value;
    if (v == null || !mounted) return;
    final i = tabs.indexWhere((t) => switch (v.$1) {
          RefKind.drivers => t.page is DriversPage,
          RefKind.cars => t.page is CarsPage,
          RefKind.contractors => t.page is ContractorsPage,
          _ => t.page is PlacesPage,
        });
    if (i >= 0) setState(() => index = i);
    WidgetsBinding.instance.addPostFrameCallback((_) => app.openRef.value = null);
  }

  /// Вкладка открыта — курсор сразу в главное поле (работа без мыши).
  void _select(int i) {
    setState(() => index = i);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final page = tabs[i].page;
      if (page is WaybillPage) WaybillPage.searchFocus.requestFocus();
      if (page is RegistryPage) AcceptancePanel.globalKey.currentState?.focusFirst();
    });
  }

  void _notice() {
    final n = app.notices.value;
    if (n == null || !mounted) return;
    toast(context, n);
    app.notices.value = null;
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    return Scaffold(
      body: Row(children: [
        NavigationRail(
          backgroundColor: C.surface,
          selectedIndex: index,
          labelType: NavigationRailLabelType.all,
          scrollable: true, // вкладок десять: на низком экране они прокручиваются
          indicatorColor: C.goldSoft,
          minWidth: 92,
          leading: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: C.graphite, borderRadius: BorderRadius.circular(12)),
              child: const Icon(Icons.assignment_outlined, color: C.gold),
            ),
          ),
          destinations: [
            for (final t in tabs)
              NavigationRailDestination(icon: Icon(t.icon), label: Text(t.title, textAlign: TextAlign.center)),
          ],
          onDestinationSelected: _select,
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: Column(children: [
            _TopBar(title: tabs[index].title.replaceAll('\n', ' ')),
            if (app.needLogin)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: Banner2(
                  'Сайт не принял пароль: ${app.syncError ?? ''} Записи сохраняются и ждут в очереди.',
                  color: C.bad,
                  bg: C.badSoft,
                  icon: Icons.lock_outline,
                  action: TextButton(onPressed: app.logout, child: const Text('Войти снова')),
                ),
              ),
            if (app.loading)
              const LinearProgressIndicator(minHeight: 2)
            else
              const SizedBox(height: 2),
            // Скрытые вкладки живут (поиск, набранное), но не перерисовываются при каждом изменении данных:
            // перерисуются, когда их откроют. Иначе каждые 10 секунд пересчитывались все семь вкладок.
            Expanded(
              child: IndexedStack(index: index, children: [
                for (var i = 0; i < tabs.length; i++)
                  InheritedProvider<AppController>.value(
                    value: app,
                    updateShouldNotify: (_, _) => i == index,
                    child: tabs[i].page,
                  ),
              ]),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.title});
  final String title;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    return ValueListenableBuilder<int>(valueListenable: app.status, builder: (context, _, _) => _bar(context, app));
  }

  Widget _bar(BuildContext context, AppController app) {
    final queued = app.outboxCount;
    final errors = app.outboxErrors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
      child: Row(children: [
        Text(title, maxLines: 1, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
        const SizedBox(width: 16),
        const GlobalSearch(),
        const SizedBox(width: 10),
        // Строка связи сжимается (текст с многоточием, полный — во всплывающей подсказке), чтобы шапка
        // помещалась и на узком окне.
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: Tooltip(
              message: app.loading ? (app.loadingText ?? '') : (app.online ? 'На связи с сайтом' : (app.syncError ?? 'Нет связи')),
              child: app.loading && app.loadingText != null
                  ? Pill(app.loadingText!, color: C.info, bg: C.infoSoft, icon: Icons.sync)
                  : app.online
                      ? Pill('На связи${app.syncedAt == null ? '' : ' · ${time(app.syncedAt)}'}',
                          color: C.ok, bg: C.okSoft, icon: Icons.cloud_done_outlined)
                      : Pill(app.syncError ?? 'Нет связи', color: C.warn, bg: C.warnSoft, icon: Icons.cloud_off_outlined),
            ),
          ),
        ),
        const SizedBox(width: 10),
        OutlinedButton.icon(
          style: errors > 0 ? OutlinedButton.styleFrom(foregroundColor: C.bad, side: const BorderSide(color: C.bad)) : null,
          onPressed: () => showQueueDialog(context),
          icon: Icon(errors > 0 ? Icons.error_outline : Icons.outbox_outlined),
          label: Text(queued == 0 ? 'Очередь' : 'Очередь: $queued'),
        ),
        const SizedBox(width: 8),
        IconButton(
          tooltip: 'Обновить справочники и реестр (${app.syncSeasonName})',
          onPressed: app.loading
              ? null
              : () async {
                  try {
                    await app.refreshAll();
                    if (context.mounted) toast(context, 'Справочники и реестр обновлены.');
                  } catch (e) {
                    if (context.mounted) toast(context, errorText(e), error: true);
                  }
                },
          icon: const Icon(Icons.refresh),
        ),
        const UpdateButton(),
        const SizedBox(width: 12),
        Tooltip(
          message: 'Сменить диспетчера (вход на сайт: ${app.userName})',
          child: OutlinedButton.icon(
            style: app.dispatcher.isEmpty
                ? OutlinedButton.styleFrom(foregroundColor: C.warn, side: const BorderSide(color: C.warn), backgroundColor: C.warnSoft)
                : null,
            onPressed: () => showDispatcherDialog(context),
            icon: const Icon(Icons.headset_mic_outlined, size: 20),
            label: Text(app.dispatcher.isEmpty ? 'Укажите диспетчера' : app.dispatcher),
          ),
        ),
      ]),
    );
  }
}

/// Глобальный поиск в шапке: ТС (госномер, прицеп, бортовой №), водители (ФИО, ВУ, телефон, номер ТС),
/// подрядчики (название, ИНН). Выбрали — открывается вкладка с этой записью.
class GlobalSearch extends StatelessWidget {
  const GlobalSearch({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppController>();
    return SearchAnchor(
      viewHintText: 'ТС, бортовой №, водитель, подрядчик',
      viewConstraints: const BoxConstraints(minWidth: 540, maxWidth: 560, minHeight: 120, maxHeight: 560),
      viewShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      viewSide: const BorderSide(color: C.line),
      viewBackgroundColor: C.surface,
      viewElevation: 0,
      isFullScreen: false,
      builder: (context, controller) => SizedBox(
        width: 250,
        child: OutlinedButton.icon(
          key: const ValueKey('global-search'),
          style: OutlinedButton.styleFrom(alignment: Alignment.centerLeft, foregroundColor: C.muted),
          onPressed: controller.openView,
          icon: const Icon(Icons.search, size: 20),
          label: const Text('Поиск: ТС, водитель, подрядчик', overflow: TextOverflow.ellipsis),
        ),
      ),
      suggestionsBuilder: (context, controller) {
        final q = controller.text.trim();
        if (q.length < 2) {
          return const [ListTile(title: Text('Наберите хотя бы 2 символа', style: TextStyle(color: C.muted)))];
        }
        Widget head(String t) => Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(t, style: const TextStyle(fontWeight: FontWeight.w800, color: C.goldText)),
            );
        Widget tile(IconData icon, String title, String sub, RefKind kind, int id) => ListTile(
              dense: true,
              leading: Icon(icon),
              title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: sub.isEmpty ? null : Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () {
                controller.closeView(null);
                controller.clear();
                app.openRef.value = (kind, id);
              },
            );
        final cars = app.searchCars(q, limit: 8);
        final drivers = app.searchDrivers(q, limit: 8, includeRejected: true);
        final contractors = app.searchContractors(q, limit: 8);
        if (cars.isEmpty && drivers.isEmpty && contractors.isEmpty) {
          return const [ListTile(title: Text('Ничего не найдено', style: TextStyle(color: C.muted)))];
        }
        return [
          if (cars.isNotEmpty) head('ТС'),
          for (final c in cars)
            tile(Icons.local_shipping_outlined, c.title,
                [app.carMarka(c.id), app.contractorOfCar(c)?.title ?? ''].where((s) => s.isNotEmpty).join(' · '), RefKind.cars, c.id),
          if (drivers.isNotEmpty) head('Водители'),
          for (final d in drivers)
            tile(Icons.badge_outlined, titleCase(d.fullName),
                [d.carIds.map(app.carNumber).join(', '), app.contractorOfDriver(d)?.title ?? ''].where((s) => s.isNotEmpty).join(' · '),
                RefKind.drivers, d.id),
          if (contractors.isNotEmpty) head('Подрядчики'),
          for (final c in contractors)
            tile(Icons.business_outlined, c.title, c.inn.isEmpty ? '' : 'ИНН ${c.inn}', RefKind.contractors, c.id),
        ];
      },
    );
  }
}
