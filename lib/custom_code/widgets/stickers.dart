// Automatic FlutterFlow imports
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import 'package:flutter/material.dart';
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:typed_data';
import 'package:google_fonts/google_fonts.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'app_palette.dart';

/// SchatzApp stickers.
/// - Built-in stickers ship with the app: media_url "asset:schatz_01".
/// - My stickers (up to 30) are images saved by the user (table user_stickers).
/// A sticker message is message_type 'sticker', shown without a bubble.
class Stickers {
  Stickers._();
  static const int builtInCount = 17;
  static const int maxSaved = 30;
  static List<String> get builtIn => [
        for (var i = 1; i <= builtInCount; i++)
          'asset:schatz_${i.toString().padLeft(2, '0')}'
      ];

  static final ValueNotifier<List<Map<String, dynamic>>> mine =
      ValueNotifier<List<Map<String, dynamic>>>([]);

  static Future<void> loadMine() async {
    final me = SupaFlow.client.auth.currentUser?.id;
    if (me == null) return;
    try {
      final rows = await SupaFlow.client
          .from('user_stickers')
          .select('id, url, created_at')
          .eq('user_id', me)
          .order('created_at', ascending: false);
      mine.value = List<Map<String, dynamic>>.from(rows);
    } catch (_) {}
  }

  /// Adds a sticker (by URL) to my catalog. Returns an error text or null.
  static Future<String?> save(String url) async {
    final me = SupaFlow.client.auth.currentUser?.id;
    if (me == null) return 'Please sign in again.';
    if (url.startsWith('asset:')) return 'This sticker is already in SchatzApp stickers.';
    if (mine.value.any((m) => m['url'] == url)) return 'Already in your stickers.';
    if (mine.value.length >= maxSaved) {
      return 'You can save up to $maxSaved stickers. Remove one first.';
    }
    try {
      await SupaFlow.client
          .from('user_stickers')
          .insert({'user_id': me, 'url': url});
      await loadMine();
      return null;
    } catch (e) {
      final t = '$e'.toLowerCase();
      if (t.contains('limit')) {
        return 'You can save up to $maxSaved stickers. Remove one first.';
      }
      return 'Could not save the sticker. Please try again.';
    }
  }

  static Future<void> remove(String id) async {
    try {
      await SupaFlow.client.from('user_stickers').delete().eq('id', id);
    } catch (_) {}
    await loadMine();
  }

  /// Turns any picked image into a 512 x 512 sticker (PNG with a clear
  /// background around it) and uploads it. Returns its public URL.
  static Future<String> uploadFromBytes(Uint8List bytes) async {
    final me = SupaFlow.client.auth.currentUser?.id ?? 'anon';
    final decoded = img.decodeImage(bytes);
    if (decoded == null) throw Exception('This image could not be read.');
    final scale = 512 / (decoded.width > decoded.height
        ? decoded.width
        : decoded.height);
    final w = (decoded.width * scale).round().clamp(1, 512);
    final h = (decoded.height * scale).round().clamp(1, 512);
    final resized = img.copyResize(decoded,
        width: w, height: h, interpolation: img.Interpolation.average);
    final canvas = img.Image(width: 512, height: 512, numChannels: 4);
    img.fill(canvas, color: img.ColorRgba8(0, 0, 0, 0));
    img.compositeImage(canvas, resized,
        dstX: (512 - w) ~/ 2, dstY: (512 - h) ~/ 2);
    final png = Uint8List.fromList(img.encodePng(canvas));
    final path =
        'stickers/$me/${DateTime.now().millisecondsSinceEpoch}.png';
    final bucket = SupaFlow.client.storage.from('chat-media');
    await bucket.uploadBinary(path, png,
        fileOptions:
            const FileOptions(upsert: true, contentType: 'image/png'));
    return bucket.getPublicUrl(path);
  }

  static Future<void> send({
    required String conversationId,
    required String senderId,
    required String url,
  }) async {
    await SupaFlow.client.from('messages').insert({
      'conversation_id': conversationId,
      'sender_id': senderId,
      'message_type': 'sticker',
      'media_url': url,
      'content': null,
    });
  }
}

/// Shows a sticker from "asset:..." or a web URL.
class StickerImage extends StatelessWidget {
  const StickerImage({super.key, required this.url, this.size = 140});
  final String url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final Widget child = url.startsWith('asset:')
        ? Image.asset('assets/stickers/${url.substring(6)}.webp',
            width: size, height: size, fit: BoxFit.contain)
        : Image.network(url,
            width: size,
            height: size,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => SizedBox(
                width: size,
                height: size,
                child: const Icon(Icons.broken_image_outlined)));
    return SizedBox(width: size, height: size, child: child);
  }
}

/// The sticker button that sits next to the mic.
class StickerButton extends StatelessWidget {
  const StickerButton({
    super.key,
    required this.conversationId,
    required this.senderId,
    this.color,
  });
  final String conversationId;
  final String senderId;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      customBorder: const CircleBorder(),
      onTap: () => showStickerPicker(context,
          conversationId: conversationId, senderId: senderId),
      child: Icon(Icons.emoji_emotions_outlined,
          size: 25, color: color ?? FlutterFlowTheme.of(context).primaryText),
    );
  }
}

