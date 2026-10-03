import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lyricsflow/settings.dart';
import 'package:lyricsflow/settings_screen.dart';
import 'package:lyricsflow/spotify.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const sections = [
    'Lyrics', 'Fonts', 'Background', 'Panels', 'Window', 'Account', //
  ];

  Future<SettingsController> pump(WidgetTester tester, Size size,
      {AccountInfo? account}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = SettingsController();
    await tester.pumpWidget(AppSettings(
      controller: c,
      child: MaterialApp(
        home: Scaffold(
          body: SettingsScreen(
            controller: c,
            onClose: () {},
            account: account ?? const AccountInfo(loggedIn: false),
          ),
        ),
      ),
    ));
    return c;
  }

  for (final size in const [Size(1400, 900), Size(420, 820)]) {
    testWidgets('every section renders without layout errors at $size',
        (tester) async {
      await pump(tester, size);
      for (final name in sections) {
        await tester.ensureVisible(find.text(name).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text(name).first);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: name);
      }
    });
  }

  testWidgets('a toggle changes the live settings', (tester) async {
    final c = await pump(tester, const Size(1400, 900));
    expect(c.value.glow, isTrue);
    // The "Glow" row's switch is the first one in the Lyrics section.
    final glowRow =
        find.ancestor(of: find.text('Glow'), matching: find.byType(Row)).first;
    await tester.tap(find
        .descendant(of: glowRow, matching: find.byType(GestureDetector))
        .last);
    await tester.pump();
    expect(c.value.glow, isFalse);
    await c.flush();
  });

  testWidgets('account section shows the profile and free-plan note',
      (tester) async {
    var loggedOut = false;
    await pump(
      tester,
      const Size(1400, 900),
      account: AccountInfo(
        loggedIn: true,
        profile: SpotifyProfile.fromJson({
          'display_name': 'Sam',
          'email': 'sam@example.com',
          'product': 'free',
        }),
        onLogout: () => loggedOut = true,
      ),
    );
    await tester.tap(find.text('Account').first);
    await tester.pumpAndSettle();
    expect(find.text('Sam'), findsOneWidget);
    expect(find.text('sam@example.com'), findsOneWidget);
    expect(find.text('Free'), findsOneWidget);
    expect(find.textContaining('Spotify Free'), findsOneWidget);
    await tester.tap(find.text('Log out'));
    expect(loggedOut, isTrue);
  });
}
