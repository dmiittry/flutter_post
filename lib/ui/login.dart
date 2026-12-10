import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/controller.dart';
import 'theme.dart';
import 'widgets.dart';

/// Вход: логин и пароль сайта (нужно право «api | access api») или ключ API из админки.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late final server = TextEditingController(text: context.read<AppController>().serverUrl);
  final user = TextEditingController();
  final pass = TextEditingController();
  final token = TextEditingController();
  bool useToken = false;
  bool busy = false;
  String? error;

  Future<void> _go() async {
    final app = context.read<AppController>();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await app.login(
        server: server.text,
        username: useToken ? '' : user.text,
        password: useToken ? '' : pass.text,
        token: useToken ? token.text : '',
      );
    } catch (e) {
      if (mounted) setState(() => error = errorText(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: SizedBox(
            width: 460,
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(color: C.graphite, borderRadius: BorderRadius.circular(12)),
                      child: const Icon(Icons.assignment_outlined, color: C.gold),
                    ),
                    const SizedBox(width: 14),
                    const Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Пост А-Групп', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                        Text('Путевые листы и реестр', style: TextStyle(color: C.muted)),
                      ]),
                    ),
                  ]),
                  const SizedBox(height: 22),
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: false, label: Text('Логин и пароль')),
                      ButtonSegment(value: true, label: Text('Ключ API')),
                    ],
                    selected: {useToken},
                    showSelectedIcon: false,
                    onSelectionChanged: (s) => setState(() => useToken = s.first),
                  ),
                  const SizedBox(height: 16),
                  if (!useToken) ...[
                    TextField(
                      controller: user,
                      autofocus: true,
                      decoration: const InputDecoration(labelText: 'Логин на сайте'),
                      textInputAction: TextInputAction.next,
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: pass,
                      obscureText: true,
                      decoration: const InputDecoration(labelText: 'Пароль'),
                      onSubmitted: (_) => _go(),
                    ),
                  ] else
                    TextField(
                      controller: token,
                      autofocus: true,
                      decoration: const InputDecoration(
                          labelText: 'Ключ API', helperText: 'Админка сайта → Токены → ключ пользователя поста'),
                      onSubmitted: (_) => _go(),
                    ),
                  const SizedBox(height: 12),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('Сервер', style: TextStyle(color: C.muted, fontSize: 14)),
                    children: [TextField(controller: server, decoration: const InputDecoration(labelText: 'Адрес сайта'))],
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 8),
                    Banner2(error!, color: C.bad, bg: C.badSoft, icon: Icons.error_outline),
                  ],
                  if (app.loading && app.loadingText != null) ...[
                    const SizedBox(height: 14),
                    const LinearProgressIndicator(),
                    const SizedBox(height: 6),
                    Text(app.loadingText!, style: const TextStyle(color: C.muted)),
                  ],
                  const SizedBox(height: 18),
                  FilledButton(
                    onPressed: busy ? null : _go,
                    child: Text(busy ? 'Вход…' : 'Войти'),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Пароль хранится на этом компьютере в зашифрованном виде (Windows DPAPI). '
                    'Реестр и справочники загружаются с сайта и дальше доступны без интернета.',
                    style: TextStyle(color: C.muted, fontSize: 12.5),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
