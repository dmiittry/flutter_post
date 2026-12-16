import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/controller.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/platform.dart';
import '../core/waybill.dart';
import 'dispatcher_dialog.dart';
import 'theme.dart';
import 'update.dart';
import 'waybill_page.dart';
import 'widgets.dart';

/// Настройки: маршруты, бланк, сайт, обновления, масштаб.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    return ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 24), children: [
      Panel(
        title: 'Маршруты',
        trailing: FilledButton.icon(
          onPressed: () => showRouteDialog(context, app.newRoute(), isNew: true),
          icon: const Icon(Icons.add),
          label: const Text('Маршрут'),
        ),
        child: Column(children: [
          const Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Маршрут — это кнопка на вкладке «Путевой лист»: откуда, куда, груз, заказчик, сезон, приставка ТТН. '
              'Пункты, грузы, организации и заказчики берутся из справочников сайта. '
              'Маршрут в реестре и приставка номера ПЛ составляются сами из букв погрузки, разгрузки и груза (ПТ-Р → ПЛ ПТ-Р-1), '
              'номера идут по порядку отдельно в каждом сезоне.',
              style: TextStyle(color: C.muted),
            ),
          ),
          const SizedBox(height: 8),
          for (final r in app.routes)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(backgroundColor: routeColors[r.color % routeColors.length], radius: 8),
              title: Text(r.name, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text([
                if (r.prefix.isNotEmpty) 'ПЛ ${r.prefix}${app.nextNumber(r)}' else 'ПЛ № ${app.nextNumber(r)}',
                [app.routeLoading(r), app.routeUnloading(r)].where((s) => s.isNotEmpty).join(' → '),
                app.routeCargo(r),
                if (r.distance.isNotEmpty) '${r.distance} км',
              ].where((s) => s.isNotEmpty).join(' · ')),
              trailing: Wrap(children: [
                IconButton(tooltip: 'Изменить', icon: const Icon(Icons.edit_outlined), onPressed: () => showRouteDialog(context, r.copy())),
                if (app.routes.length > 1)
                  IconButton(
                    tooltip: 'Удалить',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () async {
                      if (await confirm(context, 'Удалить маршрут «${r.name}»?', 'ПЛ в реестре не изменятся.', danger: true, ok: 'Удалить')) {
                        app.deleteRoute(r.key);
                      }
                    },
                  ),
              ]),
            ),
        ]),
      ),
      const SizedBox(height: 14),
      const _BlankSettings(),
      const SizedBox(height: 14),
      Panel(
        title: 'Сайт',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          InfoRow('Адрес', app.serverUrl),
          InfoRow('Пользователь', '${app.userName} (${app.me?['username'] ?? ''})'),
          InfoRow('Последний обмен', dateTime(app.syncedAt)),
          InfoRow('Копия на ПК',
              'ПЛ: ${app.registry.length} (${app.syncSeasonName}), водителей: ${app.drivers.length}, ТС: ${app.cars.length}, подрядчиков: ${app.contractors.length}'),
          const SizedBox(height: 12),
          const _SeasonSync(),
          const SizedBox(height: 12),
          Wrap(spacing: 10, runSpacing: 10, children: [
            OutlinedButton.icon(
              icon: const Icon(Icons.folder_open_outlined),
              label: const Text('Журнал программы'),
              onPressed: () => openFolder(app.log.dir.path).catchError((_) {}),
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.logout),
              label: const Text('Выйти'),
              onPressed: () async {
                final n = app.outboxCount;
                if (await confirm(context, 'Выйти?',
                    n == 0 ? 'Для работы снова понадобится логин и пароль.' : 'В очереди $n неотправленных записей — они сохранятся и уйдут после входа.')) {
                  app.logout();
                }
              },
            ),
          ]),
        ]),
      ),
      const SizedBox(height: 14),
      Panel(
        title: 'Программа',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          InfoRow('Версия', appVersion),
          InfoRow('Обновления', app.updateChecking
              ? 'проверка…'
              : app.update != null
                  ? 'доступна версия ${app.update!.version}'
                  : (app.updateError ?? (app.updateCheckedAt == null ? 'ещё не проверялись' : 'установлена последняя (${dateTime(app.updateCheckedAt)})'))),
          InfoRow('Адрес обновлений', app.updateUrl),
          const SizedBox(height: 8),
          Wrap(spacing: 10, children: [
            OutlinedButton.icon(
              onPressed: app.updateChecking ? null : () async {
                await app.checkUpdate();
                if (context.mounted && app.update != null) await showUpdateDialog(context);
              },
              icon: const Icon(Icons.system_update_alt),
              label: const Text('Проверить обновления'),
            ),
          ]),
          const SizedBox(height: 14),
          Row(children: [
            const Text('Размер текста'),
            Expanded(
              child: Slider(
                value: app.uiScale,
                min: 0.8,
                max: 1.6,
                divisions: 8,
                label: '${(app.uiScale * 100).round()}%',
                onChanged: app.setUiScale,
              ),
            ),
            Text('${(app.uiScale * 100).round()}%'),
          ]),
        ]),
      ),
    ]);
  }
}

