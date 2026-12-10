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

/// Отчёт за смену: выдано путёвок, приехали, груз за смену/месяц/всего, кто на линии, кто в простое,
/// ремонте или уехал домой. Текст копируется в мессенджер, списки сохраняются для Excel.
class ReportPage extends StatefulWidget {
  const ReportPage({super.key});

  @override
  State<ReportPage> createState() => _ReportPageState();
}

class _ReportPageState extends State<ReportPage> {
  // Отчёт пишут в конце смены: утром — за ночную (20–08), после полудня — за дневную (08–20).
  int shift = DateTime.now().hour < 12 ? 2 : 1;
  DateTime day = DateTime.now();
  final temperature = TextEditingController();
  Set<String>? selected;

  @override
  void dispose() {
    temperature.dispose();
    super.dispose();
  }

  Future<void> _saveCsv(AppController app, List<RouteReport> reports) async {
    final b = StringBuffer('﻿');
    String line(List<String> cells) => '${cells.map((c) => '"${c.replaceAll('"', '""')}"').join(';')}\r\n';
    b.write(line(['Маршрут', 'Состояние', '№ ПЛ', 'Выдан', 'Водитель', 'Подрядчик', 'Марка', 'Номер ТС', 'Сдан', 'Дней']));
    for (final r in reports) {
      for (final e in r.onLine) {
        b.write(line([r.route.name, 'в пути', e.numberPL, dateTime(e.issuedAt), titleCase(app.driverName(e.driverId)),
          app.contractorName(e.contractorId), app.carMarka(e.carId), app.carNumber(e.carId), '', '']));
      }
      for (final c in r.idle) {
        final e = c.last;
        b.write(line([r.route.name, c.kind.label, e.numberPL, dateTime(e.issuedAt), titleCase(app.driverName(e.driverId)),
          app.contractorName(e.contractorId), app.carMarka(e.carId), app.carNumber(e.carId), date(e.returnedAt), '${c.days}']));
      }
    }
    try {
      final dir = Directory(await app.outputDir());
      await dir.create(recursive: true);
      final f = File('${dir.path}${Platform.pathSeparator}Список водителей ${date(day)} смена $shift.csv');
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
    final chosen = selected ?? {for (final r in app.routes) if (r.configured) r.key};
    final routes = [for (final r in app.routes) if (chosen.contains(r.key)) r];
    final now = DateTime(day.year, day.month, day.day, DateTime.now().hour, DateTime.now().minute);
    final reports = app.reports(shift: shift, now: now, only: routes);
    final text = reportText(reports, shift: shift, now: now, temperature: temperature.text, dispatcher: app.dispatcher);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Panel(
                title: 'Параметры',
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 1, label: Text('1 смена (08–20)')),
                      ButtonSegment(value: 2, label: Text('2 смена (20–08)')),
                    ],
                    selected: {shift},
                    showSelectedIcon: false,
                    onSelectionChanged: (s) => setState(() => shift = s.first),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.calendar_today_outlined, size: 18),
                    label: Text('Дата: ${date(day)}'),
                    onPressed: () async {
                      final d = await showDatePicker(
                          context: context, initialDate: day, firstDate: DateTime(2020), lastDate: DateTime.now());
                      if (d != null) setState(() => day = d);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: temperature,
                    decoration: const InputDecoration(labelText: 'Температура сегодня, °C (необязательно)'),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 12),
                  const Text('Маршруты', style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final r in app.routes)
                      FilterChip(
                        label: Text(r.name),
                        selected: chosen.contains(r.key),
                        onSelected: (v) => setState(() {
                          final s = {...chosen};
                          v ? s.add(r.key) : s.remove(r.key);
                          selected = s;
                        }),
                      ),
                  ]),
                ]),
              ),
              const SizedBox(height: 14),
              Panel(
                title: 'Текст отчёта',
                trailing: IconButton(
                  tooltip: 'Скопировать',
                  icon: const Icon(Icons.copy),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: text));
                    toast(context, 'Отчёт скопирован — вставьте в мессенджер.');
                  },
                ),
                child: SelectableText(text, style: const TextStyle(fontSize: 14, height: 1.4)),
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: reports.isEmpty ? null : () => _saveCsv(app, reports),
                icon: const Icon(Icons.table_view_outlined),
                label: const Text('Список водителей для Excel'),
              ),
              if (!app.routes.any((r) => r.configured)) ...[
                const SizedBox(height: 12),
                const Banner2('Чтобы отчёт находил ПЛ маршрута, укажите в «Настройках» приставку номера ПЛ '
                    'или пункты погрузки и разгрузки.'),
              ],
            ]),
          ),
        ),
        const SizedBox(width: 18),
        Expanded(
          child: ListView(children: [
            for (final r in reports) ...[_RouteBlock(r), const SizedBox(height: 14)],
            if (reports.isEmpty) const Card(child: EmptyNote('Выберите маршрут')),
          ]),
        ),
      ]),
    );
  }
}

class _RouteBlock extends StatelessWidget {
  const _RouteBlock(this.r);
  final RouteReport r;

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppController>();
    Widget stat(String label, String value) => Container(
          width: 150,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: C.surfaceAlt, borderRadius: BorderRadius.circular(12)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(color: C.muted, fontSize: 12.5)),
            const SizedBox(height: 4),
            Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          ]),
        );
    String carLine(RegistryEntry e) => [
          titleCase(app.driverName(e.driverId)),
          app.contractorName(e.contractorId),
          '${app.carMarka(e.carId)} ${app.carNumber(e.carId)}'.trim(),
        ].where((s) => s.isNotEmpty).join(' · ');
    return Panel(
      title: r.route.name,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: 10, runSpacing: 10, children: [
          stat('Выдано путёвок', '${r.issued}'),
          stat('Приехали', '${r.arrived}'),
          stat('Груз за смену, т', tons(r.tonsShift)),
          stat('Груз за месяц, т', tons(r.tonsMonth)),
          stat('Всего груза, т', tons(r.tonsTotal)),
          stat('На линии', '${r.onLine.length}'),
          stat('Простой / ремонт / домой',
              '${r.idleCount(IdleKind.idle)} / ${r.idleCount(IdleKind.repair)} / ${r.idleCount(IdleKind.home)}'),
        ]),
        const SizedBox(height: 14),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text('На линии (${r.onLine.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
          children: [
            for (final e in r.onLine)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text('${e.numberPL} · выдан ${dateTime(e.issuedAt)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(carLine(e)),
              ),
          ],
        ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text('Не на линии (${r.idle.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
          children: [
            for (final c in r.idle)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text('${app.carNumber(c.last.carId)} · сдал ${date(c.last.returnedAt)} (${c.days} ${plural(c.days, 'день', 'дня', 'дней')})',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(carLine(c.last)),
                trailing: Pill(c.kind.label,
                    color: c.kind == IdleKind.home ? C.muted : (c.kind == IdleKind.repair ? C.warn : C.info),
                    bg: c.kind == IdleKind.home ? C.surfaceAlt : (c.kind == IdleKind.repair ? C.warnSoft : C.infoSoft)),
              ),
          ],
        ),
      ]),
    );
  }
}
