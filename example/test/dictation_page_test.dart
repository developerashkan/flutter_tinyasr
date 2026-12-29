import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tinyasr/flutter_tinyasr.dart';
import 'package:flutter_tinyasr_example/main.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('chooses a language', (tester) async {
    final asr = TinyAsr(language: 'en');
    await tester.pumpWidget(MaterialApp(home: DictationPage(asr: asr)));
    expect(find.text('Speak'), findsOneWidget);
    expect(find.textContaining('33 MB'), findsOneWidget);

    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'pers');
    await tester.pumpAndSettle();
    await tester.tap(find.text('فارسی'));
    await tester.pumpAndSettle();
    expect(asr.language, 'fa');
    expect(find.text('فارسی'), findsOneWidget);
    expect(find.textContaining('36 MB'), findsOneWidget);
  });
}
