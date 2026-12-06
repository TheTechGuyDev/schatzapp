// Automatic FlutterFlow imports
import '/custom_code/widgets/app_palette.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_util.dart';
import 'package:flutter/material.dart';
import 'app_tr.dart';
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

/// Link card for text stories: shows the page picture, title and site.
/// Tap opens the link inside the app; "Open in browser" opens it outside.
class StoryLinkPreview extends StatelessWidget {
  const StoryLinkPreview({
    super.key,
    required this.url,
    this.onOpen,
  });

  final String url;

  /// Called right before a link opens (the story pauses).
  final VoidCallback? onOpen;

  static final RegExp _urlRe = RegExp(
    r'((https?:\/\/)|(www\.))[^\s<>"]+',
    caseSensitive: false,
  );

  /// First link in [text], or null.
  static String? firstLink(String text) {
    final m = _urlRe.firstMatch(text);
    if (m == null) return null;
    var raw = m.group(0)!;
    while (raw.isNotEmpty && '.,!?;:)]}\'"'.contains(raw[raw.length - 1])) {
      raw = raw.substring(0, raw.length - 1);
    }
    if (raw.isEmpty) return null;
    return raw.toLowerCase().startsWith('www.') ? 'https://$raw' : raw;
  }

  /// [text] with its first link removed (used under the card).
  static String withoutLink(String text) {
    final m = _urlRe.firstMatch(text);
    if (m == null) return text.trim();
    return (text.substring(0, m.start) + text.substring(m.end))
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();
  }

  static final Map<String, Future<Map<String, String>>> _cache = {};

  static String? _youtubeId(String url) {
    final u = Uri.tryParse(url);
    if (u == null) return null;
    final host = u.host.toLowerCase();
    String? id;
    if (host == 'youtu.be') {
      if (u.pathSegments.isNotEmpty) id = u.pathSegments.first;
    } else if (host.endsWith('youtube.com')) {
      if (u.path == '/watch') {
        id = u.queryParameters['v'];
      } else if (u.pathSegments.length >= 2 &&
          ['shorts', 'embed', 'live', 'v'].contains(u.pathSegments.first)) {
        id = u.pathSegments[1];
      }
    }
    if (id != null && RegExp(r'^[\w-]{6,15}$').hasMatch(id)) return id;
    return null;
  }

  static Future<Map<String, String>> _load(String url) {
    return _cache.putIfAbsent(url, () async {
      final out = <String, String>{
        'title': '',
        'site': Uri.tryParse(url)?.host.replaceFirst('www.', '') ?? '',
        'image': '',
      };
      final yt = _youtubeId(url);
      if (yt != null) {
        out['image'] = 'https://i.ytimg.com/vi/$yt/hqdefault.jpg';
        out['site'] = 'youtube.com';
        try {
          final res = await http
              .get(Uri.parse('https://www.youtube.com/oembed?url='
                  '${Uri.encodeComponent('https://www.youtube.com/watch?v=$yt')}'
                  '&format=json'))
              .timeout(const Duration(seconds: 6));
          if (res.statusCode == 200) {
            final d = jsonDecode(res.body);
            if (d is Map) out['title'] = (d['title'] ?? '').toString();
          }
        } catch (_) {}
        if (out['title']!.isEmpty) out['title'] = 'YouTube video';
        return out;
      }
      try {
        final res = await SupaFlow.client.functions
            .invoke('link-preview', body: {'url': url});
        final d = res.data;
        if (d is Map && d['error'] == null) {
          out['title'] = (d['title'] ?? '').toString();
          out['image'] = (d['image'] ?? '').toString();
          final site = (d['siteName'] ?? '').toString();
          if (site.isNotEmpty) out['site'] = site;
        }
      } catch (_) {}
      return out;
    });
  }

  Future<void> _open({required bool external}) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    onOpen?.call();
    try {
      if (external || kIsWeb) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      } else {
        final ok = await launchUrl(uri, mode: LaunchMode.inAppBrowserView);
        if (!ok) await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (_) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isVideo = _youtubeId(url) != null;
    return FutureBuilder<Map<String, String>>(
      future: _load(url),
      builder: (context, snap) {
        final d = snap.data;
        final title = d?['title'] ?? '';
        final site = d?['site'] ?? '';
        final image = d?['image'] ?? '';
        return ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                onTap: () => _open(external: false),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: AspectRatio(
                        aspectRatio: 16 / 10,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Container(color: AppPalette.black26),
                            if (image.isNotEmpty)
                              cachedNetworkImage(
                                image,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) =>
                                    const SizedBox.shrink(),
                              )
                            else
                              Center(
                                child: snap.connectionState ==
                                        ConnectionState.done
                                    ? const Icon(Icons.link_rounded,
                                        color: Colors.white70, size: 48)
                                    : const SizedBox(
                                        width: 26,
                                        height: 26,
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Colors.white),
                                      ),
                              ),
                            if (isVideo)
                              const Center(
                                child: Icon(Icons.play_arrow_rounded,
                                    color: Colors.white, size: 72),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      title.isNotEmpty ? title : url,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          shadows: [
                            Shadow(color: Colors.black38, blurRadius: 4)
                          ]),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isVideo)
                          const FaIcon(FontAwesomeIcons.youtube,
                              color: Colors.white, size: 14)
                        else
                          const Icon(Icons.link_rounded,
                              color: Colors.white, size: 16),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            site,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white, fontSize: 14),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              GestureDetector(
                onTap: () => _open(external: true),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.25),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.open_in_new_rounded,
                          color: Colors.white, size: 16),
                      const SizedBox(width: 6),
                      Text(tr('Open in browser'),
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
