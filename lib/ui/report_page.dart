import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/controller.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/platform.dart';
import '../core/report.dart';
import 'theme.dart';
import 'widgets.dart';

/// Отчёт по руде: два направления, показатели за период, на линии и с начала сезона. По умолчанию — с начала
/// сегодняшнего дня по текущую минуту; «от» и «до» можно поменять: вчера, неделя, любые часы.
class ReportPage extends StatefulWidget {
  const ReportPage({super.key});

  @override
  State<ReportPage> createState() => _ReportPageState();
}

class _ReportPageState extends State<ReportPage> {
  /// Период: null в «от» — начало сегодняшнего дня, null в «до» — текущая минута (программа бывает открыта сутками).
  DateTime? from, to;

  static DateTime get _today {
    final t = DateTime.now();
    return DateTime(t.year, t.month, t.day);
  }

  DateTime get _from => from ?? _today;

  void _period(DateTime? a, DateTime? b) => setState(() {
        from = a;
        to = b;
        report = null;
      });

  Future<void> _pickDate(bool start) async {
    final now = DateTime.now();
    final d = await showDatePicker(
        context: context, initialDate: start ? _from : (to ?? now), firstDate: DateTime(2020), lastDate: now);
    if (d == null || !mounted) return;
    if (start) {
      _period(DateTime(d.year, d.month, d.day), to);
    } else {
      // Прошедший день — до его конца, сегодняшний — по текущую минуту.
      _period(from ?? _today, d.isBefore(_today) ? DateTime(d.year, d.month, d.day, 23, 59, 59) : null);
    }
  }

  Future<void> _pickTime(bool start) async {
    final v = start ? _from : (to ?? DateTime.now());
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(v),
      initialEntryMode: TimePickerEntryMode.input,
      builder: (context, child) =>
          MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (t == null || !mounted) return;
    if (start) {
      _period(DateTime(v.year, v.month, v.day, t.hour, t.minute), to);
    } else {
      final end = DateTime(v.year, v.month, v.day, t.hour, t.minute, 59); // минута входит целиком
      _period(from ?? _today, end.isAfter(DateTime.now()) ? null : end);
    }
  }
  final temperature = TextEditingController();

  /// Выбранный сезон; -1 — не трогали (текущий).
  int? season = -1;
  OreReport? report;
  bool busy = false;

  /// С сайтом перед отчётом связаться не удалось: данные — на это время.
  DateTime? staleSince;
  bool stale = false;

  @override
  void dispose() {
    temperature.dispose();
    super.dispose();
  }

  Future<void> _build(AppController app) async {
    if (_from.isAfter(to ?? DateTime.now())) {
      return toast(context, 'Начало периода позже конца — поменяйте «от» и «до».', error: true);
    }
    setState(() => busy = true);
    // Сначала забрать свежие ПЛ с сайта: на других постах могли сдать путёвки минуту назад.
    await app.syncNow().timeout(const Duration(seconds: 20), onTimeout: () {});
    if (!mounted) return;
    setState(() {
      busy = false;
      stale = !app.online;
      staleSince = app.syncedAt;
      report = app.oreReport(from: _from, to: to, seasonId: season == -1 ? app.reportSeasonId : season);
    });
  }

