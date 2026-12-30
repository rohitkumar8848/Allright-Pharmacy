import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rx_app/api.dart';
import 'package:rx_app/demo_api.dart';
import 'package:rx_app/main.dart';
import 'package:rx_app/models.dart';
import 'package:rx_app/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late DemoApi api;
  late Session session;
  late Cart cart;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    api = DemoApi();
    await api.get('store.home'); // file reads never finish inside the fake clock of testWidgets
    session = Session(api);
    cart = Cart(api);
  });

  Future<void> start(WidgetTester t) async {
    t.view.physicalSize = const Size(1080, 2400);
    t.view.devicePixelRatio = 2.625;
    addTearDown(t.view.reset);
    await t.pumpWidget(RxApp(api: api, session: session, cart: cart));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  /// For taps that leave a spinner turning behind the payment sheet, which never settles.
  Future<void> tapAndWait(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(f);
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  test('switching brands keeps enough tablets', () async {
    final data = await api.get('store.product', {'item_code': 'RX-001'}) as Json;
    final brand = Product(data['product'] as Json);
    final generic = products(data['substitutes']).first;
    expect((brand.units, generic.units), (10, 15));
    expect(generic.packsToReplace(brand, 3), 2);
    expect(generic.packsToReplace(brand, 4), 3);

    await cart.set(brand.code, 3);
    await cart.swap(brand, generic);
    expect(cart.items, {generic.code: 2});
    expect(cart.quote!.subtotal, 48);
  });

  test('server errors become plain messages', () {
    final e = HttpApi.errorFrom(
      417,
      r'{"_server_messages":"[\"{\\\"message\\\":\\\"Only 2 left<br>Sorry <b>you</b>\\\"}\"]"}',
    );
    expect(e.message, 'Only 2 left\nSorry you');
    expect(HttpApi.errorFrom(401, '{"exc_type":"AuthenticationError"}').signedOut, isTrue);
    expect(HttpApi.errorFrom(502, '<html>').message, contains('went wrong'));
  });

  testWidgets('search, compare and switch to a cheaper brand', (t) async {
    await start(t);
    await tap(t, find.text('Search a medicine or its salt'));
    await t.enterText(find.byType(TextField).last, 'glucorin');
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    await tap(t, find.text('Glucorin SR 500'));
    expect(find.text('Save 64% with the same salt'), findsOneWidget);
    await tap(t, find.text('Add').first);
    await tap(t, find.text('Switch').first);
    expect(cart.items, {'RX-002': 1});
  });

  testWidgets('sign in, add an address and place an order', (t) async {
    await cart.set('RX-016', 2);
    await start(t);
    await tap(t, find.byTooltip('Cart'));
    await tap(t, find.textContaining('Checkout'));
    await t.enterText(find.byKey(const Key('mobile')), '9812345678');
    await tap(t, find.text('Send code'));
    await t.enterText(find.byKey(const Key('code')), '123456');
    await tap(t, find.text('Sign in'));
    expect(session.signedIn, isTrue);

    await tap(t, find.text('Add'));
    await tap(t, find.text('Add an address'));
    for (final (key, value) in [('address_line1', '1 MG Road'), ('pincode', '560001'), ('city', 'Bengaluru')]) {
      await t.enterText(find.byKey(Key(key)), value);
    }
    await tap(t, find.byKey(const Key('state')));
    await tap(t, find.text('Assam').last);
    await tap(t, find.text('Save address'));

    await t.enterText(find.byKey(const Key('patient')), 'Asha Verma');
    await tap(t, find.text('Cash on delivery'));
    await tap(t, find.textContaining('Place order'));
    expect(find.text('Your order'), findsOneWidget);
    expect(find.text('Confirmed and being packed'), findsOneWidget);
    expect(cart.items, isEmpty);
  });

  testWidgets('a prescription medicine cannot be ordered without a prescription', (t) async {
    api.token = 'demo';
    await api.post('account.verify_otp', {'mobile': '9812345678', 'code': '123456'});
    await cart.set('RX-001', 1);
    await start(t);
    await tap(t, find.byTooltip('Cart'));
    await tap(t, find.textContaining('Checkout'));
    expect(find.text('Add your prescription'), findsOneWidget);
    final button = t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Place order  ·  ₹94'));
    expect(button.onPressed, isNull);
  });

  Future<void> signedInWithAddress() async {
    await session.signIn('9812345678', '123456');
    await api.post('account.save_address', {
      'address_title': 'Home',
      'address_line1': '1 MG Road',
      'address_line2': '',
      'city': 'Bengaluru',
      'state': 'Karnataka',
      'pincode': '560001',
    });
  }

  testWidgets('pay online with a coupon and credit, retry a failed payment, then return', (t) async {
    await signedInWithAddress();
    await api.post('account.use_referral', {'code': 'FRIEND23'});
    await cart.set('RX-016', 4);
    final full = cart.quote!.subtotal;
    await start(t);
    await tap(t, find.byTooltip('Cart'));
    await tap(t, find.text('Use a coupon'));
    await tap(t, find.text('SAVE10'));
    await tap(t, find.text('Use wallet credit'));
    final q = cart.quote!;
    expect(q.couponDiscount, greaterThan(0));
    expect(q.walletUsed, greaterThan(0));
    expect(q.total, closeTo(full - q.couponDiscount - q.walletUsed + q.deliveryFee, 0.01));

    await tap(t, find.textContaining('Checkout'));
    await t.enterText(find.byKey(const Key('patient')), 'Asha Verma');
    await tapAndWait(t, find.textContaining('Pay  ·'));
    await tapAndWait(t, find.text('Payment fails'));
    expect(find.text('Pay to confirm this order'), findsOneWidget);
    await t.pump(const Duration(seconds: 6)); // the message at the bottom goes away
    await t.pumpAndSettle();
    await tapAndWait(t, find.textContaining('Pay ₹'));
    await tapAndWait(t, find.text('Payment succeeds'));
    expect(find.text('Confirmed and being packed'), findsOneWidget);
    expect(find.text('Paid online'), findsOneWidget);

    final id = ((await api.get('order.history') as List).first as Json)['name'];
    final order = await api.get('order.get', {'name': id}) as Json;
    order['placed'] = DateTime.now().subtract(const Duration(minutes: 1));
    await api.get('order.get', {'name': id});
    await api.get('order.get', {'name': id});
    await t.pageBack();
    await t.pumpAndSettle();
    await tap(t, find.text('Orders'));
    await tap(t, find.textContaining('Delivered').last);
    await tap(t, find.textContaining('Return something'));
    await tap(t, find.byTooltip('One more').first);
    await tap(t, find.text('Damaged or leaking'));
    await tap(t, find.text('Ask for a return'));
    expect(find.text('Return requested. We will reply soon.'), findsOneWidget);
  });

  testWidgets('book a doctor from the home screen', (t) async {
    await signedInWithAddress();
    await start(t);
    await tap(t, find.text('No prescription?'));
    await tap(t, find.textContaining('Book, next'));
    await tap(t, find.text('10:30 AM'));
    await t.enterText(find.byKey(const Key('c_patient')), 'Asha Verma');
    await t.enterText(find.byKey(const Key('c_age')), '44');
    await tap(t, find.text('Female'));
    await t.enterText(find.byKey(const Key('c_symptoms')), 'Refill for diabetes');
    expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Book for free')).onPressed, isNull);
    await tap(t, find.byType(Checkbox));
    await tap(t, find.text('Book for free'));
    expect(find.text('For Asha Verma'), findsOneWidget);
    expect(find.text('Cancel consultation'), findsOneWidget);
  });
}
