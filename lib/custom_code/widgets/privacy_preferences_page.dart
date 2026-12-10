// Automatic FlutterFlow imports
import '/backend/schema/structs/index.dart';
import '/flutter_flow/ff_builtin_enums.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/widgets/index.dart'; // Imports other custom widgets
import '/custom_code/actions/index.dart'; // Imports custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart' hide RepeatMode;
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!


/// Settings > Privacy & Preferences: Privacy, Media Quality and Appearance
/// in one place, to keep the Settings list short.
class PrivacyPreferencesPage extends StatelessWidget {
  const PrivacyPreferencesPage({super.key, this.width, this.height});

  final double? width;
  final double? height;

  Widget _row(BuildContext context, IconData icon, String title, String sub,
      VoidCallback onTap,
      {bool divider = true}) {
    final theme = FlutterFlowTheme.of(context);
    return InkWell(
      onTap: onTap,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 16, 14),
          child: Row(children: [
            Icon(icon, color: theme.primaryText, size: 24),
            const SizedBox(width: 18),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: theme.primaryText)),
                  const SizedBox(height: 2),
                  Text(sub,
                      style:
                          TextStyle(fontSize: 13, color: theme.secondaryText)),
                ],
              ),
            ),
            Icon(Icons.keyboard_arrow_right, color: theme.secondaryText),
          ]),
        ),
        if (divider)
          Divider(
              height: 1, thickness: 1, indent: 60, color: theme.alternate),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    return Scaffold(
      backgroundColor: theme.secondaryBackground,
      appBar: AppBar(
        backgroundColor: theme.secondaryBackground,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: theme.primaryText),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(tr('Privacy & Preferences'),
            style: TextStyle(
                color: theme.primaryText,
                fontSize: 22,
                fontWeight: FontWeight.w700)),
      ),
      body: SafeArea(
        child: ListView(children: [
          const SizedBox(height: 8),
          _row(context, Icons.privacy_tip_outlined, tr('Privacy'),
              tr('Last seen, profile photo, blocked users'),
              () => context.pushNamed('Privacy')),
          _row(context, Icons.hd_outlined, tr('Media Quality'),
              tr('Standard, HD or Original'),
              () => context.pushNamed('MediaQuality')),
          _row(context, Icons.brightness_6_outlined, tr('Appearance'),
              tr('Light, dark or system'), () {
            Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const AppearancePage()));
          }, divider: false),
        ]),
      ),
    );
  }
}
