import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/controller.dart';
import 'theme.dart';

/// Смена диспетчера: щелчок по фамилии из списка или новая фамилия и Enter.
/// Возвращает выбранное ФИО (null — закрыли без выбора).
Future<String?> showDispatcherDialog(BuildContext context, {String title = 'Кто на смене?', bool setCurrent = true}) =>
    showDialog<String>(context: context, builder: (_) => _DispatcherDialog(title: title, setCurrent: setCurrent));

class _DispatcherDialog extends StatefulWidget {
  const _DispatcherDialog({required this.title, required this.setCurrent});
  final String title;

  /// true — выбранный становится диспетчером на смене; false — только вернуть имя (правка одного ПЛ).
  final bool setCurrent;

  @override
  State<_DispatcherDialog> createState() => _DispatcherDialogState();
}

class _DispatcherDialogState extends State<_DispatcherDialog> {
  final name = TextEditingController();

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  void _pick(String v) {
    final n = v.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (n.isEmpty) return;
    if (widget.setCurrent) context.read<AppController>().dispatcher = n;
    Navigator.pop(context, n);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final current = app.dispatcher;
    final names = app.dispatcherNames;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 460,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            controller: name,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'ФИО диспетчера',
              hintText: 'Фамилия И.О.',
              helperText: 'Enter — выбрать. Так ФИО будет записано в ПЛ и на бланке.',
            ),
            onSubmitted: _pick,
          ),
          if (names.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Text('Недавние', style: TextStyle(color: C.muted, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: ListView(shrinkWrap: true, children: [
                for (final n in names)
                  ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.only(left: 8),
                    leading: Icon(n == current ? Icons.radio_button_checked : Icons.radio_button_off,
                        color: n == current ? C.goldText : C.muted, size: 20),
                    title: Text(n, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                    trailing: IconButton(
                      tooltip: 'Убрать из списка',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => app.forgetDispatcher(n),
                    ),
                    onTap: () => _pick(n),
                  ),
              ]),
            ),
          ],
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Отмена')),
        FilledButton(onPressed: () => _pick(name.text), child: const Text('Выбрать')),
      ],
    );
  }
}
