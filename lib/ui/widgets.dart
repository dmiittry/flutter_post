import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/platform.dart';
import '../core/waybill.dart';
import 'theme.dart';

class Pill extends StatelessWidget {
  const Pill(this.text, {super.key, this.color = C.muted, this.bg = C.surfaceAlt, this.icon});

  final String text;
  final Color color;
  final Color bg;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 15, color: color), const SizedBox(width: 5)],
          Flexible(
              child: Text(text,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: color, fontSize: 12.5, fontWeight: FontWeight.w700))),
        ]),
      );
}

/// Состояние ПЛ одной плашкой: на линии / сдан / ждёт отправки / ошибка.
class StatusPill extends StatelessWidget {
  const StatusPill(this.e, {super.key});
  final RegistryEntry e;

  @override
  Widget build(BuildContext context) {
    if (e.error != null) return const Pill('Ошибка', color: C.bad, bg: C.badSoft, icon: Icons.error_outline);
    if (e.pending) return const Pill('Ждёт отправки', color: C.info, bg: C.infoSoft, icon: Icons.cloud_upload_outlined);
    if (!e.returned) return const Pill('НЕ СДАЛ', color: C.warn, bg: C.warnSoft);
    if (e.sent) return Pill('В город ${date(e.sentAt)}', color: C.sent, bg: C.sentSoft, icon: Icons.local_shipping_outlined);
    return Pill('Сдан ${date(e.returnedAt)}', color: C.ok, bg: C.okSoft);
  }
}

void toast(BuildContext context, String text, {bool error = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(text, style: const TextStyle(fontSize: 15)),
      backgroundColor: error ? C.bad : C.graphite,
      duration: Duration(seconds: error ? 6 : 3),
    ));
}

/// Текст ошибки для диспетчера.
String errorText(Object e) {
  if (e is ApiError) return e.message;
  if (e is StateError) return e.message;
  if (e is PlatformFailure) return e.message;
  if (e is WaybillError) return e.message;
  return '$e';
}

Future<bool> confirm(BuildContext context, String title, String text, {String ok = 'Да', bool danger = false}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460), child: Text(text)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Отмена')),
        FilledButton(
          style: danger ? FilledButton.styleFrom(backgroundColor: C.bad, foregroundColor: Colors.white) : null,
          onPressed: () => Navigator.pop(c, true),
          child: Text(ok),
        ),
      ],
    ),
  );
  return r == true;
}

final decimalFormatter = FilteringTextInputFormatter.allow(RegExp(r'^\d{0,9}([.,]\d{0,3})?'));

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(children: [
          Expanded(child: Text(text, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800))),
          ?trailing,
        ]),
      );
}

class EmptyNote extends StatelessWidget {
  const EmptyNote(this.text, {super.key, this.icon = Icons.inbox_outlined});

  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 40, color: C.lineStrong),
          const SizedBox(height: 10),
          Text(text, textAlign: TextAlign.center, style: const TextStyle(color: C.muted, fontSize: 15)),
        ]),
      );
}

class Banner2 extends StatelessWidget {
  const Banner2(this.text, {super.key, this.color = C.warn, this.bg = C.warnSoft, this.icon = Icons.info_outline, this.action});

  final String text;
  final Color color;
  final Color bg;
  final IconData icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
        child: Row(children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(color: color, fontWeight: FontWeight.w600))),
          ?action,
        ]),
      );
}

/// Карточка-панель с заголовком.
class Panel extends StatelessWidget {
  const Panel({super.key, this.title, required this.child, this.trailing, this.padding = const EdgeInsets.all(18), this.fill = false});

  final String? title;
  final Widget child;
  final Widget? trailing;
  final EdgeInsets padding;

  /// Растянуть содержимое на всю высоту панели (для списков внутри Expanded).
  final bool fill;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: padding,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min, children: [
            if (title != null) ...[
              Row(children: [
                Expanded(child: Text(title!, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
                ?trailing,
              ]),
              const SizedBox(height: 14),
            ],
            if (fill) Expanded(child: child) else child,
          ]),
        ),
      );
}

/// Строка «подпись — значение» в карточках.
class InfoRow extends StatelessWidget {
  const InfoRow(this.label, this.value, {super.key, this.bold = false});

  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 170, child: Text(label, style: const TextStyle(color: C.muted))),
          Expanded(
            child: SelectableText(value.isEmpty ? '—' : value,
                style: TextStyle(fontWeight: bold ? FontWeight.w800 : FontWeight.w600)),
          ),
        ]),
      );
}

/// Выпадающий список справочника сайта (пункты, грузы, организации…).
/// «Прогноз (П)» — название с буквой для кода маршрута.
String withLetter(Ref r) => r.shortName.isEmpty ? r.name : '${r.name} (${r.shortName})';

class RefDropdown extends StatelessWidget {
  const RefDropdown({super.key, required this.label, required this.items, required this.value, required this.onChanged, this.text});