class _BlankSettings extends StatefulWidget {
  const _BlankSettings();

  @override
  State<_BlankSettings> createState() => _BlankSettingsState();
}

class _BlankSettingsState extends State<_BlankSettings> {
  late final AppController app = context.read<AppController>();
  late final template = TextEditingController(text: app.templatePath ?? '');
  final output = TextEditingController();

  @override
  void initState() {
    super.initState();
    app.outputDir().then((v) {
      if (mounted) output.text = v;
    });
  }

  @override
  void dispose() {
    template.dispose();
    output.dispose();
    super.dispose();
  }

  Future<void> _checkTemplate() async {
    try {
      app.setTemplatePath(template.text);
      final bytes = await app.templateBytes();
      final found = templatePlaceholders(bytes);
      const need = {'number_pl', 'driver_name', 'number_car', 'date_from'};
      final missing = need.difference(found);
      if (mounted) {
        toast(context, missing.isEmpty ? 'Шаблон подходит: меток ${found.length}.' : 'В шаблоне нет меток: ${missing.map((m) => '{$m}').join(', ')}',
            error: missing.isNotEmpty);
      }
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    return Panel(
      title: 'Бланк путевого листа',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PickerField(
          label: 'Диспетчер на смене (в ПЛ и на бланке)',
          value: app.dispatcher,
          icon: Icons.headset_mic_outlined,
          onTap: () => showDispatcherDialog(context),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: TextField(
              controller: output,
              decoration: const InputDecoration(labelText: 'Папка для путевых листов'),
              onSubmitted: (v) {
                app.setOutputDir(v);
                toast(context, 'Папка сохранена.');
              },
            ),
          ),
          const SizedBox(width: 8),
          IconButton(tooltip: 'Сохранить', icon: const Icon(Icons.check), onPressed: () {
            app.setOutputDir(output.text);
            toast(context, 'Папка сохранена.');
          }),
          IconButton(tooltip: 'Открыть папку', icon: const Icon(Icons.folder_open_outlined), onPressed: () => openOutput(context)),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: TextField(
              controller: template,
              decoration: const InputDecoration(
                labelText: 'Свой шаблон .xlsx (пусто — встроенный)',
                helperText: 'Метки: {number_pl} {date_from} {date_to} {organization} {customer} {driver_name} {snils} …',
              ),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(onPressed: _checkTemplate, child: const Text('Проверить')),
        ]),
        if (template.text.trim().isNotEmpty && !File(template.text.trim()).existsSync())
          const Padding(padding: EdgeInsets.only(top: 6), child: Text('Файл не найден', style: TextStyle(color: C.bad))),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: app.openAfterCreate,
          onChanged: (v) => app.openAfterCreate = v,
          title: const Text('Открывать бланк в Excel после создания'),
        ),
      ]),
    );
  }
}

/// Редактор маршрута.
Future<void> showRouteDialog(BuildContext context, RoutePreset r, {bool isNew = false}) =>
    showDialog<void>(context: context, builder: (_) => _RouteDialog(r, isNew: isNew));

