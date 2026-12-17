// A snackbar with an action (Undo) times out like any other: Flutter keeps
// such snackbars until tapped unless told otherwise, and "Hidden. You'll see
// less like this." stayed over the player for the rest of the session.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:melodize/shared/utils/snack.dart';

void main() {
  testWidgets('an Undo snackbar goes away on its own', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showStyledSnack(context, 'Hidden.',
                actionLabel: 'Undo', onAction: () {}),
            child: const Text('go'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Undo'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Hidden.'), findsNothing);
  });
}