  final String label;
  final Map<int, Ref> items;
  final int? value;
  final ValueChanged<int?> onChanged;
  final String Function(Ref r)? text;

  @override
  Widget build(BuildContext context) {
    final list = items.values.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final v = items.containsKey(value) ? value : null;
    return DropdownButtonFormField<int?>(
      initialValue: v,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        const DropdownMenuItem<int?>(value: null, child: Text('— не выбрано —')),
        for (final r in list)
          DropdownMenuItem<int?>(value: r.id, child: Text(text?.call(r) ?? r.name, overflow: TextOverflow.ellipsis)),
      ],
      onChanged: onChanged,
    );
  }
}

/// Поле выбора из большого списка (водитель, ТС, подрядчик): по нажатию — окно с поиском.
class PickerField extends StatelessWidget {
  const PickerField({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
    this.onClear,
    this.icon = Icons.search,
  });

  final String label;
  final String value;
  final VoidCallback onTap;
  final VoidCallback? onClear;
  final IconData icon;

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: label,
            suffixIcon: value.isNotEmpty && onClear != null
                ? IconButton(icon: const Icon(Icons.close, size: 18), onPressed: onClear)
                : Icon(icon, size: 20),
          ),
          child: Text(value.isEmpty ? '—' : value, style: const TextStyle(fontSize: 15), overflow: TextOverflow.ellipsis),
        ),
      );
}

/// Окно поиска: строка поиска + список. Enter выбирает первый вариант.
Future<T?> showSearchPicker<T>(
  BuildContext context, {
  required String title,
  required List<T> Function(String query) search,
  required String Function(T item) titleOf,
  String Function(T item)? subtitleOf,
  String hint = 'Начните вводить…',
  String initial = '',
}) =>
    showDialog<T>(
      context: context,
      builder: (_) => _SearchPicker<T>(
          title: title, search: search, titleOf: titleOf, subtitleOf: subtitleOf, hint: hint, initial: initial),
    );

class _SearchPicker<T> extends StatefulWidget {
  const _SearchPicker(
      {super.key, required this.title, required this.search, required this.titleOf, this.subtitleOf, required this.hint, required this.initial});

  final String title;
  final List<T> Function(String query) search;
  final String Function(T item) titleOf;
  final String Function(T item)? subtitleOf;
  final String hint;
  final String initial;

  @override
  State<_SearchPicker<T>> createState() => _SearchPickerState<T>();
}

class _SearchPickerState<T> extends State<_SearchPicker<T>> {
  late final ctl = TextEditingController(text: widget.initial);
  late List<T> items = widget.search(widget.initial);

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: SizedBox(
          width: 620,
          height: 480,
          child: Column(children: [
            TextField(
              controller: ctl,
              autofocus: true,
              decoration: InputDecoration(hintText: widget.hint, prefixIcon: const Icon(Icons.search)),
              onChanged: (v) => setState(() => items = widget.search(v)),
              onSubmitted: (_) {
                if (items.isNotEmpty) Navigator.pop(context, items.first);
              },
            ),
            const SizedBox(height: 10),
            Expanded(
              child: items.isEmpty
                  ? EmptyNote(ctl.text.trim().isEmpty ? 'Введите ФИО, номер или название' : 'Ничего не найдено',
                      icon: Icons.search_off)
                  : ListView.separated(
                      itemCount: items.length,
                      separatorBuilder: (_, _) => const Divider(),
                      itemBuilder: (_, i) {
                        final it = items[i];
                        final sub = widget.subtitleOf?.call(it) ?? '';
                        return ListTile(
                          dense: true,
                          title: Text(widget.titleOf(it), style: const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: sub.isEmpty ? null : Text(sub),
                          onTap: () => Navigator.pop(context, it),
                        );
                      },
                    ),
            ),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Отмена'))],
      );
}

/// Поле даты: можно набрать «27», «27.09» или «27.09.2026», либо выбрать в календаре.
class DateInput extends StatelessWidget {
  const DateInput({super.key, required this.controller, required this.label, this.focusNode, this.onSubmitted});

  final TextEditingController controller;
  final String label;
  final FocusNode? focusNode;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        focusNode: focusNode,
        decoration: InputDecoration(
          labelText: label,
          hintText: 'ДД.ММ.ГГГГ или день',
          // Календарь — только мышью: Tab и Enter идут по полям, а не по кнопке.
          suffixIcon: ExcludeFocus(
            child: IconButton(
              icon: const Icon(Icons.calendar_today_outlined, size: 18),
              onPressed: () async {
                final d = await showDatePicker(
                  context: context,
                  initialDate: parseUserDate(controller.text) ?? DateTime.now(),
                  firstDate: DateTime(2020),
                  lastDate: DateTime.now().add(const Duration(days: 366)),
                );
                if (d != null) controller.text = date(d);
              },
            ),
          ),
        ),
        onSubmitted: onSubmitted,
      );
}
