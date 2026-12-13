import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/controller.dart';
import '../core/db.dart';
import '../core/format.dart';
import 'theme.dart';
import 'widgets.dart';

/// Очередь отправки на сайт: что ждёт связи, что сайт не принял (исправить и повторить, или отменить).
Future<void> showQueueDialog(BuildContext context) => showDialog<void>(context: context, builder: (_) => const _QueueDialog());

class _QueueDialog extends StatelessWidget {
  const _QueueDialog();

  String _what(AppController app, OutboxItem i) {
    final e = app.db.registryByUuid(i.ref);
    final n = e?.numberPL ?? '${i.body['numberPL'] ?? ''}';
    return switch (i.op) {
      'registry_create' => 'Новый ПЛ $n',
      'registry_patch' => const ['dataSDPL', 'numberTN', 'tonn'].any(i.body.containsKey) ? 'Приём ПЛ $n' : 'Изменение ПЛ $n',
      'registry_send_city' => '${i.body['cancel'] == true ? 'Снять отправку' : 'Отправка в город'}: '
          '${i.registryRefs.map((u) => app.db.registryByUuid(u)?.numberPL ?? '?').join(', ')}',
      _ => i.op,
    };
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final items = app.outbox;
    return AlertDialog(
      title: Row(children: [
        const Expanded(child: Text('Очередь отправки')),
        FilledButton.tonalIcon(
          onPressed: app.syncing || items.isEmpty ? null : app.syncNow,
          icon: const Icon(Icons.send, size: 18),
          label: Text(app.syncing ? 'Отправка…' : 'Отправить сейчас'),
        ),
      ]),
      content: SizedBox(
        width: 660,
        height: 440,
        child: items.isEmpty
            ? const EmptyNote('Всё отправлено на сайт', icon: Icons.cloud_done_outlined)
            : ListView.separated(
                itemCount: items.length,
                separatorBuilder: (_, _) => const Divider(),
                itemBuilder: (_, i) {
                  final it = items[i];
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(it.failed ? Icons.error_outline : Icons.schedule, color: it.failed ? C.bad : C.info),
                    title: Text(_what(app, it), style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text([
                      dateTime(it.createdAt),
                      if (it.tries > 0) 'попыток: ${it.tries}',
                      ?it.error,
                    ].join(' · ')),
                    trailing: Wrap(spacing: 4, children: [
                      if (it.failed)
                        IconButton(tooltip: 'Повторить', icon: const Icon(Icons.replay), onPressed: () => app.retryOutbox(it)),
                      IconButton(
                        tooltip: 'Отменить',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          final ok = await confirm(
                            context,
                            'Отменить запись?',
                            it.op == 'registry_create'
                                ? 'ПЛ не попадёт на сайт и будет убран из реестра этого ПК. Бланк Excel останется в папке.'
                                : 'Изменение не попадёт на сайт; при следующей сверке вернутся данные сайта.',
                            ok: 'Отменить запись',
                            danger: true,
                          );
                          if (ok) app.cancelOutbox(it);
                        },
                      ),
                    ]),
                  );
                },
              ),
      ),
      actions: [
        const Text('Ошибку можно исправить в карточке ПЛ (Реестр → двойной щелчок), затем «Повторить».',
            style: TextStyle(color: C.muted, fontSize: 12.5)),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Закрыть')),
      ],
    );
  }
}
