import 'package:admincraft/controllers/connection_controller.dart';
import 'package:admincraft/controllers/google_drive_sync_controller.dart';
import 'package:admincraft/controllers/notification_controller.dart';
import 'dart:convert';

import 'package:admincraft/main.dart';
import 'package:admincraft/models/app_theme.dart';
import 'package:admincraft/models/connection_security.dart';
import 'package:admincraft/models/model.dart';
import 'package:admincraft/models/server_profile.dart';
import 'package:admincraft/services/connection_service.dart';
import 'package:admincraft/services/connection_platform_capabilities.dart';
import 'package:admincraft/services/google_auth_provider_base.dart';
import 'package:admincraft/services/persistence_service.dart';
import 'package:admincraft/utils/toast_utils.dart';
import 'package:admincraft/views/server_editor_view.dart';
import 'package:admincraft/views/welcome_view.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;

void main() {
  Future<void> pumpApp(
    WidgetTester tester,
    Size size, {
    bool withServer = true,
    Map<String, Object> extraPrefs = const {},
    ConnectionService? connectionService,
    ConnectionPlatformCapabilities capabilities =
        currentConnectionPlatformCapabilities,
    GoogleAuthProvider? driveAuth,
  }) async {
    SharedPreferences.setMockInitialValues({
      if (withServer) 'onboardingCompleted': true,
      ...extraPrefs,
    });
    final prefs = await SharedPreferences.getInstance();
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(
            create: (_) => Model(PersistenceService(prefs)),
          ),
          ChangeNotifierProvider(
            create: (_) => ConnectionController(
              connectionService: connectionService,
              capabilities: capabilities,
            ),
          ),
          ChangeNotifierProvider(
            create: (_) => GoogleDriveSyncController(prefs, auth: driveAuth),
          ),
          ChangeNotifierProvider(create: (_) => NotificationController(prefs)),
        ],
        child: const Admincraft(),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('signing in from the welcome screen offers a Drive restore', (
    tester,
  ) async {
    final auth = _SignInAuth();
    await pumpApp(
      tester,
      const Size(390, 844),
      withServer: false,
      driveAuth: auth,
    );

    expect(find.byType(WelcomeView), findsOneWidget);
    expect(find.text('Saved your servers to Google Drive?'), findsOneWidget);
    await tester.ensureVisible(find.text('Restore from Google Drive'));
    await tester.tap(find.text('Restore from Google Drive'));
    await tester.pumpAndSettle();

    expect(auth.signInCalls, 1);
    expect(find.text('Restore your servers?'), findsOneWidget);
    expect(find.textContaining('player@example.com'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Declining leaves the welcome screen as it was, with a way back.
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(find.text('Restore your servers?'), findsNothing);
    expect(find.text('Restore from Google Drive'), findsOneWidget);
  });

  testWidgets('desktop workspace renders without layout errors', (
    tester,
  ) async {
    await pumpApp(tester, const Size(1280, 720));

    expect(find.text('Overview'), findsWidgets);
    expect(find.text('Data & Sync'), findsOneWidget);
    expect(find.text('Configuration'), findsOneWidget);
    expect(find.text('Docs'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('connection-status-label')),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.link_off_rounded), findsOneWidget);
    expect(
      tester.getCenter(find.byIcon(Icons.unfold_more)).dx,
      greaterThan(185),
    );
    expect(find.text('Google Drive sync'), findsNothing);
    expect(tester.widget<Image>(find.byType(Image).first).width, 32);
    expect(
      tester.widget<Text>(find.text('Admincraft')).style?.fontWeight,
      FontWeight.w700,
    );

    await tester.tap(find.text('Data & Sync'));
    await tester.pumpAndSettle();

    expect(find.text('Google Drive sync'), findsOneWidget);
    expect(find.text('Setup required'), findsOneWidget);
    expect(find.text('Back up and transfer application data'), findsOneWidget);
    expect(find.text('Bedrock Edition'), findsOneWidget);

    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();

    expect(find.text('Data & Sync'), findsWidgets);
    expect(find.text('Google Drive sync'), findsOneWidget);
    final quickTransferCard = find
        .ancestor(of: find.text('Quick transfer'), matching: find.byType(Card))
        .first;
    final backupFileCard = find
        .ancestor(of: find.text('Backup file'), matching: find.byType(Card))
        .first;
    final driveSyncCard = find
        .ancestor(
          of: find.text('Google Drive sync'),
          matching: find.byType(Card),
        )
        .first;
    expect(tester.getSize(quickTransferCard).width, 350);
    expect(
      tester.getSize(backupFileCard).width,
      tester.getSize(driveSyncCard).width,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('hidden pages cannot intercept desktop sidebar navigation', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpApp(
      tester,
      const Size(1280, 720),
      extraPrefs: {'workspaceDestination': 'console'},
      connectionService: _NoopConnectionService(),
    );

    expect(find.byKey(const ValueKey('console-surface')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Diagnostics running')), findsNothing);

    final controlsTile = find.byKey(const ValueKey('sidebar-controls'));
    await tester.tap(controlsTile);
    await tester.pumpAndSettle();

    expect(tester.widget<ListTile>(controlsTile).selected, isTrue);
    expect(find.text('Connect to enable the Control Panel'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    semantics.dispose();
  });

  testWidgets('color theme changes the palette and pixel-art logo', (
    tester,
  ) async {
    await pumpApp(tester, const Size(1280, 720));

    final initialContext = tester.element(find.text('Admincraft'));
    final initialPrimary = Theme.of(initialContext).colorScheme.primary;
    final initialLogo = tester.widget<Image>(find.byType(Image).first);
    expect(
      (initialLogo.image as AssetImage).assetName,
      'docs/logo/variants/dirt.png',
    );

    await tester.tap(find.text('Preferences'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('app-theme-diamond')));
    await tester.pumpAndSettle();

    final themedContext = tester.element(find.text('Admincraft'));
    final themedLogo = tester.widget<Image>(find.byType(Image).first);
    expect(Theme.of(themedContext).colorScheme.primary, isNot(initialPrimary));
    expect(
      (themedLogo.image as AssetImage).assetName,
      'docs/logo/variants/diamond.png',
    );
    expect(themedLogo.width, 32);
    expect(themedLogo.fit, BoxFit.fill);
    expect(themedLogo.filterQuality, FilterQuality.none);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('appTheme'), 'diamond');
    expect(tester.takeException(), isNull);
  });

  testWidgets('server switcher exposes add server as its final action', (
    tester,
  ) async {
    await pumpApp(tester, const Size(390, 844));

    await tester.tap(find.byTooltip('Switch server'));
    await tester.pumpAndSettle();

    expect(find.text('Add server'), findsOneWidget);
    expect(find.text('Create a new server profile'), findsOneWidget);

    await tester.tap(find.text('Add server'));
    await tester.pumpAndSettle();

    expect(find.text('Edit server'), findsWidgets);
    expect(find.text('Save changes'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Save changes')).dy,
      lessThan(tester.getTopLeft(find.text('Danger zone')).dy),
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets('unsaved server changes guard back and tab navigation', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await pumpApp(
      tester,
      const Size(390, 844),
      connectionService: _NoopConnectionService(),
    );

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Servers'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit server'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Alias'),
      'Saved before leaving',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Private address of the bridge'),
      '127.0.0.1',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Bridge access key'),
      'test-key',
    );

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Save server changes?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Edit server'), findsWidgets);

    await tester.tap(find.text('Console'));
    await tester.pumpAndSettle();
    expect(find.text('Save server changes?'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Save changes'),
      ),
    );
    // Saving reports connection and save notifications whose progress
    // indicators intentionally keep scheduling frames; bounded pumps cover
    // the dialog exit, persistence, and navigation without waiting out every
    // banner.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.text('Disconnected — saved console output remains available.'),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('console-surface')), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    final stored = (prefs.getStringList('servers') ?? const [])
        .map((server) => ServerProfile.fromJson(jsonDecode(server)))
        .single;
    expect(stored.alias, 'Saved before leaving');
    await tester.pump(const Duration(seconds: 3));
    debugDefaultTargetPlatformOverride = null;
    expect(tester.takeException(), isNull);
  });

  testWidgets('invalid guarded save highlights fields and can be discarded', (
    tester,
  ) async {
    await pumpApp(
      tester,
      const Size(390, 844),
      connectionService: _NoopConnectionService(),
    );
    ToastUtils.initialize(
      tester.element(find.byType(Admincraft)).read<NotificationController>(),
    );

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Servers'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit server'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextFormField, 'Alias'), '');
    await tester.tap(find.text('Console'));
    await tester.pumpAndSettle();

    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Discard changes'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Save changes'),
      ),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Save changes'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Edit server'), findsWidgets);
    expect(find.text('Enter a name for this server.'), findsOneWidget);
    expect(find.text('Enter the server host.'), findsOneWidget);
    expect(find.text('Enter a bridge access key.'), findsOneWidget);
    expect(
      find.text('Complete the highlighted server fields before saving.'),
      findsOneWidget,
    );

    ToastUtils.dismissPopups();
    await tester.pump();
    await tester.tap(find.text('Console'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard changes'));
    await tester.pumpAndSettle();

    expect(
      find.text('Disconnected — saved console output remains available.'),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('console-surface')), findsOneWidget);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Servers'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit server'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextFormField>(find.widgetWithText(TextFormField, 'Alias'))
          .controller
          ?.text,
      'My World',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('selecting a server keeps the server list open', (tester) async {
    const first = ServerProfile(
      id: 'first',
      alias: 'First server',
      ip: '',
      port: 8080,
      secretKey: '',
      certificate: '',
      security: ConnectionSecurity.privateNetwork,
    );
    const second = ServerProfile(
      id: 'second',
      alias: 'Second server',
      ip: '',
      port: 8080,
      secretKey: '',
      certificate: '',
      security: ConnectionSecurity.privateNetwork,
    );
    await pumpApp(
      tester,
      const Size(390, 844),
      extraPrefs: {
        'servers': [jsonEncode(first.toJson()), jsonEncode(second.toJson())],
        'selectedServer': first.id,
      },
      connectionService: _NoopConnectionService(),
    );

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Servers'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Second server'));
    await tester.pumpAndSettle();

    expect(
      find.text('Choose a server or create another profile.'),
      findsOneWidget,
    );
    expect(find.text('Players'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('selectedServer'), second.id);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mobile header is concise and does not repeat the app logo', (
    tester,
  ) async {
    await pumpApp(tester, const Size(390, 844));

    final appLogos = find.byWidgetPredicate(
      (widget) =>
          widget is Image &&
          widget.image is AssetImage &&
          (widget.image as AssetImage).assetName == 'assets/logo.png',
    );
    expect(appLogos, findsNothing);
    expect(find.textContaining('The current state of'), findsNothing);
    expect(find.byTooltip('Notification history'), findsOneWidget);
    expect(find.byKey(const ValueKey('connection-status-dot')), findsOneWidget);
    expect(find.byKey(const ValueKey('connection-status-label')), findsNothing);
    expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
    expect(find.byIcon(Icons.stop_rounded), findsNothing);
    final notificationButton = find.byWidgetPredicate(
      (widget) =>
          widget is IconButton && widget.tooltip == 'Notification history',
    );
    expect(
      tester.getTopRight(notificationButton).dx,
      lessThanOrEqualTo(
        tester
            .getTopLeft(find.byKey(const ValueKey('mobile-connection-action')))
            .dx,
      ),
    );
    final navigation = tester.widget<DecoratedBox>(
      find.byKey(const ValueKey('mobile-bottom-navigation')),
    );
    final navigationColor = (navigation.decoration as BoxDecoration).color;
    final pageColor = Theme.of(
      tester.element(find.byKey(const ValueKey('mobile-bottom-navigation'))),
    ).scaffoldBackgroundColor;
    expect(navigationColor, isNot(pageColor));
    expect(tester.takeException(), isNull);
  });

  testWidgets('mobile connection status shows its label when space permits', (
    tester,
  ) async {
    await pumpApp(tester, const Size(600, 844));

    expect(
      find.byKey(const ValueKey('connection-status-label')),
      findsOneWidget,
    );
    expect(find.text('Disconnected'), findsOneWidget);
    expect(find.byIcon(Icons.link_off_rounded), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
    expect(find.byIcon(Icons.stop_rounded), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('base navigation is restored after an app reload', (
    tester,
  ) async {
    await pumpApp(
      tester,
      const Size(390, 844),
      extraPrefs: {'workspaceDestination': 'console'},
      connectionService: _NoopConnectionService(),
    );

    expect(find.text('Search output'), findsOneWidget);
    expect(
      find.text('Disconnected — saved console output remains available.'),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('console-surface')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'onboarding replaces the workspace until a server is configured',
    (tester) async {
      await pumpApp(tester, const Size(390, 844), withServer: false);

      expect(find.text('Welcome to Admincraft'), findsOneWidget);
      expect(find.text('Add your first server'), findsOneWidget);
      // The workspace must not be reachable behind it.
      expect(find.text('Console'), findsNothing);
      expect(find.text('Controls'), findsNothing);

      await tester.tap(find.text('Add your first server'));
      await tester.pumpAndSettle();

      expect(find.byType(WelcomeView), findsNothing);
      // The editor itself, not merely the absence of onboarding: landing on
      // Overview instead was a real bug that a weaker assertion hid.
      expect(find.text('Edit server'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a configured profile bypasses onboarding without the old flag', (
    tester,
  ) async {
    const restored = ServerProfile(
      id: 'restored',
      alias: 'Restored server',
      ip: 'restored.example.com',
      port: 8080,
      secretKey: 'restored-secret',
      certificate: 'native certificate',
      security: ConnectionSecurity.customCertificate,
    );
    await pumpApp(
      tester,
      const Size(390, 844),
      withServer: false,
      extraPrefs: {
        'servers': [jsonEncode(restored.toJson())],
        'selectedServer': restored.id,
      },
      connectionService: _NoopConnectionService(),
      capabilities: const ConnectionPlatformCapabilities(
        supportsCustomCertificates: false,
        supportsDirectRcon: false,
      ),
    );

    expect(find.byType(WelcomeView), findsNothing);
    expect(find.text('Overview'), findsWidgets);
    expect(find.text('Restored server'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('onboarding still allows reaching preferences', (tester) async {
    await pumpApp(tester, const Size(390, 844), withServer: false);

    expect(find.text('Welcome to Admincraft'), findsOneWidget);

    // Appearance settings have nothing to do with owning a server, so the
    // welcome screen must not be a dead end for them.
    await tester.tap(find.text('Preferences'));
    await tester.pump();

    expect(find.byType(WelcomeView), findsNothing);
    expect(find.text('Preferences'), findsWidgets);
    expect(find.text('Players'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('onboarding import opens Data & Sync without an Overview frame', (
    tester,
  ) async {
    await pumpApp(tester, const Size(390, 844), withServer: false);

    await tester.tap(find.text('Import from another device'));
    await tester.pump();

    expect(
      find.text('Move or protect every saved server profile.'),
      findsOneWidget,
    );
    expect(find.text('Players'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('onboarding does not trap mobile users on the welcome screen', (
    tester,
  ) async {
    await pumpApp(tester, const Size(390, 844), withServer: false);

    // Mobile has no sidebar, so the app bar's back arrow is the only way out
    // of these pages. It used to land on a destination the onboarding gate
    // blocked, which bounced the user back to the welcome screen.
    await tester.tap(find.text('Preferences'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back to Settings'));
    await tester.pumpAndSettle();

    expect(find.byType(WelcomeView), findsNothing);
    expect(find.text('Add, switch, and edit server profiles'), findsOneWidget);

    await tester.tap(find.text('Servers'));
    await tester.pumpAndSettle();
    expect(find.byType(WelcomeView), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('leaving the server editor during onboarding reaches Servers', (
    tester,
  ) async {
    await pumpApp(tester, const Size(390, 844), withServer: false);

    await tester.tap(find.text('Add your first server'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back to Servers'));
    await tester.pumpAndSettle();

    expect(find.byType(WelcomeView), findsNothing);
    expect(find.text('Servers'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a long address stays on one line in the server list', (
    tester,
  ) async {
    // The tile used to be a ListTile whose trailing chip and edit button took
    // whatever width they wanted, leaving a Tailscale hostname stacked five
    // lines deep down a narrow column on a phone.
    // No key on purpose: a complete profile connects on startup, and the test
    // binding refuses real sockets. The address is what this test is about.
    const server = ServerProfile(
      id: 'long',
      alias: 'My World',
      ip: 'admincraft.tail4e1785.ts.net',
      port: 443,
      secretKey: '',
      certificate: '',
      security: ConnectionSecurity.trustedCertificate,
    );
    await pumpApp(
      tester,
      const Size(390, 844),
      extraPrefs: {
        'servers': [jsonEncode(server.toJson())],
        'selectedServer': server.id,
      },
    );

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Servers'));
    await tester.pumpAndSettle();

    final address = tester.widget<Text>(
      find.text('admincraft.tail4e1785.ts.net:443'),
    );
    expect(address.maxLines, 1);
    expect(address.overflow, TextOverflow.ellipsis);

    final serverCard = find.ancestor(
      of: find.text('My World'),
      matching: find.byType(Card),
    );
    expect(tester.getSize(serverCard.first).height, lessThan(90));

    // A RenderFlex overflow is reported as an exception, so this catches the
    // tile being too cramped as well as the text wrapping.
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a synced native certificate is preserved and explained in the browser',
    (tester) async {
      const server = ServerProfile(
        id: 'native-certificate',
        alias: 'Native certificate server',
        ip: 'server.example.com',
        port: 8080,
        secretKey: 'secret',
        certificate: 'self-signed certificate',
        security: ConnectionSecurity.customCertificate,
      );
      const browserCapabilities = ConnectionPlatformCapabilities(
        supportsCustomCertificates: false,
        supportsDirectRcon: false,
      );
      final service = _NoopConnectionService();

      await pumpApp(
        tester,
        const Size(390, 844),
        extraPrefs: {
          'servers': [jsonEncode(server.toJson())],
          'selectedServer': server.id,
        },
        connectionService: service,
        capabilities: browserCapabilities,
      );

      expect(
        find.text('This connection is not available in the browser'),
        findsOneWidget,
      );
      expect(find.textContaining('cannot use the self-signed'), findsOneWidget);
      expect(service.connectCalls, 0);

      await tester.tap(find.text('Review connection'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Public address, self-signed certificate (not available in browser)',
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('connection-platform-warning')),
        findsOneWidget,
      );
      final model = tester.element(find.byType(ServerEditorView)).read<Model>();
      expect(model.connectionSecurity, ConnectionSecurity.customCertificate);
      expect(model.certificate, 'self-signed certificate');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('theme picker stays one row until it is expanded', (
    tester,
  ) async {
    await pumpApp(tester, const Size(1280, 720));
    await tester.tap(find.text('Preferences'));
    await tester.pumpAndSettle();

    final tiles = find.byWidgetPredicate(
      (widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith('app-theme-'),
    );

    final collapsed = tester.widgetList(tiles).length;
    expect(collapsed, lessThan(AppTheme.values.length));

    // Hard against the right edge of the tiles below it. Flexible plus a
    // Spacer put it halfway across the card, because both default to flex 1
    // and split the free space.
    final toggleRight = tester
        .getRect(find.byKey(const ValueKey('theme-expand-toggle')))
        .right;
    final tilesRight = tester.getRect(tiles.last).right;
    expect((toggleRight - tilesRight).abs(), lessThan(1));

    await tester.tap(find.byKey(const ValueKey('theme-expand-toggle')));
    await tester.pumpAndSettle();
    expect(tester.widgetList(tiles).length, AppTheme.values.length);

    // A theme from a hidden row stays on screen once chosen, or collapsing
    // would leave the picker showing no selection at all.
    await tester.tap(find.byKey(const ValueKey('app-theme-enderman')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('theme-expand-toggle')));
    await tester.pumpAndSettle();

    expect(tester.widgetList(tiles).length, collapsed);
    expect(find.byKey(const ValueKey('app-theme-enderman')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the welcome logo follows the chosen theme', (tester) async {
    // Someone who changes theme during setup should see it there too: the
    // welcome screen used to show a fixed copy of the dirt logo.
    await pumpApp(
      tester,
      const Size(390, 844),
      withServer: false,
      extraPrefs: {'appTheme': 'creeper'},
    );

    expect(find.byType(WelcomeView), findsOneWidget);
    final logo = tester.widget<Image>(
      find.descendant(
        of: find.byType(WelcomeView),
        matching: find.byType(Image),
      ),
    );
    expect(
      (logo.image as AssetImage).assetName,
      'docs/logo/variants/creeper.png',
    );
    expect(logo.width, 96);
    expect(logo.filterQuality, FilterQuality.none);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the only configured server can be deleted', (tester) async {
    const server = ServerProfile(
      id: 'only-server',
      alias: 'Only server',
      ip: 'server.example.com',
      port: 8080,
      secretKey: 'secret',
      certificate: '',
      security: ConnectionSecurity.privateNetwork,
    );
    await pumpApp(
      tester,
      const Size(1280, 720),
      extraPrefs: {
        'servers': [jsonEncode(server.toJson())],
        'selectedServer': server.id,
      },
      connectionService: _NoopConnectionService(),
    );

    await tester.tap(find.text('Configuration'));
    await tester.pumpAndSettle();
    expect(find.text('Delete server'), findsOneWidget);

    await tester.ensureVisible(find.text('Delete server'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete server'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(TextButton, 'Delete'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Welcome to Admincraft'), findsOneWidget);
    expect(find.text('Only server'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the app title returns to Overview', (tester) async {
    PackageInfo.setMockInitialValues(
      appName: 'Admincraft',
      packageName: 'com.joanroig.admincraft',
      version: '2.3.2',
      buildNumber: '1',
      buildSignature: '',
    );
    await pumpApp(tester, const Size(1280, 720));

    final titleRect = tester.getRect(find.byKey(const ValueKey('app-title')));
    final versionTooltipRect = tester.getRect(
      find.byKey(const ValueKey('app-version-tooltip')),
    );
    expect(versionTooltipRect.width, lessThan(titleRect.width / 2));
    expect(versionTooltipRect.left, greaterThan(titleRect.left));

    await tester.tap(find.text('Preferences'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'These settings apply to Admincraft on this device, not to one server.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'NOT AN OFFICIAL MINECRAFT PRODUCT. NOT APPROVED BY OR '
        'ASSOCIATED WITH MOJANG OR MICROSOFT.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('app-title')));
    await tester.pumpAndSettle();

    expect(find.text('Players'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the app title returns to onboarding without a server', (
    tester,
  ) async {
    await pumpApp(tester, const Size(1280, 720), withServer: false);
    await tester.tap(find.text('Preferences'));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('app-title')));
    await tester.pump();

    expect(find.text('Welcome to Admincraft'), findsOneWidget);
    expect(find.text('Players'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

class _NoopConnectionService extends ConnectionService {
  int connectCalls = 0;

  @override
  Future<void> connect(Model model, {bool reconnect = false}) async {
    connectCalls++;
  }
}

/// A non-web provider whose sign-in succeeds when asked.
class _SignInAuth implements GoogleAuthProvider {
  bool _signedIn = false;
  int signInCalls = 0;

  @override
  bool get configured => true;

  @override
  bool get signedIn => _signedIn;

  @override
  String? get email => 'player@example.com';

  @override
  Stream<bool> get authenticationChanges => const Stream.empty();

  @override
  Future<void> initialize({bool restoreMobileSession = true}) async {}

  @override
  Future<bool> restoreSession() async => _signedIn;

  @override
  Future<bool> signIn() async {
    signInCalls++;
    return _signedIn = true;
  }

  @override
  Widget? buildSignInButton() => null;

  @override
  Future<http.Client?> authenticatedClient({required bool interactive}) async =>
      null;

  @override
  Future<void> signOut() async => _signedIn = false;

  @override
  void dispose() {}
}
