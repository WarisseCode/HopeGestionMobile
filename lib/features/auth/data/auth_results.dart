import '../../../core/network/api_exception.dart';
import 'app_user.dart';

/// Résultat de `AuthRepository.login`.
///
/// Distinct de `AuthState` : un échec de connexion (identifiants invalides,
/// réseau...) est une erreur locale au formulaire, pas un changement de
/// l'état d'authentification global (qui reste `unauthenticated`). Seuls
/// [LoginSuccess] et [LoginUnsupportedRole] correspondent à un changement de
/// `AuthState` (géré par `AuthRepository` elle-même).
sealed class LoginResult {
  const LoginResult();
}

class LoginSuccess extends LoginResult {
  const LoginSuccess(this.user);

  final AppUser user;
}

/// Couvre les deux cas 401 de `POST /auth/mobile/login` (identifiants
/// invalides, compte inactif/suspendu) : le backend renvoie déjà un
/// [message] différent et précis pour chacun (voir `AuthService.login`) —
/// pas besoin d'un second type pour les distinguer, juste de l'afficher.
class LoginInvalidCredentials extends LoginResult {
  const LoginInvalidCredentials(this.message);

  final String message;
}

/// 403 avec `{ isVerified: false }` : le compte existe et le mot de passe
/// est correct, mais l'email n'a pas encore été vérifié par OTP. Porte
/// l'email pour permettre à l'UI d'enchaîner directement sur la saisie du
/// code (`AuthRepository.verifyEmail`).
class LoginEmailNotVerified extends LoginResult {
  const LoginEmailNotVerified(this.email);

  final String email;
}

/// Identifiants valides mais rôle non autorisé en v1 (voir
/// `AuthRepository._isRoleAllowed`). Le token a déjà été révoqué côté
/// serveur et n'a jamais été enregistré localement.
class LoginUnsupportedRole extends LoginResult {
  const LoginUnsupportedRole();
}

/// Tout le reste (429, réseau, timeout, 5xx, validation...) : [message] est
/// déjà le message localisé d'`ApiException`, [type] est fourni en plus
/// pour qu'un écran puisse adapter son affichage (ex. bouton "réessayer"
/// pour `network`/`timeout`) sans reparser le message.
class LoginFailure extends LoginResult {
  const LoginFailure(this.message, this.type);

  final String message;
  final ApiExceptionType type;
}

/// Résultat de `AuthRepository.loginWithGoogle`.
///
/// Même principe que [LoginResult] : seul [GoogleLoginSuccess] correspond à
/// un changement d'`AuthState` ; tous les autres cas laissent l'état
/// inchangé (`unauthenticated`) et aucun token n'est enregistré.
sealed class GoogleLoginResult {
  const GoogleLoginResult();
}

class GoogleLoginSuccess extends GoogleLoginResult {
  const GoogleLoginSuccess(this.user);

  final AppUser user;
}

/// L'utilisateur a fermé le sélecteur de compte Google
/// (`GoogleSignInExceptionCode.canceled`). Aucun appel backend, aucun
/// message à afficher.
class GoogleLoginCancelled extends GoogleLoginResult {
  const GoogleLoginCancelled();
}

/// 404 : aucun compte HopeGestion pour cet email Google.
class GoogleLoginUnknownEmail extends GoogleLoginResult {
  const GoogleLoginUnknownEmail(this.message);

  final String message;
}

/// 403 : rôle non autorisé sur mobile — contrôle déjà fait par le serveur,
/// qui n'a émis aucun token (contrairement à [LoginUnsupportedRole], pas de
/// révocation nécessaire). Peut aussi être renvoyé si le profil récupéré
/// juste après une connexion réussie porte un rôle refusé (tokens alors déjà
/// effacés par `AuthRepository`).
class GoogleLoginRoleNotAllowed extends GoogleLoginResult {
  const GoogleLoginRoleNotAllowed();
}

/// 401 : jeton Google invalide, email Google non vérifié, ou compte
/// inactif/suspendu — un seul cas côté client, [message] est celui du
/// serveur.
class GoogleLoginUnauthorized extends GoogleLoginResult {
  const GoogleLoginUnauthorized(this.message);

  final String message;
}

/// Réseau indisponible ou délai dépassé lors de l'appel backend.
class GoogleLoginNetworkError extends GoogleLoginResult {
  const GoogleLoginNetworkError(this.message);

  final String message;
}

/// Tout le reste : erreur du SDK Google autre qu'une annulation (mauvaise
/// configuration, interruption, `idToken` absent...) avec
/// [ApiExceptionType.unknown], ou réponse backend inattendue (429, 5xx...).
class GoogleLoginFailure extends GoogleLoginResult {
  const GoogleLoginFailure(this.message, this.type);

  final String message;
  final ApiExceptionType type;
}

/// Résultat de `AuthRepository.verifyEmail`.
sealed class VerifyEmailResult {
  const VerifyEmailResult();
}

