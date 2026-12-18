import 'package:flutter_test/flutter_test.dart';
import 'package:agrosense_app/main.dart';

void main() {
  testWidgets('AgroSense baslangic testi', (WidgetTester tester) async {
    // MyApp yerine AgroSenseApp'i baslatiyoruz
    await tester.pumpWidget(const AgroSenseApp());
  });
}