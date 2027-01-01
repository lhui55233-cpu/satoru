import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/web/browser_accounts.dart';
import 'package:dsh_app/ui/web/browser_accounts_page.dart';
import 'package:dsh_app/ui/web/browser_chrome.dart';
import 'package:dsh_app/ui/web/browser_page.dart';
import 'package:dsh_app/ui/web/browser_start_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const a = BrowserAccount(id: 'alpha', name: '日常记录和写作素材收集用的很长很长的环境名称', note: '很长的地区备注');
  const b = BrowserAccount(id: 'beta', name: '临时浏览', encrypted: true);
  final store = BrowserAccountStore();
  final address = Uri.parse('https://label@docs.example.org:8443/notes?topic=flutter#one');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await store.save(const BrowserAccounts(accounts: [a, b], activeId: 'alpha'));
    await store.recordHistory(a, address);
  });

  Widget app(Widget page, {bool dark = false}) => MaterialApp(
    theme: dark ? ThemeData.dark() : ThemeData.light(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),
      child: child!,
    ),
    home: page,
  );

  Future<void> narrow(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 680));
    addTearDown(() => tester.binding.setSurfaceSize(null));
  }

  testWidgets('account landing fits narrow dark screens and never fetches remote site art', (tester) async {
    await narrow(tester);
    await tester.pumpWidget(app(const BrowserAccountsPage(), dark: true));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('browser-shortcut-GitHub')), findsNothing);
    expect(find.textContaining('docs.example.org'), findsNothing);
    final card = find.byKey(const ValueKey('browser-account-alpha'));
    expect(find.descendant(of: card, matching: find.byType(Text)), findsNWidgets(2));
    await tester.tap(find.byKey(const ValueKey('browser-find')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('browser-address')), '写作');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('browser-account-beta')), findsNothing);
    expect(find.byKey(const ValueKey('browser-account-alpha')), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('recent rows hide query and user info but open the original URL and stay in the active profile', (
    tester,
  ) async {
    Uri? opened;
    Widget start(BrowserAccount account) => app(
      Scaffold(
        body: BrowserStartPage(account: account, label: account.name, onOpen: (uri) => opened = uri),
      ),
    );
    await tester.pumpWidget(start(a));
    await tester.pumpAndSettle();
    final row = find.text(address.origin + address.path, findRichText: true);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    expect(find.textContaining('topic='), findsNothing);
    expect(find.textContaining('label@'), findsNothing);
    await tester.tap(row);
    expect(opened, address);
    await tester.pumpWidget(start(b));
    expect(row, findsNothing);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('browser-history-clear')), findsNothing);
    expect(await store.loadHistory(a), [address.toString()]);
  });

  testWidgets('location shows actual origin, edits full URL and drops cancelled drafts on redirect', (tester) async {
    await narrow(tester);
    Widget bar(Uri url) => app(
      Scaffold(
        body: BrowserAddress(url: url, onSubmit: (_) {}),
      ),
    );
    await tester.pumpWidget(bar(address));
    expect(find.text('https://docs.example.org:8443'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('browser-location')));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, address.toString());
    await tester.enterText(find.byType(TextField), 'draft.example.org');
    await tester.pumpWidget(bar(Uri.parse('https://new.example.org/path')));
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(find.text('https://new.example.org'), findsOneWidget);
    expect(find.textContaining('draft'), findsNothing);
  });

  testWidgets('long history shows four compact rows until expanded, and collapses again with large text', (
    tester,
  ) async {
    for (var i = 0; i < 7; i++) {
      await store.recordHistory(a, Uri.parse('https://docs.example.org/item/$i?private=true'));
    }
    var switches = 0;
    await tester.pumpWidget(
      app(
        Scaffold(
          body: BrowserStartPage(account: a, label: a.name, onOpen: (_) {}, onSwitch: () => switches++),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('browser-profile-bar')));
    expect(switches, 1);
    final more = find.byKey(const ValueKey('browser-history-more'));
    final scroll = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(more, 130, scrollable: scroll);
    await tester.pumpAndSettle();
    final list = tester.widget<ListView>(find.byType(ListView));
    final compactCount = list.childrenDelegate.estimatedChildCount!;
    expect(find.text('https://docs.example.org/item/3', findRichText: true), findsOneWidget);
    expect(find.text('https://docs.example.org/item/2', findRichText: true), findsNothing);
    expect(find.textContaining('private=true', findRichText: true), findsNothing);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(tester.widget<ListView>(find.byType(ListView)).childrenDelegate.estimatedChildCount, compactCount + 4);
    await tester.scrollUntilVisible(more, 130, scrollable: scroll);
    await tester.pumpAndSettle();
    expect(find.text('https://docs.example.org:8443/notes', findRichText: true), findsOneWidget);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(tester.widget<ListView>(find.byType(ListView)).childrenDelegate.estimatedChildCount, compactCount);
    expect(tester.takeException(), isNull);
  });

  testWidgets('window sheet fits large text, cancelling deletion leaves profiles intact', (tester) async {
    await narrow(tester);
    await tester.pumpWidget(app(const BrowserPage(), dark: true));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('browser-windows')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('browser-window-close-alpha')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text(appL10n.commonCancel));
    await tester.pumpAndSettle();
    expect((await store.load()).accounts.length, 2);
    expect(await store.loadHistory(a), [address.toString()]);
    expect(tester.takeException(), isNull);
  });
}
