import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'api.dart';
import 'config.dart';
import 'demo_api.dart';
import 'screens/account.dart';
import 'screens/home.dart';
import 'screens/orders.dart';
import 'screens/prescriptions.dart';
import 'push.dart';
import 'state.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final Api api = Config.isDemo ? DemoApi() : HttpApi(Config.apiUrl);
  final session = Session(api);
  final cart = Cart(api);
  session.addListener(() => cart.refresh()); // coupons and credit depend on who is signed in
  await session.restore();
  await cart.restore();
  unawaited(startPush(session));
  runApp(RxApp(api: api, session: session, cart: cart));
}

class RxApp extends StatelessWidget {
  const RxApp({super.key, required this.api, required this.session, required this.cart});
  final Api api;
  final Session session;
  final Cart cart;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(seedColor: Config.brand, primary: Config.brand);
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
    return MultiProvider(
      providers: [
        Provider.value(value: api),
        ChangeNotifierProvider.value(value: session),
        ChangeNotifierProvider.value(value: cart),
      ],
      child: MaterialApp(
        navigatorKey: navigator,
        title: Config.appName,
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: scheme,
          scaffoldBackgroundColor: Colors.white,
          appBarTheme: const AppBarTheme(backgroundColor: Colors.white, surfaceTintColor: Colors.white),
          filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(minimumSize: const Size(64, 48), shape: shape),
          ),
          outlinedButtonTheme: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 48), shape: shape),
          ),
          inputDecorationTheme: InputDecorationTheme(
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
          snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
        ),
        home: const Shell(),
      ),
    );
  }
}

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    // Only the open tab is built, so each one loads fresh data when it is opened.
    return Scaffold(
      body: switch (_tab) {
        0 => const HomeScreen(),
        1 => const PrescriptionsScreen(),
        2 => const OrdersScreen(),
        _ => const AccountScreen(),
      },
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
          NavigationDestination(
            icon: Icon(Icons.description_outlined),
            selectedIcon: Icon(Icons.description),
            label: 'Prescriptions',
          ),
          NavigationDestination(
            icon: Icon(Icons.inventory_2_outlined),
            selectedIcon: Icon(Icons.inventory_2),
            label: 'Orders',
          ),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Account'),
        ],
      ),
    );
  }
}