class VerifyEmailSuccess extends VerifyEmailResult {
  const VerifyEmailSuccess(this.user);

  final AppUser user;
}

/// Échec de `POST /auth/verify-email` elle-même (code incorrect/expiré,
/// email déjà vérifié, utilisateur introuvable, réseau...).
class VerifyEmailFailure extends VerifyEmailResult {
  const VerifyEmailFailure(this.message, this.type);

  final String message;
  final ApiExceptionType type;
}

/// `POST /auth/verify-email` a réussi, mais le `POST /auth/mobile/login`
/// qui suit immédiatement (pour obtenir des tokens du canal mobile) a
/// échoué (ex. coupure réseau entre les deux appels). Porte le
/// [LoginResult] du second appel pour ne pas dupliquer sa logique
/// d'affichage.
class VerifyEmailLoginFailed extends VerifyEmailResult {
  const VerifyEmailLoginFailed(this.loginResult);

  final LoginResult loginResult;
}

/// Résultat de `AuthRepository.resendOtp`.
sealed class ResendOtpResult {
  const ResendOtpResult();
}

class ResendOtpSuccess extends ResendOtpResult {
  const ResendOtpSuccess();
}

class ResendOtpFailure extends ResendOtpResult {
  const ResendOtpFailure(this.message, this.type);

  final String message;
  final ApiExceptionType type;
}

/// Résultat de `AuthRepository.register`.
///
/// Ne recouvre jamais `AuthState` : `register` ne connecte pas elle-même.
/// La suite dépend de [RegisterSuccess.requiresVerification] : validation de
/// l'OTP via `verifyEmail`, ou connexion directe via `login`.
sealed class RegisterResult {
  const RegisterResult();
}

class RegisterSuccess extends RegisterResult {
  const RegisterSuccess({required this.requiresVerification});

  /// `false` quand l'admin a désactivé la vérification par email : le compte
  /// est déjà utilisable et aucun code n'a été envoyé.
  final bool requiresVerification;
}

/// 409 : email déjà utilisé par un autre compte (`AuthService.register`).
class RegisterEmailTaken extends RegisterResult {
  const RegisterEmailTaken(this.message);

  final String message;
}

/// 400 : validation refusée côté serveur (champ manquant, mot de passe trop
/// faible, téléphone invalide...). [fieldErrors] n'est rempli que pour les
/// règles express-validator de la route elle-même (email/longueur du mot de
/// passe) ; les validations plus fines faites dans `AuthService.register`
/// (téléphone, complexité du mot de passe, champs requis) ne renvoient
/// qu'un [message] global, pas de champ précis.
class RegisterValidationFailed extends RegisterResult {
  const RegisterValidationFailed(this.message, this.fieldErrors);

  final String message;
  final Map<String, String> fieldErrors;
}

class RegisterFailure extends RegisterResult {
  const RegisterFailure(this.message, this.type);

  final String message;
  final ApiExceptionType type;
}

/// Résultat de `AuthRepository.updateProfile`.
sealed class UpdateProfileResult {
  const UpdateProfileResult();
}

class UpdateProfileSuccess extends UpdateProfileResult {
  const UpdateProfileSuccess(this.user);

  final AppUser user;
}

/// 400 : `email` manquant (seule validation faite par `PUT /auth/profile`
/// lui-même — pas de règle `express-validator` sur cette route, vérifié en
/// 4.1).
class UpdateProfileValidationFailed extends UpdateProfileResult {
  const UpdateProfileValidationFailed(this.message, this.fieldErrors);

  final String message;
  final Map<String, String> fieldErrors;
}

class UpdateProfileFailure extends UpdateProfileResult {
  const UpdateProfileFailure(this.message, this.type);

  final String message;
  final ApiExceptionType type;
}

/// Résultat de `AuthRepository.changePassword`. Ne change jamais `AuthState`.
sealed class ChangePasswordResult {
  const ChangePasswordResult();
}

class ChangePasswordSuccess extends ChangePasswordResult {
  const ChangePasswordSuccess();
}

/// 401 : mot de passe actuel incorrect (`AuthService.changePassword`) — pas
/// un problème de session (voir la mise en garde dans le journal sur le
/// coût d'un aller-retour de refresh inutile pour ce cas précis).
class ChangePasswordWrongCurrent extends ChangePasswordResult {
  const ChangePasswordWrongCurrent(this.message);

  final String message;
}

/// 400 : `newPassword` trop court (< 6 caractères, règle
/// `express-validator` de la route — pas la politique plus stricte de
/// `register`), ou champs manquants.
class ChangePasswordValidationFailed extends ChangePasswordResult {
  const ChangePasswordValidationFailed(this.message, this.fieldErrors);

  final String message;
  final Map<String, String> fieldErrors;
}

class ChangePasswordFailure extends ChangePasswordResult {
  const ChangePasswordFailure(this.message, this.type);

  final String message;
  final ApiExceptionType type;
}
