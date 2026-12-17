// Automatic FlutterFlow imports
import '/backend/supabase/supabase.dart';
import '/custom_code/actions/index.dart';
import 'package:flutter/material.dart';
import 'app_tr.dart';
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'package:google_fonts/google_fonts.dart';

/// Bottom sheet to edit a group's name and bio. Pops `true` when saved.
class EditGroupSheet extends StatefulWidget {
  const EditGroupSheet({
    super.key,
    required this.conversationId,
    required this.initialName,
    required this.initialBio,
  });

  final String conversationId;
  final String initialName;
  final String initialBio;

  @override
  State<EditGroupSheet> createState() => _EditGroupSheetState();
}

class _EditGroupSheetState extends State<EditGroupSheet> {
  static const Color _purple = Color(0xFF935CCC);

  late final TextEditingController _nameCtrl =
      TextEditingController(text: widget.initialName);
  late final TextEditingController _bioCtrl =
      TextEditingController(text: widget.initialBio);
  bool _saving = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _bioCtrl.dispose();
    super.dispose();
  }

  void _toast(String t) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _nameCtrl.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    final bio = _bioCtrl.text.trim();
    if (name.isEmpty) {
      _toast(tr('Enter a group name'));
      return;
    }
    if (name.length > kGroupNameMax) {
      _toast(tr('Group name can be up to $kGroupNameMax characters'));
      return;
    }
    if (bio.length > kGroupBioMax) {
      _toast(tr('Group bio can be up to $kGroupBioMax characters'));
      return;
    }
    setState(() => _saving = true);
    try {
      await SupaFlow.client.rpc('update_group_info', params: {
        'p_conversation_id': widget.conversationId,
        'p_name': name,
        'p_description': bio,
      });
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      _toast(serverErrorText(e, fallback: 'Could not save. Please try again.'));
      if (mounted) setState(() => _saving = false);
    }
  }

  InputDecoration _dec(String hint, IconData icon) => InputDecoration(
        hintText: hint,
        prefixIcon: Icon(icon, color: Colors.grey.shade600, size: 20),
        filled: true,
        fillColor: Colors.grey.withOpacity(0.10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        contentPadding:
            const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
      );

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 6, top: 14),
        child: Text(tr(t),
            style: GoogleFonts.plusJakartaSans(
                fontSize: 13, fontWeight: FontWeight.w600)),
      );

  @override
  Widget build(BuildContext context) {
    final bg = Theme.of(context).scaffoldBackgroundColor;
    // Tall sheet with a fixed top (same as Edit contact), so it stays put
    // when the keyboard opens.
    return Column(
      children: [
        // Tapping the dimmed area above the sheet closes it.
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => Navigator.of(context).maybePop(),
          child: SizedBox(
              width: double.infinity,
              height: MediaQuery.sizeOf(context).height * 0.16),
        ),
        Expanded(
          child: Container(
      width: double.infinity,
      height: double.infinity,
      
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(tr('Edit group'),
                        style: GoogleFonts.plusJakartaSans(
                            fontSize: 19, fontWeight: FontWeight.w700)),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop(false),
                  ),
                ],
              ),
              _label('Group Name'),
              TextField(
                controller: _nameCtrl,
                onChanged: (_) => setState(() {}),
                textCapitalization: TextCapitalization.words,
                decoration: _dec(tr('Group name'), Icons.groups_outlined).copyWith(
                  counterText: '',
                  errorText: _nameCtrl.text.trim().length > kGroupNameMax
                      ? tr('Maximum is $kGroupNameMax characters')
                      : null,
                ),
              ),
              _label('Group Bio'),
              TextField(
                controller: _bioCtrl,
                maxLength: kGroupBioMax,
                minLines: 1,
                maxLines: 4,
                textCapitalization: TextCapitalization.sentences,
                decoration: _dec(tr('Group bio'), Icons.info_outline),
              ),
              const SizedBox(height: 22),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  onPressed: _saving ? null : _save,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _purple,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(30)),
                  ),
                  child: _saving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : Text(tr('Save'),
                          style: GoogleFonts.plusJakartaSans(
                              fontSize: 16, fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
        ),
      ],
    );
  }
}

/// Group name and bio limits (also checked on the server).
const kGroupNameMax = 57;
const kGroupBioMax = 80;
