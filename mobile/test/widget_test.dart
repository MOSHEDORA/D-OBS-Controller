import 'package:d_obs_controller/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('D-OBS Controller launches with OBS docks', (WidgetTester tester) async {
    await tester.pumpWidget(const DObsControllerApp());
    await tester.pump();
    expect(find.text('D-OBS Controller'), findsOneWidget);
    expect(find.text('Scenes'), findsWidgets);
    expect(find.text('Sources'), findsOneWidget);
    expect(find.text('Mixer'), findsOneWidget);
    expect(find.text('Media'), findsOneWidget);
    expect(find.text('Controls'), findsOneWidget);
  });
}
