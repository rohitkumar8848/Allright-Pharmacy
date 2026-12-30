import 'package:material_ui/material_ui.dart';

/// Everything that changes when the app is rebranded.
/// The app name under the icon is set in AndroidManifest.xml and Info.plist.
abstract final class Config {
  static const appName = String.fromEnvironment('APP_NAME', defaultValue: 'Allright Pharmacy');

  /// Your ERPNext site, for example https://erp.example.com.
  /// When it is empty the app runs on built-in sample data.
  static const apiUrl = String.fromEnvironment('API_URL');

  static const isDemo = apiUrl == '';

  /// Push notifications. Copy these from your Firebase project. Without them the app still has its inbox.
  static const firebaseApiKey = String.fromEnvironment('FIREBASE_API_KEY');
  static const firebaseAppId = String.fromEnvironment('FIREBASE_APP_ID');
  static const firebaseSenderId = String.fromEnvironment('FIREBASE_SENDER_ID');
  static const firebaseProjectId = String.fromEnvironment('FIREBASE_PROJECT_ID');

  static const brand = Color(0xFF0B6B53);
  static const saving = Color(0xFFB4530A);
  static const savingTint = Color(0xFFFFF1E0);
}
