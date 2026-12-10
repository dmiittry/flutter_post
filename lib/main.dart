import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'core/controller.dart';
import 'ui/home.dart';
import 'ui/login.dart';
import 'ui/theme.dart';
import 'ui/update.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('ru');
  final app = await AppController.create();
  app.start();
  runApp(ChangeNotifierProvider.value(value: app, child: const PostApp()));
}

class PostApp extends StatelessWidget {
  const PostApp({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    return MaterialApp(
      title: 'Пост А-Групп',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      locale: const Locale('ru'),
      supportedLocales: const [Locale('ru')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(app.uiScale)),
        child: Stack(children: [
          child!,
          // Версия ниже минимальной: поверх всего, включая открытые окна.
          if (app.updateRequired) const Positioned.fill(child: RequiredUpdateOverlay()),
        ]),
      ),
      // Первая загрузка реестра идёт на экране входа (с ходом загрузки), дальше — главное окно.
      home: app.loggedIn && (app.registry.isNotEmpty || !app.loading) ? const HomeShell() : const LoginScreen(),
    );
  }
}
