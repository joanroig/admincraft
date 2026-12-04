import 'dart:async';
import 'dart:convert';

import 'package:admincraft/controllers/google_drive_sync_controller.dart';
import 'package:admincraft/models/connection_security.dart';
import 'package:admincraft/models/model.dart';
import 'package:admincraft/models/server_profile.dart';
import 'package:admincraft/services/config_transfer.dart';
import 'package:admincraft/services/google_auth_provider_base.dart';
import 'package:admincraft/services/persistence_service.dart';
import 'package:admincraft/services/secure_value_store.dart';
import 'package:admincraft/views/drive_restore_prompt.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const savedServer = ServerProfile(
  id: 'saved',
  alias: 'Saved world',
  ip: 'saved.example.com',
  port: 8080,
  secretKey: 'saved-secret',
  certificate: '',
  security: ConnectionSecurity.privateNetwork,
);

const passphrase = 'drive passphrase';

/// Serves one encrypted Drive copy, or none when [blob] is null.
MockClient driveWith(String? blob) => MockClient((request) async {
  if (request.url.queryParameters['alt'] == 'media') {
    return http.Response(blob!, 200);
  }
  return http.Response(
    jsonEncode({
      'files': [
        if (blob != null)
          {
            'id': 'drive-file',
            'modifiedTime': DateTime.now().toUtc().toIso8601String(),
          },
      ],
    }),
    200,
  );
});

Future<(Model, GoogleDriveSyncController, _Auth)> setUp({
  required http.Client client,
  Map<String, Object> preferences = const {},
}) async {
  SharedPreferences.setMockInitialValues(preferences);
  final prefs = await SharedPreferences.getInstance();
  final model = Model(PersistenceService(prefs));
  final auth = _Auth(client);
  final controller = GoogleDriveSyncController(
    prefs,
    auth: auth,
    secureValues: _MemorySecureValues(),
    platformIsWeb: true,
  );
  await controller.initialize(model);
  return (model, controller, auth);
}

void main() {
  group('restore offer', () {
    test('signing in on a device without servers offers a restore', () async {
      final (_, drive, auth) = await setUp(client: driveWith(null));
      expect(drive.restoreOfferPending, isFalse);

      auth.completeSignIn();
      await pumpEventQueue();

      expect(drive.restoreOfferPending, isTrue);
    });

    test('a device that already has servers is not interrupted', () async {
      final (_, drive, auth) = await setUp(
        client: driveWith(null),
        preferences: {
          'servers': [jsonEncode(savedServer.toJson())],
          'selectedServer': savedServer.id,
        },
      );

      auth.completeSignIn();
      await pumpEventQueue();

      expect(drive.restoreOfferPending, isFalse);
    });

    test('"Not now" is remembered until Drive is disconnected', () async {
      final (_, drive, auth) = await setUp(client: driveWith(null));
      auth.completeSignIn();
      await pumpEventQueue();
      await drive.dismissRestoreOffer(remember: true);

      auth.completeSignIn();
      await pumpEventQueue();
      expect(drive.restoreOfferPending, isFalse);

      await drive.disconnect();
      auth.completeSignIn();
      await pumpEventQueue();
      expect(drive.restoreOfferPending, isTrue);
    });
  });

  group('restore prompt', () {
    Future<void> openPrompt(
      WidgetTester tester,
      Model model,
      GoogleDriveSyncController drive,
    ) async {
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: model),
            ChangeNotifierProvider.value(value: drive),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDriveRestorePrompt(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    Future<void> enterPassphrase(WidgetTester tester, String value) async {
      await tester.enterText(find.byType(TextField), value);
      await tester.pump();
      await tester.tap(find.widgetWithText(TextButton, 'OK'));
      await tester.runAsync(() => pumpEventQueue(times: 50));
      await tester.pumpAndSettle();
    }

    testWidgets('restores the Drive copy and turns sync on', (tester) async {
      final blob = (await tester.runAsync(
        () => ConfigTransfer.export(const [savedServer], passphrase),
      ))!;
      final (model, drive, auth) = (await tester.runAsync(
        () => setUp(client: driveWith(blob)),
      ))!;
      auth.signedInValue = true;

      await openPrompt(tester, model, drive);
      expect(find.text('Restore your servers?'), findsOneWidget);
      await tester.tap(find.text('Restore'));
      await tester.runAsync(() => pumpEventQueue(times: 50));
      await tester.pumpAndSettle();

      expect(find.text('Enter your sync passphrase'), findsOneWidget);
      await enterPassphrase(tester, 'wrong passphrase');
      expect(
        find.textContaining('Wrong passphrase, or the config is damaged.'),
        findsOneWidget,
      );
      expect(model.onboardingCompleted, isFalse);

      await enterPassphrase(tester, passphrase);
      expect(model.servers.map((server) => server.toJson()), [
        savedServer.toJson(),
      ]);
      expect(model.onboardingCompleted, isTrue);
      expect(drive.automaticSyncEnabled, isTrue);
      expect(drive.restoreOfferPending, isFalse);
    });

    testWidgets('says so when Drive has nothing to restore', (tester) async {
      final (model, drive, auth) = (await tester.runAsync(
        () => setUp(client: driveWith(null)),
      ))!;
      auth.signedInValue = true;

      await openPrompt(tester, model, drive);
      await tester.tap(find.text('Restore'));
      await tester.runAsync(() => pumpEventQueue(times: 50));
      await tester.pumpAndSettle();

      expect(find.text('Enter your sync passphrase'), findsNothing);
      expect(drive.automaticSyncEnabled, isFalse);
      expect(model.onboardingCompleted, isFalse);
    });
  });
}

/// A web-style provider: sign-in arrives as an event from Google's button.
class _Auth implements GoogleAuthProvider {
  final http.Client client;
  final _changes = StreamController<bool>.broadcast();
  bool signedInValue = false;

  _Auth(this.client);

  void completeSignIn() {
    signedInValue = true;
    _changes.add(true);
  }

  @override
  bool get configured => true;

  @override
  bool get signedIn => signedInValue;

  @override
  String? get email => 'player@example.com';

  @override
  Stream<bool> get authenticationChanges => _changes.stream;

  @override
  Future<void> initialize({bool restoreMobileSession = true}) async {}

  @override
  Future<bool> restoreSession() async => signedInValue;

  @override
  Future<bool> signIn() async => signedInValue;

  @override
  Widget? buildSignInButton() => null;

  @override
  Future<http.Client?> authenticatedClient({required bool interactive}) async =>
      signedInValue ? client : null;

  @override
  Future<void> signOut() async {
    signedInValue = false;
    _changes.add(false);
  }

  @override
  void dispose() => _changes.close();
}

class _MemorySecureValues implements SecureValueStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}