class _RouteDialog extends StatefulWidget {
  const _RouteDialog(this.r, {required this.isNew});
  final RoutePreset r;
  final bool isNew;

  @override
  State<_RouteDialog> createState() => _RouteDialogState();
}

class _RouteDialogState extends State<_RouteDialog> {
  late final r = widget.r;
  late final name = TextEditingController(text: r.name);
  late final prefix = TextEditingController(text: r.prefix);
  late final ttnPrefix = TextEditingController(text: r.ttnPrefix);
  late final marsh = TextEditingController(text: r.marsh);
  late final distance = TextEditingController(text: r.distance);
  late final days = TextEditingController(text: '${r.validityDays}');

  /// Пункты и груз выбраны — маршрут в реестре и приставка ПЛ составляются сами (как на сайте).
  void _syncCode() {
    final app = context.read<AppController>();
    app.applyRouteCode(r);
    if (app.routeCode(r).isNotEmpty) {
      marsh.text = r.marsh;
      prefix.text = r.prefix;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(_syncCode);
    });
  }

  void _save() {
    final app = context.read<AppController>();
    r
      ..name = name.text.trim().isEmpty ? 'Маршрут' : name.text.trim()
      ..prefix = prefix.text.trimLeft()
      ..ttnPrefix = ttnPrefix.text.trimLeft()
      ..marsh = marsh.text.trim()
      ..distance = distance.text.trim()
      ..validityDays = int.tryParse(days.text.trim())?.clamp(1, 60) ?? 10;
    app.saveRoute(r);
    if (widget.isNew) app.selectRoute(r.key);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final auto = app.routeCode(r).isNotEmpty;
    final season = app.seasons[app.routeSeasonId(r)]?.name;
    final next = app.nextNumber(r.copy()..prefix = prefix.text.trimLeft());
    Widget row(List<Widget> children) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(children: [
            for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(width: 10), Expanded(child: children[i])],
          ]),
        );
    return AlertDialog(
      title: Text(widget.isNew ? 'Новый маршрут' : 'Маршрут'),
      content: SizedBox(
        width: 680,
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            row([
              TextField(controller: name, autofocus: true, decoration: const InputDecoration(labelText: 'Название кнопки', hintText: 'НГОК-Нежданка')),
              TextField(
                controller: marsh,
                readOnly: auto,
                decoration: InputDecoration(
                  labelText: 'Маршрут в реестре',
                  hintText: 'ПТ-Р',
                  helperText: auto ? 'Сам: буквы погрузки и разгрузки, «-», буква груза' : 'Выберите пункты и груз — составится сам',
                ),
              ),
            ]),
            row([
              TextField(
                controller: prefix,
                readOnly: auto,
                decoration: InputDecoration(
                  labelText: 'Приставка номера ПЛ',
                  hintText: 'ПТ-Р-',
                  helperText: 'Следующий: ${prefix.text}$next${season == null ? '' : ' (сезон «$season»)'}',
                ),
                onChanged: (_) => setState(() {}),
              ),
              TextField(controller: ttnPrefix, decoration: const InputDecoration(labelText: 'Приставка ТТН', hintText: 'Т_')),
            ]),
            row([
              RefDropdown(label: 'Пункт погрузки', text: _withLetter, items: app.loadingPoints, value: r.loadingPointId, onChanged: (v) => setState(() {
                    r.loadingPointId = v;
                    _syncCode();
                  })),
              RefDropdown(label: 'Пункт разгрузки', text: _withLetter, items: app.unloadingPoints, value: r.unloadingPointId, onChanged: (v) => setState(() {
                    r.unloadingPointId = v;
                    _syncCode();
                  })),
            ]),
            row([
              RefDropdown(label: 'Груз', text: _withLetter, items: app.cargo, value: r.cargoId, onChanged: (v) => setState(() {
                    r.cargoId = v;
                    _syncCode();
                  })),
              TextField(controller: distance, inputFormatters: [decimalFormatter], decoration: const InputDecoration(labelText: 'Расстояние, км')),
            ]),
            row([
              RefDropdown(label: 'Организация (для бланка)', items: app.organizations, value: r.organizationId, onChanged: (v) => setState(() => r.organizationId = v)),
              RefDropdown(label: 'Заказчик', items: app.customers, value: r.customerId, onChanged: (v) => setState(() => r.customerId = v)),
            ]),
            row([
              DropdownButtonFormField<int?>(
                initialValue: app.seasons.containsKey(r.seasonId) ? r.seasonId : null,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Сезон'),
                items: [
                  DropdownMenuItem<int?>(value: null, child: Text('Текущий по датам (${app.seasons[app.currentSeasonId()]?.name ?? 'нет'})')),
                  for (final s in app.seasons.values) DropdownMenuItem<int?>(value: s.id, child: Text(s.name)),
                ],
                onChanged: (v) => setState(() => r.seasonId = v),
              ),
              TextField(controller: days, decoration: const InputDecoration(labelText: 'Срок действия ПЛ, дней')),
            ]),
            const Text('Цвет кнопки', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, children: [
              for (var i = 0; i < routeColors.length; i++)
                ChoiceChip(
                  label: const SizedBox(width: 14),
                  selected: r.color == i,
                  selectedColor: routeColors[i],
                  backgroundColor: routeColors[i].withValues(alpha: 0.35),
                  onSelected: (_) => setState(() => r.color = i),
                ),
            ]),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Отмена')),
        FilledButton(onPressed: _save, child: const Text('Сохранить')),
      ],
    );
  }
}

