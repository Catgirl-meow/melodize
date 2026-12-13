import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:melodize/core/utils/text_focus.dart';

void main() {
  testWidgets('a focused TextField counts as text input', (tester) async {
    final button = FocusNode();
    addTearDown(button.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(children: [
          const TextField(key: Key('field')),
          TextButton(focusNode: button, onPressed: () {}, child: const Text('b')),
        ]),
      ),
    ));
    expect(isTextInputFocused(), isFalse);

    await tester.tap(find.byKey(const Key('field')));
    await tester.pump();
    // The old check (`primaryFocus.context.widget is EditableText`) was false
    // here, so the shell's 1-4 tab shortcuts ate digits typed into fields.
    expect(FocusManager.instance.primaryFocus?.context?.widget is EditableText,
        isFalse);
    expect(isTextInputFocused(), isTrue);

    // A digit typed into the field reaches it.
    final seen = <LogicalKeyboardKey>[];
    bool handler(KeyEvent e) {
      if (e is KeyDownEvent && !isTextInputFocused()) {
        seen.add(e.logicalKey);
        return true;
      }
      return false;
    }
    HardwareKeyboard.instance.addHandler(handler);
    addTearDown(() => HardwareKeyboard.instance.removeHandler(handler));
    await tester.enterText(find.byKey(const Key('field')), '1234');
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    expect(seen, isEmpty);
    expect(find.text('1234'), findsOneWidget);

    button.requestFocus();
    await tester.pump();
    expect(isTextInputFocused(), isFalse);
  });
}
