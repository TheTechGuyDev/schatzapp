// Automatic FlutterFlow imports
import '/backend/schema/structs/index.dart';
import '/flutter_flow/ff_builtin_enums.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/actions/index.dart'; // Imports other custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart' hide RepeatMode;
// Begin custom action code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '/flutter_flow/nav/nav.dart' show appNavigatorKey;

/// Fraud protection on the phone side. The database holds a payment when a
/// high-risk pattern is seen (error text starts with FRAUD_HOLD or
/// FRAUD_SELFIE). This records the hold and, when a face check is needed,
/// asks for a selfie (camera only). An admin compares it with the KYC photo.
class FraudGuard {
  static bool _busy = false;

  /// Removes the FRAUD_ code from an error for display.
  static String clean(String msg) =>
      msg.replaceFirst(RegExp(r'^FRAUD_(HOLD|SELFIE):\s*'), '');

  static bool isFraud(String msg) => msg.startsWith('FRAUD_');

  /// Called from serverErrorText; never throws.
  static void onError(String msg) {
    if (_busy || !isFraud(msg)) return;
    _busy = true;
    () async {
      try {
        final r = await SupaFlow.client.rpc('fraud_report_hold');
        final state = r is Map ? '${r['state'] ?? ''}' : '';
        if (state == 'selfie' || msg.startsWith('FRAUD_SELFIE')) {
          await Future.delayed(const Duration(milliseconds: 600));
          await askSelfie();
        }
      } catch (_) {
      } finally {
        _busy = false;
      }
    }();
  }

  /// Shows the selfie sheet if the wallet is waiting for one.
  static Future<void> checkAndAsk() async {
    try {
      final r = await SupaFlow.client.rpc('fraud_my_state');
      if (r is Map && r['state'] == 'selfie') await askSelfie();
    } catch (_) {}
  }

  static Future<void> askSelfie() async {
    final ctx = appNavigatorKey.currentContext;
    if (ctx == null) return;
    await showModalBottomSheet<void>(
      context: ctx,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _SelfieSheet(),
    );
  }
}

class _SelfieSheet extends StatefulWidget {
  const _SelfieSheet();

  @override
  State<_SelfieSheet> createState() => _SelfieSheetState();
}

class _SelfieSheetState extends State<_SelfieSheet> {
  bool _busy = false;
  String? _error;
  bool _done = false;

  Future<void> _take() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final f = await ImagePicker().pickImage(
        source: ImageSource.camera,
        preferredCameraDevice: CameraDevice.front,
        maxWidth: 1000,
        imageQuality: 80,
      );
      if (f == null) {
        setState(() => _busy = false);
        return;
      }
      final bytes = await f.readAsBytes();
      final uid = SupaFlow.client.auth.currentUser?.id ?? '';
      final path = '$uid/${DateTime.now().millisecondsSinceEpoch}.jpg';
      await SupaFlow.client.storage.from('fraud-selfies').uploadBinary(
            path,
            bytes,
            fileOptions: const FileOptions(contentType: 'image/jpeg'),
          );
      await SupaFlow.client.rpc('fraud_submit_selfie', params: {'p_path': path});
      if (mounted) {
        setState(() {
          _busy = false;
          _done = true;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = serverErrorText(e, fallback: 'Could not send the selfie. Try again.');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = FlutterFlowTheme.of(context);
    return Container(
      padding: EdgeInsets.fromLTRB(20, 18, 20, 20 + MediaQuery.paddingOf(context).bottom),
      decoration: BoxDecoration(
        color: t.secondaryBackground,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(color: t.primary.withValues(alpha: 0.12), shape: BoxShape.circle),
          child: Icon(_done ? Icons.check_rounded : Icons.face_retouching_natural, color: t.primary, size: 34),
        ),
        const SizedBox(height: 14),
        Text(
          _done ? 'Selfie sent' : 'Quick face check',
          style: t.titleMedium.override(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          _done
              ? 'Thank you. Our team will compare it with your verification photo and unlock your wallet. This usually takes a short while.'
              : 'We noticed unusual activity on your wallet, so payments are paused for your safety. Take a selfie with your face clearly visible to continue.',
          textAlign: TextAlign.center,
          style: t.bodyMedium.override(color: t.secondaryText),
        ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: t.error)),
        ],
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          height: 50,
          child: ElevatedButton.icon(
            onPressed: _busy ? null : (_done ? () => Navigator.pop(context) : _take),
            icon: _busy
                ? const SizedBox(
                    width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : Icon(_done ? Icons.check_rounded : Icons.photo_camera_front_outlined),
            label: Text(_done ? 'Done' : 'Take a selfie'),
            style: ElevatedButton.styleFrom(
              backgroundColor: t.primary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
          ),
        ),
        if (!_done)
          TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Later')),
      ]),
    );
  }
}