  Future<void> _saveCsv(AppController app, OreReport r) async {
    final b = StringBuffer('\uFEFF');
    String line(List<String> cells) => '${cells.map((c) => '"${c.replaceAll('"', '""')}"').join(';')}\r\n';
    b.write(line(['Направление', '№ ПЛ', 'Выдан', 'Водитель', 'Подрядчик', 'Марка', 'Номер ТС']));
    for (final d in r.directions) {
      for (final e in d.onLine) {
        b.write(line([d.direction.title, e.numberPL, dateTime(e.issuedAt), titleCase(app.driverName(e.driverId)),
          app.contractorName(e.contractorId), app.carMarka(e.carId), app.carNumber(e.carId)]));
      }
    }
    try {
      final dir = Directory(await app.outputDir());
      await dir.create(recursive: true);
      final f = File('${dir.path}${Platform.pathSeparator}На линии ${date(r.to)} ${time(r.to).replaceAll(':', '-')}.csv');
      await f.writeAsString(b.toString(), encoding: utf8, flush: true);
      await openFile(f.path);
      if (mounted) toast(context, 'Сохранено: ${f.path}');
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final r = report;
    final text = r == null ? '' : oreReportText(r, temperature: temperature.text, dispatcher: app.dispatcher);
    final seasonId = season == -1 ? app.reportSeasonId : season;
    final seasons = app.seasons.values.toList()..sort((a, b) => b.id.compareTo(a.id));
    final wrongCopy = app.syncSeasonId != null && app.syncSeasonId != seasonId;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Panel(
                title: 'Отчёт',
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const Text('Период отчёта', style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  _MomentRow(
                      label: 'От', value: _from, onDate: () => _pickDate(true), onTime: () => _pickTime(true), keyName: 'report-from'),
                  const SizedBox(height: 8),
                  _MomentRow(
                    label: 'До',
                    value: to ?? DateTime.now(),
                    onDate: () => _pickDate(false),
                    onTime: () => _pickTime(false),
                    keyName: 'report-to',
                    trailing: IconButton(
                      key: const ValueKey('report-now'),
                      tooltip: 'По текущее время',
                      icon: const Icon(Icons.update),
                      onPressed: () => _period(from, null),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    ActionChip(label: const Text('Сегодня'), onPressed: () => _period(null, null)),
                    ActionChip(
                        label: const Text('Вчера'),
                        onPressed: () => _period(
                            DateTime(_today.year, _today.month, _today.day - 1), _today.subtract(const Duration(seconds: 1)))),
                    ActionChip(
                        label: const Text('7 дней'),
                        onPressed: () => _period(DateTime(_today.year, _today.month, _today.day - 6), null)),
                  ]),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int?>(
                    key: ValueKey('report-season-$seasonId-${seasons.length}'),
                    initialValue: seasons.any((s) => s.id == seasonId) ? seasonId : null,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Сезон'),
                    items: [
                      const DropdownMenuItem<int?>(value: null, child: Text('Все сезоны')),
                      for (final s in seasons) DropdownMenuItem<int?>(value: s.id, child: Text(s.name)),
                    ],
                    onChanged: (v) => setState(() {
                      season = v;
                      report = null;
                    }),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: temperature,
                    decoration: const InputDecoration(labelText: 'Температура, °C (необязательно)'),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    key: const ValueKey('build-report'),
                    onPressed: busy ? null : () => _build(app),
                    icon: const Icon(Icons.summarize_outlined),
                    label: Text(busy ? 'Формируется…' : 'Формировать отчёт'),
                  ),
                ]),
              ),
              if (wrongCopy) ...[
                const SizedBox(height: 12),
                Banner2('На этом ПК загружен только «${app.syncSeasonName}», отчёт по другому сезону будет неполным.'),
              ],
              if (r != null) ...[
                const SizedBox(height: 14),
                if (stale) ...[
                  Banner2('Нет связи с сайтом: в отчёте данные на ${staleSince == null ? 'последний обмен' : dateTime(staleSince)}.'),
                  const SizedBox(height: 12),
                ],
                Panel(
                  title: 'Текст отчёта',
                  trailing: FilledButton.tonalIcon(
                    icon: const Icon(Icons.copy, size: 18),
                    label: const Text('Скопировать'),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: text));
                      toast(context, 'Отчёт скопирован — вставьте в мессенджер.');
                    },
                  ),
                  child: SelectableText(text, style: const TextStyle(fontSize: 14, height: 1.4)),
                ),
                const SizedBox(height: 14),
                OutlinedButton.icon(
                  onPressed: () => _saveCsv(app, r),
                  icon: const Icon(Icons.table_view_outlined),
                  label: const Text('Кто на линии — для Excel'),
                ),
              ],
            ]),
          ),
        ),
        const SizedBox(width: 18),
        Expanded(
          child: r == null
              ? const Card(
                  child: Center(child: EmptyNote('Нажмите «Формировать отчёт»', icon: Icons.summarize_outlined)))
              : ListView(children: [
                  for (final d in r.directions) ...[_DirectionBlock(d, period: r.isToday ? 'сегодня' : 'за период'), const SizedBox(height: 14)],
                ]),
        ),
      ]),
    );
  }
}

