import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hope_gestion_mobile/core/network/api_client.dart';
import 'package:hope_gestion_mobile/core/network/token_storage.dart';
import 'package:hope_gestion_mobile/features/auth/data/auth_repository.dart';
import 'package:hope_gestion_mobile/features/auth/data/auth_state.dart';
import 'package:hope_gestion_mobile/features/auth/screens/login_screen.dart';
import 'package:hope_gestion_mobile/features/auth/screens/register_screen.dart';
import 'package:hope_gestion_mobile/features/auth/screens/verify_email_screen.dart';

import '../../../support/fake_http_adapter.dart';
import '../../../support/mock_http_overrides.dart';

/// Backend factice : [login] pilote la réponse de `/auth/mobile/login`.
class _Serveur {
  _Serveur({
    required this.requiresVerification,
    this.login,
    this.profilEnPanne = false,
  });

  final bool requiresVerification;
  final Future<ResponseBody> Function(RequestOptions options)? login;
  final bool profilEnPanne;
  final requetes = <String>[];

  Future<ResponseBody> repondre(RequestOptions options) async {
    requetes.add(options.path);
    switch (options.path) {
      case '/auth/register':
        return jsonResponse({
          'message': 'Inscription réussie.',
          'userId': 42,
          'requiresVerification': requiresVerification,
        }, 201);
      case '/auth/mobile/login' when login != null:
        return login!(options);
      case '/auth/profile' when profilEnPanne:
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        );
      case '/auth/profile':
        return jsonResponse({
          'user': {
            'id': 42,
            'nom': 'Otchade',
            'prenom': 'Warisse',
            'email': 'warisse@example.com',
            'telephone': '+2290197000000',
            'role': 'gestionnaire',
          },
        }, 200);
    }
    throw UnimplementedError(options.path);
  }

  int appelsSur(String path) => requetes.where((p) => p == path).length;
}

Future<ResponseBody> _loginAccepte(RequestOptions _) async => jsonResponse({
  'token': 'access-1',
  'refreshToken': 'refresh-1',
  'role': 'gestionnaire',
  'userId': 42,
}, 200);

/// Laisse les requêtes Dio aboutir (`runAsync`) puis les transitions se
/// terminer. Pas de `pumpAndSettle` : l'indicateur de chargement tourne sans
/// fin. Durée totale inférieure à celle d'affichage d'un SnackBar (4 s).
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 20));
  }
  await tester.pump(const Duration(seconds: 1));
  await tester.pump();
}

