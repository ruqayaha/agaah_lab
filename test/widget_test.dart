import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:agaah_lab/screens/induction_screen.dart';

void main() {
  testWidgets('Induction screen renders', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: InductionScreen(),
      ),
    );

    expect(find.text('Induction'), findsOneWidget);
    expect(find.text('Full name'), findsOneWidget);
  });
}
