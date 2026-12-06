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

import 'package:flutter/material.dart';

/// Appearance: Light, Dark or System (follows the phone's setting).
/// The choice is saved on this device and applies to the whole app.
class AppearancePage extends StatefulWidget {
  const AppearancePage({super.key, this.width, this.height});

  final double? width;
  final double? height;

  @override
  State<AppearancePage> createState() => _AppearancePageState();
}

class _AppearancePageState extends State<AppearancePage> {
  late ThemeMode _mode = FlutterFlowTheme.themeMode;

  void _pick(ThemeMode m) {
    setState(() => _mode = m);
    setDarkModeSetting(context, m);
  }

  Widget _option(ThemeMode m, IconData icon, String title, String sub) {
    final theme = FlutterFlowTheme.of(context);
    final on = _mode == m;
    return InkWell(
      onTap: () => _pick(m),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                  color: theme.tertiary, shape: BoxShape.circle),
              child: Icon(icon, color: theme.primary, size: 22),
            ),
            const SizedBox(width: 16),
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
            Icon(
              on ? Icons.radio_button_checked : Icons.radio_button_unchecked,
              color: on ? theme.primary : theme.secondaryText,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    return Scaffold(
      backgroundColor: theme.primaryBackground,
      appBar: AppBar(
        backgroundColor: theme.primaryBackground,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: theme.primaryText),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(tr('Appearance'),
            style: TextStyle(
                color: theme.primaryText,
                fontSize: 22,
                fontWeight: FontWeight.w700)),
      ),
      body: SafeArea(
        child: ListView(
          children: [
            const SizedBox(height: 8),
            _option(ThemeMode.light, Icons.light_mode_outlined, tr('Light'),
                tr('Light colours all the time')),
            _option(ThemeMode.dark, Icons.dark_mode_outlined, tr('Dark'),
                tr('Dark colours, easier on the eyes at night')),
            _option(ThemeMode.system, Icons.brightness_auto_outlined,
                tr('System'), tr('Follows your phone setting')),
          ],
        ),
      ),
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