/// «Тополиная (Т)» — буква с сайта, из которой складывается маршрут.
String _withLetter(Ref r) => r.shortName.isEmpty ? r.name : '${r.name} (${r.shortName})';

/// «Сезон реестра»: какие ПЛ держит этот ПК. Выбрали сезон и нажали «Синхронизировать сезон» — реестр
/// загружается заново только по нему; дальше и обмен каждые 10 секунд, и кнопка обновления в шапке берут только его.
class _SeasonSync extends StatefulWidget {
  const _SeasonSync();

  @override
  State<_SeasonSync> createState() => _SeasonSyncState();
}

class _SeasonSyncState extends State<_SeasonSync> {
  /// Выбранный в списке сезон (ещё не применён). -1 — не трогали: показываем текущую настройку.
  int? picked = -1;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final value = picked == -1 ? app.syncSeasonId : picked;
    final list = app.seasons.values.toList()..sort((a, b) => b.id.compareTo(a.id));
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        width: 380,
        child: DropdownButtonFormField<int?>(
          key: ValueKey('sync-season-${app.syncSeasonId}-${list.length}'),
          initialValue: list.any((s) => s.id == value) ? value : null,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Сезон реестра на этом ПК',
            helperText: 'На ПК хранятся и обновляются ПЛ только этого сезона: меньше данных, быстрее обмен',
            helperMaxLines: 2,
          ),
          items: [
            const DropdownMenuItem<int?>(value: null, child: Text('Все сезоны')),
            for (final s in list) DropdownMenuItem<int?>(value: s.id, child: Text('${s.name}${s.active ? '' : ' (закрыт)'}')),
          ],
          onChanged: (v) => setState(() => picked = v),
        ),
      ),
      const SizedBox(width: 12),
      Padding(
        padding: const EdgeInsets.only(top: 6),
        child: FilledButton.icon(
          key: const ValueKey('sync-season'),
          icon: const Icon(Icons.sync),
          label: const Text('Синхронизировать сезон'),
          onPressed: app.loading
              ? null
              : () async {
                  try {
                    await app.setSyncSeason(value);
                    if (mounted) setState(() => picked = -1);
                    if (context.mounted) toast(context, 'Реестр загружен: ${app.registry.length} ПЛ (${app.syncSeasonName}).');
                  } catch (e) {
                    if (context.mounted) toast(context, errorText(e), error: true);
                  }
                },
        ),
      ),
    ]);
  }
}
