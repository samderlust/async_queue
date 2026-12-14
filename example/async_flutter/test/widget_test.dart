import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:async_flutter/main.dart';

void main() {
  testWidgets('home lists every demo', (tester) async {
    await tester.pumpWidget(const MyApp());

    for (final title in [
      'Basics',
      'Typed results',
      'Retries',
      'Priority & pause',
      'Duplicate labels',
      'Album upload (use case)',
    ]) {
      expect(find.text(title), findsOneWidget);
    }
  });

  testWidgets('basics: jobs finish in the order tapped', (tester) async {
    await tester.pumpWidget(const MyApp());
    await tester.tap(find.text('Basics'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Job 2 (4s)'));
    await tester.tap(find.text('Job 1 (1s)'));
    // "Tapped" shows the order at once; "Finished" only once both ran.
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Job 2  Job 1'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('Job 2  Job 1'), findsNWidgets(2));
  });

  testWidgets('basics: CLEAR drops the waiting job result', (tester) async {
    await tester.pumpWidget(const MyApp());
    await tester.tap(find.text('Basics'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Job 2 (4s)'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('CLEAR'));
    await tester.pump(const Duration(seconds: 5));

    expect(find.text('Job 2'), findsNothing);
  });

  testWidgets('duplicates: join sends one request for three widgets',
      (tester) async {
    await tester.pumpWidget(const MyApp());
    await tester.tap(find.text('Duplicate labels'));
    await tester.pumpAndSettle();

    final buttons = find.text('Load profile');
    for (var i = 0; i < 3; i++) {
      await tester.tap(buttons.at(i));
    }
    await tester.pump(const Duration(seconds: 2));

    expect(find.text('Requests sent to the server: 1'), findsOneWidget);
    expect(find.text('✅ Sam (request #1)'), findsNWidgets(3));
  });

  testWidgets('typed results: three chained requests', (tester) async {
    await tester.pumpWidget(const MyApp());
    await tester.tap(find.text('Typed results'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Sign in'));
    await tester.pump(const Duration(seconds: 3));

    expect(find.text('token: "token-42" (String)'), findsOneWidget);
    expect(find.text('user: User(Sam) with token-42'), findsOneWidget);
    expect(find.textContaining('(2 items)'), findsOneWidget);
  });

  testWidgets('retries: network errors are retried until success',
      (tester) async {
    await tester.pumpWidget(const MyApp());
    await tester.tap(find.text('Retries'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Fetch report'));
    await tester.pump(const Duration(seconds: 4));

    expect(find.text('✅ report ready'), findsOneWidget);
  });

  testWidgets('retries: an auth error is not retried', (tester) async {
    await tester.pumpWidget(const MyApp());
    await tester.tap(find.text('Retries'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Auth error (401)'));
    await tester.tap(find.text('Fetch report'));
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('❌ AuthException: 401 Unauthorized'), findsOneWidget);
    expect(find.text('• attempt 1'), findsNothing);
  });

  testWidgets('priority: an urgent task jumps ahead of waiting tasks',
      (tester) async {
    await tester.pumpWidget(const MyApp());
    await tester.tap(find.text('Priority & pause'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add task'));
    await tester.tap(find.text('Add task'));
    await tester.tap(find.text('Add urgent (priority 10)'));
    await tester.pump(const Duration(seconds: 5));

    expect(find.text('Task 1 → Urgent 3 → Task 2'), findsOneWidget);
  });

  testWidgets('album upload: every photo uploads, then the album publishes',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 4000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MyApp());
    await tester.tap(find.text('Album upload (use case)'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Flaky network')); // turn failures off
    await tester.tap(find.text('Upload all & publish'));
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(seconds: 1));
    }

    expect(
      find.text('6 of 6 uploaded · album: ✅ published with 6 photos'),
      findsOneWidget,
    );
  });
}
