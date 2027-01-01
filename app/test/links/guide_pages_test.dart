import 'dart:io';

import 'package:dsh_app/links/link_router.dart';
import 'package:dsh_app/links/page_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('guide destinations resolve from both chat and external links', (tester) async {
    final ids = <String>{};
    for (final file in Directory('assets/skills/dsh-go-guide').listSync().whereType<File>()) {
      for (final match in RegExp(r'dshgo://open/([a-z0-9-]+)').allMatches(file.readAsStringSync())) {
        ids.add(match[1]!);
      }
    }
    expect(ids.length, 36);
    expect(pageLinkId(Uri.parse('dshgo://open/ds-bot')), isNull);
    final router = LinkRouter(const Stream.empty());
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [linkRouterProvider.overrideWithValue(router)],
        child: const MaterialApp(home: Text('chat')),
      ),
    );
    final context = tester.element(find.text('chat'));
    router.attach(context, toast: fail);
    registerPageLinks(
      router,
      page: (id, session) {
        expect(pageForId(id, session), isNotNull, reason: id);
        return Text(id);
      },
    );
    for (final id in ids) {
      final uri = Uri.parse('dshgo://open/$id');
      expect(pageLinkId(uri), id);
      expect(pageForId(id, null), isNotNull, reason: id);
      for (final chat in [false, true]) {
        expect(chat ? openReplyPageLink(context, uri.toString()) : await router.open(uri), isTrue);
        await tester.pumpAndSettle();
        expect(find.text(id), findsOneWidget);
        Navigator.of(context).pop();
        await tester.pumpAndSettle();
        expect(find.text('chat'), findsOneWidget);
      }
    }
  });
}
