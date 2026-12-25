import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vayro/i18n/i18n.dart';
import 'package:vayro/ui/auth_screen.dart';
import 'package:vayro/ui/theme.dart';

class _Fake implements AuthBackend {
  final calls = <String>[];
  String? verifyErr;
  @override
  Future<String?> signIn(String e, String p) async {
    calls.add('in $e');
    return null;
  }

  @override
  Future<String?> signUp(String e, String p) async {
    calls.add('up $e');
    return null;
  }

  @override
  Future<String?> sendLoginCode(String e) async {
    calls.add('code $e');
    return null;
  }

  @override
  Future<String?> verifyLoginCode(String e, String c) async {
    calls.add('verify $e $c');
    return verifyErr;
  }
}

void main() {
  setUp(() => I18n.use('en', const {}));

  for (final theme in [vayroLight, vayroDark]) {
    testWidgets('Email code: send code, type it, verify (${theme.brightness.name})', (tester) async {
      final api = _Fake()..verifyErr = 'Token has expired or is invalid';
      // 1.0.18: the soft login card is taller; test at phone size.
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(theme: theme, home: AuthScreen(backend: api)));
      expect(find.text('Email code'), findsOneWidget);
      await tester.tap(find.text('Email code'));
      await tester.pumpAndSettle();
      // no password field in code mode, consent is required (like the website)
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('Email me a code'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Ravi@Example.com ');
      await tester.tap(find.text('Email me a code'));
      await tester.pumpAndSettle();
      expect(api.calls, isEmpty);
      expect(find.textContaining('tick “I agree”'), findsOneWidget);
      await tester.tap(find.byType(Checkbox));
      await tester.tap(find.text('Email me a code'));
      await tester.pumpAndSettle();
      expect(api.calls, ['code Ravi@Example.com']);
      expect(find.text('Check your email'), findsOneWidget);
      expect(find.textContaining('ravi@example.com'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('otp')), '123456');
      await tester.tap(find.text('Verify'));
      await tester.pumpAndSettle();
      expect(api.calls.last, 'verify ravi@example.com 123456');
      expect(find.text('Token has expired or is invalid'), findsOneWidget);
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Email me a code'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Sign in still uses the password', (tester) async {
    final api = _Fake();
    // 1.0.18: the soft login card is taller; test at phone size.
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: vayroLight, home: AuthScreen(backend: api)));
    await tester.enterText(find.byType(TextField).first, 'a@b.in');
    await tester.enterText(find.byType(TextField).last, 'secret123');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();
    expect(api.calls, ['in a@b.in']);
  });
}
