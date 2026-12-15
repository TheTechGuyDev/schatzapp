// Firebase project "SchatzApp" (schatzapp-new). Used only for SMS codes
// (phone sign-in) and, later, push notifications. Everything else stays on
// Supabase. These values are public app identifiers, not secrets.
import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) return web;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
      case TargetPlatform.macOS:
        return ios;
      default:
        return web;
    }
  }

  static const String _apiKey = 'AIzaSyCdaoNlv1ritdB5fuEo24I8EvreqSG8fBU';
  static const String _projectId = 'schatzapp-new';
  static const String _senderId = '741986407998';

  static const FirebaseOptions web = FirebaseOptions(
    apiKey: _apiKey,
    appId: '1:741986407998:web:a81ecd774bab45c482236f',
    messagingSenderId: _senderId,
    projectId: _projectId,
    authDomain: 'schatzapp-new.firebaseapp.com',
    storageBucket: 'schatzapp-new.firebasestorage.app',
    measurementId: 'G-X56Q573GJ9',
  );

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: _apiKey,
    appId: '1:741986407998:android:877a607331702cfc82236f',
    messagingSenderId: _senderId,
    projectId: _projectId,
    storageBucket: 'schatzapp-new.firebasestorage.app',
  );

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: _apiKey,
    appId: '1:741986407998:ios:7485d2ac8cf2df0b82236f',
    messagingSenderId: _senderId,
    projectId: _projectId,
    storageBucket: 'schatzapp-new.firebasestorage.app',
    iosBundleId: 'com.mycompany.schatzapp',
  );
}