Future<void> showStickerPicker(BuildContext context,
    {required String conversationId, required String senderId}) async {
  Stickers.loadMine();
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _StickerSheet(
        conversationId: conversationId, senderId: senderId, host: context),
  );
}

class _StickerSheet extends StatefulWidget {
  const _StickerSheet(
      {required this.conversationId,
      required this.senderId,
      required this.host});
  final String conversationId;
  final String senderId;
  final BuildContext host;
  @override
  State<_StickerSheet> createState() => _StickerSheetState();
}

class _StickerSheetState extends State<_StickerSheet> {
  static const _purple = Color(0xFF935CCC);
  int _tab = 0;
  bool _busy = false;

  void _toast(String t) =>
      ScaffoldMessenger.maybeOf(widget.host)?.showSnackBar(SnackBar(content: Text(t)));

  Future<void> _send(String url) async {
    Navigator.of(context).pop();
    try {
      await Stickers.send(
          conversationId: widget.conversationId,
          senderId: widget.senderId,
          url: url);
    } catch (_) {
      _toast('Could not send the sticker. Please try again.');
    }
  }

  /// Pick an image, preview it as a sticker, then Send or Save.
  Future<void> _create() async {
    final x = await ImagePicker()
        .pickImage(source: ImageSource.gallery, maxWidth: 1600);
    if (x == null) return;
    final bytes = await x.readAsBytes();
    if (!mounted) return;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppPalette.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('New sticker'),
        content: SizedBox(
          width: 220,
          height: 220,
          child: Image.memory(bytes, fit: BoxFit.contain),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, 'save'),
              child: const Text('Save')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: _purple),
              onPressed: () => Navigator.pop(ctx, 'send'),
              child: const Text('Send')),
        ],
      ),
    );
    if (choice == null) return;
    setState(() => _busy = true);
    try {
      final url = await Stickers.uploadFromBytes(bytes);
      if (choice == 'save') {
        final err = await Stickers.save(url);
        _toast(err ?? 'Saved to your stickers');
        if (mounted) setState(() {
          _busy = false;
          _tab = 1;
        });
      } else {
        // Sent stickers are not added to My stickers: long-press to add.
        await _send(url);
      }
    } catch (e) {
      if (mounted) setState(() => _busy = false);
      _toast('Could not make the sticker. Please try another image.');
    }
  }

  Widget _grid(List<String> urls, {List<String>? ids}) {
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 20),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 4, mainAxisSpacing: 10, crossAxisSpacing: 10),
      itemCount: urls.length,
      itemBuilder: (_, i) => InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _send(urls[i]),
        onLongPress: ids == null
            ? null
            : () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Remove sticker?'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text('Cancel')),
                      TextButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('Remove',
                              style: TextStyle(color: Colors.red))),
                    ],
                  ),
                );
                if (ok == true) await Stickers.remove(ids[i]);
              },
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: StickerImage(url: urls[i], size: 72),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    Widget tab(String t, int i) => Expanded(
          child: InkWell(
            onTap: () => setState(() => _tab = i),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(
                border: Border(
                    bottom: BorderSide(
                        color: _tab == i ? _purple : Colors.transparent,
                        width: 2)),
              ),
              alignment: Alignment.center,
              child: Text(t,
                  style: GoogleFonts.plusJakartaSans(
                      fontWeight: FontWeight.w600,
                      color: _tab == i ? _purple : theme.secondaryText)),
            ),
          ),
        );
    return Container(
      height: MediaQuery.sizeOf(context).height * 0.55,
      decoration: BoxDecoration(
        color: AppPalette.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(children: [
        Container(
          width: 40,
          height: 4,
          margin: const EdgeInsets.only(top: 10, bottom: 6),
          decoration: BoxDecoration(
              color: AppPalette.black26,
              borderRadius: BorderRadius.circular(2)),
        ),
        Row(children: [tab('SchatzApp', 0), tab('My stickers', 1)]),
        Expanded(
          child: _busy
              ? const Center(child: CircularProgressIndicator(color: _purple))
              : _tab == 0
                  ? _grid(Stickers.builtIn)
                  : ValueListenableBuilder<List<Map<String, dynamic>>>(
                      valueListenable: Stickers.mine,
                      builder: (_, list, __) => Column(children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                          child: Row(children: [
                            Expanded(
                              child: Text(
                                  '${list.length} / ${Stickers.maxSaved} saved. Long-press to remove.',
                                  style: GoogleFonts.plusJakartaSans(
                                      fontSize: 12,
                                      color: theme.secondaryText)),
                            ),
                            TextButton.icon(
                              onPressed: _create,
                              icon: const Icon(Icons.add_photo_alternate_outlined,
                                  color: _purple),
                              label: const Text('Create',
                                  style: TextStyle(color: _purple)),
                            ),
                          ]),
                        ),
                        Expanded(
                          child: list.isEmpty
                              ? Center(
                                  child: Text(
                                      'Tap Create to make a sticker from a photo.',
                                      style: GoogleFonts.plusJakartaSans(
                                          color: theme.secondaryText)),
                                )
                              : _grid([for (final m in list) '${m['url']}'],
                                  ids: [for (final m in list) '${m['id']}']),
                        ),
                      ]),
                    ),
        ),
      ]),
    );
  }
}
