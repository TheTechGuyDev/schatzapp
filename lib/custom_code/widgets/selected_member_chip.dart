// Automatic FlutterFlow imports
import '/custom_code/widgets/app_palette.dart';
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

/// A picked person: round photo, grey ✕ badge on its top right corner,
/// name underneath (same look as the Create Group page).
class SelectedMemberChip extends StatelessWidget {
  const SelectedMemberChip({
    super.key,
    this.width,
    this.height,
    required this.name,
    required this.avatarUrl,
    required this.onRemove,
  });

  final double? width;
  final double? height;
  final String name;
  final String avatarUrl;
  final Future<void> Function() onRemove;

  @override
  Widget build(BuildContext context) {
    final url = avatarUrl.trim();
    final hasPhoto =
        url.startsWith('http') && !url.contains('unsplash.com');
    return SizedBox(
      width: 84,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 58,
              height: 52,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: 3,
                    top: 0,
                    child: Container(
                      width: 52,
                      height: 52,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: AppPalette.c(0xFFEFEBF2),
                        shape: BoxShape.circle,
                      ),
                      child: hasPhoto
                          ? cachedNetworkImage(url, fit: BoxFit.cover)
                          : const Icon(Icons.person_rounded,
                              color: Color(0xFF935CCC), size: 28),
                    ),
                  ),
                  Positioned(
                    right: -6,
                    top: -4,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onRemove(),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            color: AppPalette.c(0xFF667781),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 1.5),
                          ),
                          child: const Icon(Icons.close,
                              color: Colors.white, size: 13),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: FlutterFlowTheme.of(context).primaryText,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