class _DirectionBlock extends StatelessWidget {
  const _DirectionBlock(this.r, {required this.period});
  final DirectionReport r;
  final String period;

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppController>();
    Widget stat(String label, String value) => Container(
          width: 178,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: C.surfaceAlt, borderRadius: BorderRadius.circular(12)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(color: C.muted, fontSize: 12.5)),
            const SizedBox(height: 4),
            Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          ]),
        );
    Widget list(String title, List<RegistryEntry> rows, {Color? color}) => ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text('$title (${rows.length})', style: TextStyle(fontWeight: FontWeight.w700, color: color)),
          children: [
            for (final e in rows)
              InkWell(
                onDoubleTap: () => app.openInRegistry.value = e,
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('${e.numberPL} · выдан ${dateTime(e.issuedAt)}${e.returned ? ' · сдан ${dateTime(e.returnedAt)}' : ''}',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text([
                    titleCase(app.driverName(e.driverId)),
                    app.contractorName(e.contractorId),
                    '${app.carMarka(e.carId)} ${app.carNumber(e.carId)}'.trim(),
                  ].where((s) => s.isNotEmpty).join(' · ')),
                ),
              ),
          ],
        );
    return Panel(
      title: r.direction.title,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: 10, runSpacing: 10, children: [
          stat('Выдано $period', '${r.issued}'),
          stat('Рейсов $period', '${r.periodTrips}'),
          stat('Перевезено $period, т', tons(r.periodTons)),
          stat('На линии, ТС', '${r.carsOnLine}'),
          stat('Рейсов за сезон', '${r.trips}'),
          stat('Всего, т', tons(r.tons)),
          stat('Средний тоннаж, т', r.avgTons == null ? '—' : tons(r.avgTons!)),
          stat('Средний ГСМ, л/рейс', r.avgFuel == null ? '—' : '${r.avgFuel!.round()}'),
        ]),
        const SizedBox(height: 10),
        if (r.noTons.isNotEmpty) list('Сданы без тонн — в рейсы не вошли', r.noTons, color: C.bad),
        if (r.noFuel.isNotEmpty) list('Без ГСМ — не вошли в средний расход', r.noFuel, color: C.warn),
        list('На линии', r.onLine),
        if (r.noTons.isNotEmpty || r.noFuel.isNotEmpty)
          const Text('Двойной щелчок по ПЛ — открыть его в реестре и дозаполнить.', style: TextStyle(color: C.muted, fontSize: 12.5)),
      ]),
    );
  }
}

/// Строка периода: «От» / «До», кнопка даты и кнопка времени.
class _MomentRow extends StatelessWidget {
  const _MomentRow(
      {required this.label, required this.value, required this.onDate, required this.onTime, required this.keyName, this.trailing});
  final String label;
  final DateTime value;
  final VoidCallback onDate;
  final VoidCallback onTime;
  final String keyName;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Row(children: [
        SizedBox(width: 30, child: Text(label, style: const TextStyle(color: C.muted))),
        Expanded(
          child: OutlinedButton.icon(
            key: ValueKey('$keyName-date'),
            onPressed: onDate,
            icon: const Icon(Icons.calendar_today_outlined, size: 18),
            label: Text(date(value)),
          ),
        ),
        const SizedBox(width: 8),
        OutlinedButton.icon(
          key: ValueKey('$keyName-time'),
          onPressed: onTime,
          icon: const Icon(Icons.schedule, size: 18),
          label: Text(time(value)),
        ),
        SizedBox(width: 48, child: trailing),
      ]);
}