/// Ouvre l'inscription depuis l'écran de connexion (comme dans l'app),
/// remplit le formulaire et le soumet.
Future<void> _inscrire(WidgetTester tester, _Serveur serveur) async {
  // Surface assez grande pour que tout le formulaire soit visible.
  tester.view.physicalSize = const Size(800, 2000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.runAsync(() async {
    final tokenStorage = TokenStorage();
    final dio = Dio(BaseOptions(baseUrl: 'https://api.test'))
      ..httpClientAdapter = FakeAdapter(serveur.repondre);
    final apiClient = ApiClient(tokenStorage: tokenStorage, dio: dio);
    AuthRepository.initialize(
      AuthRepository(apiClient: apiClient, tokenStorage: tokenStorage),
    );
    await AuthRepository.instance.restoreSession();
  });

  await tester.pumpWidget(const MaterialApp(home: LoginScreen()));
  await tester.tap(find.textContaining("S'Inscrire", findRichText: true));
  await tester.pumpAndSettle();
  expect(find.byType(RegisterScreen), findsOneWidget);

  // Ordre des champs du formulaire.
  const valeurs = [
    'Otchade',
    'Warisse',
    '+2290197000000',
    'warisse@example.com',
    'Password1',
  ];
  for (final (i, valeur) in valeurs.indexed) {
    await tester.enterText(find.byType(TextFormField).at(i), valeur);
  }
  await tester.tap(find.textContaining("J'accepte les conditions"));
  await tester.pump();
  await tester.tap(find.text('Créer mon compte'));
  await _settle(tester);
}

void main() {
  setUpAll(() => HttpOverrides.global = MockHttpOverrides());
  setUp(() {
    FlutterSecureStoragePlatform.instance = TestFlutterSecureStoragePlatform(
      {},
    );
  });

  testWidgets('vérification requise : saisie du code, aucune connexion', (
    tester,
  ) async {
    final serveur = _Serveur(requiresVerification: true);
    await _inscrire(tester, serveur);

    expect(find.byType(VerifyEmailScreen), findsOneWidget);
    expect(find.byType(RegisterScreen), findsNothing);
    expect(serveur.requetes, ['/auth/register']);
  });

  testWidgets(
    'vérification désactivée : connexion directe, bouton inactif pendant '
    'la connexion, jamais de saisie du code',
    (tester) async {
      final reponseLogin = Completer<ResponseBody>();
      final serveur = _Serveur(
        requiresVerification: false,
        login: (options) {
          expect(options.data, {
            'email': 'warisse@example.com',
            'password': 'Password1',
          });
          return reponseLogin.future;
        },
      );
      await _inscrire(tester, serveur);

      // Connexion en cours : le formulaire ne peut pas être renvoyé.
      expect(serveur.appelsSur('/auth/mobile/login'), 1);
      expect(find.byType(VerifyEmailScreen), findsNothing);
      expect(
        tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed,
        isNull,
      );

      reponseLogin.complete(await _loginAccepte(RequestOptions()));
      await _settle(tester);

      // Le retour à la racine est le rôle d'AuthGate, absent de ce test.
      expect(AuthRepository.instance.state, isA<AuthAuthenticated>());
      expect(find.byType(VerifyEmailScreen), findsNothing);
      expect(serveur.appelsSur('/auth/register'), 1);
    },
  );

  testWidgets(
    'vérification désactivée, connexion en échec réseau : retour à l\'écran '
    'de connexion avec un message, une seule inscription envoyée',
    (tester) async {
      final serveur = _Serveur(
        requiresVerification: false,
        login: (options) async => throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        ),
      );
      await _inscrire(tester, serveur);

      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(RegisterScreen), findsNothing);
      expect(find.byType(VerifyEmailScreen), findsNothing);
      expect(
        find.text(
          'Compte créé. Connectez-vous avec votre email et votre mot de '
          'passe.',
        ),
        findsOneWidget,
      );
      expect(serveur.appelsSur('/auth/register'), 1);
      expect(serveur.appelsSur('/auth/mobile/login'), 1);
    },
  );

  testWidgets(
    'vérification désactivée puis réactivée (login 403 isVerified:false) : '
    'saisie du code',
    (tester) async {
      final serveur = _Serveur(
        requiresVerification: false,
        login: (options) async => jsonResponse({
          'message': 'Veuillez vérifier votre adresse email.',
          'isVerified': false,
        }, 403),
      );
      await _inscrire(tester, serveur);

      expect(find.byType(VerifyEmailScreen), findsOneWidget);
      expect(find.byType(RegisterScreen), findsNothing);
      expect(serveur.appelsSur('/auth/register'), 1);
    },
  );

  testWidgets(
    'connexion acceptée mais profil injoignable : laissé à AuthGate (hors '
    'ligne), sans demander de se reconnecter',
    (tester) async {
      final serveur = _Serveur(
        requiresVerification: false,
        profilEnPanne: true,
        login: _loginAccepte,
      );
      await _inscrire(tester, serveur);

      expect(AuthRepository.instance.state, isA<AuthOffline>());
      expect(find.byType(SnackBar), findsNothing);
    },
  );

  testWidgets('retour arrière pendant la connexion : pas de second retour', (
    tester,
  ) async {
    final reponseLogin = Completer<ResponseBody>();
    final serveur = _Serveur(
      requiresVerification: false,
      login: (_) => reponseLogin.future,
    );
    await _inscrire(tester, serveur);

    // Échec reçu pendant l'animation de retour : l'écran est encore monté.
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    reponseLogin.complete(jsonResponse({'message': 'Panne'}, 500));
    await _settle(tester);

    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  });
}
