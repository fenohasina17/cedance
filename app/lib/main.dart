import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'push.dart';
import 'screens/login.dart';
import 'screens/shell.dart';
import 'store.dart';
import 'theme.dart';
import 'widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('fr_FR');
  final state = AppState(await SharedPreferences.getInstance())
    ..onReady = ((s) => Push.start(s, navigatorKey))
    ..beforeLogout = Push.stop;
  if (state.signedIn) state.refresh();
  runApp(CadenceApp(state: state));
}

final navigatorKey = GlobalKey<NavigatorState>();

class CadenceApp extends StatelessWidget {
  const CadenceApp({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return Store(
      state: state,
      child: MaterialApp(
        title: 'Cadence',
        navigatorKey: navigatorKey,
        scaffoldMessengerKey: rootMessenger,
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        locale: const Locale('fr', 'FR'),
        supportedLocales: const [Locale('fr', 'FR')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: const Root(),
      ),
    );
  }
}

/// Choisit l'écran : connexion, mot de passe à changer, ou application.
class Root extends StatelessWidget {
  const Root({super.key});
  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    if (!s.signedIn) return const LoginScreen();
    if (s.boot == null) {
      return Scaffold(
        body: Center(
          child: s.error == null
              ? const CircularProgressIndicator()
              : Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(s.error!, textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    FilledButton(onPressed: s.refresh, child: const Text('Réessayer')),
                    TextButton(onPressed: s.logout, child: const Text('Changer de compte')),
                  ]),
                ),
        ),
      );
    }
    if (s.me.mustChange) return const ForcePasswordScreen();
    return const Shell();
  }
}
