import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ai_finance_app/main.dart';

void main() {
  testWidgets('FinanceApp renders the provided home screen', (tester) async {
    await tester.pumpWidget(
      const FinanceApp(
        home: Scaffold(body: Text('FinanceAI authentication shell')),
      ),
    );

    expect(find.text('FinanceAI authentication shell'), findsOneWidget);
    expect(find.byType(MaterialApp), findsOneWidget);
  });
}
