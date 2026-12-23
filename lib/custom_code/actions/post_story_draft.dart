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

import 'package:supabase_flutter/supabase_flutter.dart';
import 'dart:async' show unawaited;
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:image/image.dart' as imglib;
import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:path_provider/path_provider.dart';
import 'package:light_compressor/light_compressor.dart';
import 'package:video_thumbnail/video_thumbnail.dart';
import 'package:uuid/uuid.dart';

// args: [Uint8List bytes, int maxDim (0 = keep full size), int jpegQuality]
Uint8List _compressForUpload(List<dynamic> args) {
  final input = args[0] as Uint8List;
  final maxDim = args[1] as int;
  final quality = args[2] as int;

  final decoded = imglib.decodeImage(input);
  if (decoded == null) return input;

  var resized = decoded;
  if (maxDim > 0 && (decoded.width > maxDim || decoded.height > maxDim)) {
    resized = decoded.width >= decoded.height
        ? imglib.copyResize(decoded,
            width: maxDim, interpolation: imglib.Interpolation.cubic)
        : imglib.copyResize(decoded,
            height: maxDim, interpolation: imglib.Interpolation.cubic);
  }

  return Uint8List.fromList(imglib.encodeJpg(resized, quality: quality));
}

// Returns [videoBytes, firstFrameJpeg?]. The first frame is uploaded next to
// the video so viewers see a picture instantly while the video loads.
Future<List<Uint8List?>> _processVideo(
    Uint8List rawBytes, int index, String quality) async {
  File? tempInputFile;
  Uint8List? thumb;
  Uint8List outBytes = rawBytes;
  try {
    final tempDir = await getTemporaryDirectory();
    tempInputFile = File(
      '${tempDir.path}/story_draft_${DateTime.now().microsecondsSinceEpoch}_$index.mp4',
    );
    await tempInputFile.writeAsBytes(rawBytes);

    // Thumbnail and compression run at the same time.
    final thumbFuture = VideoThumbnail.thumbnailData(
      video: tempInputFile.path,
      imageFormat: ImageFormat.JPEG,
      maxWidth: 720,
      quality: 75,
    ).catchError((_) => null);

    // Original: no re-encoding. Standard/HD: fast hardware encode to a
    // phone-sized video (WhatsApp-like), which is what makes upload quick.
    if (quality != 'original') {
      final response = await LightCompressor().compressVideo(
        path: tempInputFile.path,
        videoQuality:
            quality == 'hd' ? VideoQuality.medium : VideoQuality.low,
        isMinBitrateCheckEnabled: false,
        video: Video(
          videoName: 'story_${DateTime.now().microsecondsSinceEpoch}.mp4',
        ),
        android: AndroidConfig(isSharedStorage: false, saveAt: SaveAt.Movies),
        ios: IOSConfig(saveInGallery: false),
      );

      if (response is OnSuccess) {
        final compressedFile = File(response.destinationPath);
        final compressed = await compressedFile.readAsBytes();
        // Keep whichever is smaller.
        if (compressed.isNotEmpty && compressed.length < rawBytes.length) {
          outBytes = compressed;
        }
        unawaited(compressedFile.delete().catchError((_) => compressedFile));
      }
    }
    thumb = await thumbFuture;
  } catch (_) {
    outBytes = rawBytes;
  } finally {
    if (tempInputFile != null) {
      unawaited(tempInputFile.delete().catchError((_) => tempInputFile!));
    }
  }
  return [outBytes, thumb];
}

/// Videos are compressed and uploaded as soon as they are added to the
/// draft (while the user writes a caption), so Post is near-instant.
/// Key: the draft's base64 video. Value: the uploaded video's public URL.
final Map<String, Future<String?>> _videoPrep = {};

String _prepKey(String base64Video) =>
    '${base64Video.length}:${base64Video.hashCode}';

const _maxVideoBytes = 50 * 1024 * 1024; // storage upload limit

final Map<String, String> _prepErrors = {};

// iPhone videos are usually QuickTime (.mov); upload them as what they are.
bool _isQuickTime(Uint8List b) =>
    b.length > 12 &&
    b[4] == 0x66 && b[5] == 0x74 && b[6] == 0x79 && b[7] == 0x70 &&
    b[8] == 0x71 && b[9] == 0x74;

Future<String?> _uploadVideo(String base64Video, String quality) async {
  final rawBytes = base64Decode(base64Video);
  if (rawBytes.isEmpty) return null;
  final processed = kIsWeb
      ? <Uint8List?>[rawBytes, null] // browsers cannot re-encode video
      : await _processVideo(rawBytes, 0, quality);
  final bytes = processed[0] ?? rawBytes;
  final thumb = processed[1];
  if (bytes.length > _maxVideoBytes) {
    throw Exception(
        'This video is too large to post (over 50 MB). Trim it and try again.');
  }
  final mov = _isQuickTime(bytes);
  final baseName =
      '${DateTime.now().millisecondsSinceEpoch}_${_prepKey(base64Video).hashCode.abs()}';
  final path = 'status_media/$baseName.${mov ? 'mov' : 'mp4'}';
  final bucket = SupaFlow.client.storage.from('chat-media');
  await Future.wait([
    _uploadWithRetry(
        () => bucket.uploadBinary(path, bytes,
            fileOptions: FileOptions(
                upsert: true,
                contentType: mov ? 'video/quicktime' : 'video/mp4')),
        bytes.length),
    if (thumb != null && thumb.isNotEmpty)
      bucket
          .uploadBinary('status_media/${baseName}_thumb.jpg', thumb,
              fileOptions: const FileOptions(
                  upsert: true, contentType: 'image/jpeg'))
          .catchError((_) => ''),
  ]);
  return bucket.getPublicUrl(path);
}

/// Uploads can drop on a weak connection (Safari reports "Load failed").
/// Try up to 3 times, then explain in plain words.
Future<T> _uploadWithRetry<T>(Future<T> Function() run, int size) async {
  Object? last;
  for (var attempt = 0; attempt < 3; attempt++) {
    try {
      return await run();
    } catch (e) {
      last = e;
      final t = e.toString().toLowerCase();
      // Not a connection problem (e.g. too large, not allowed): stop now.
      if (t.contains('payload too large') ||
          t.contains('exceeded the maximum') ||
          t.contains('413') ||
          t.contains('mime type')) {
        break;
      }
      await Future.delayed(Duration(seconds: 2 * (attempt + 1)));
    }
  }
  final t = '$last'.toLowerCase();
  final mb = (size / (1024 * 1024)).toStringAsFixed(1);
  if (t.contains('load failed') ||
      t.contains('failed to fetch') ||
      t.contains('clientexception') ||
      t.contains('socket') ||
      t.contains('connection')) {
    throw Exception(
        'Could not upload this video ($mb MB). Check your connection, or trim the video, and try again.');
  }
  if (t.contains('413') || t.contains('too large') || t.contains('maximum')) {
    throw Exception(
        'This video ($mb MB) is larger than the upload limit. Trim it and try again.');
  }
  throw last ?? Exception('Upload failed');
}

/// Starts compressing + uploading a draft video in the background.
/// Safe to call more than once for the same video.
Future<void> prepareStoryVideo(String base64Video) async {
  if (base64Video.isEmpty) return;
  final key = _prepKey(base64Video);
  if (_videoPrep.containsKey(key)) return;
  final quality = await mediaQualityPreference('');
  _prepErrors.remove(key);
  _videoPrep[key] = _uploadVideo(base64Video, quality).catchError((e) {
    _videoPrep.remove(key);
    _prepErrors[key] = serverErrorText(e);
    return null;
  });
}

void _toast(String text, {Duration duration = const Duration(seconds: 3)}) {
  final ctx = appNavigatorKey.currentContext;
  if (ctx == null) return;
  ScaffoldMessenger.maybeOf(ctx)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), duration: duration));
}

/// A story post still uploading (or failed). Shown as a blurry thumbnail
/// with a spinner in "Your story" until it is posted.
class PendingStoryUpload {
  PendingStoryUpload(this.id, this.preview, this.isVideo);
  final String id;
  Uint8List? preview; // small image to blur; null = plain dark tile
  final bool isVideo;
  bool failed = false;
  Future<void> Function()? retry;
}

class StoryUploads {
  static final ValueNotifier<List<PendingStoryUpload>> pending =
      ValueNotifier<List<PendingStoryUpload>>([]);

  static void _add(PendingStoryUpload p) =>
      pending.value = [...pending.value, p];

  static void _remove(String id) =>
      pending.value = pending.value.where((e) => e.id != id).toList();

  static void _changed() => pending.value = [...pending.value];
}

/// Posts the current story draft. Returns at once (the draft is copied and
/// cleared); uploading continues in the background with a short
/// "Posting story..." / "Story posted" message, like WhatsApp.
Future<void> postStoryDraft(String userId) async {
  final originals = List<String>.from(FFAppState().storyDraftOriginalImages);
  final edited = List<String>.from(FFAppState().storyDraftEditedImages);
  final mediaTypes = List<String>.from(FFAppState().storyDraftMediaTypes);
  final captions = List<String>.from(FFAppState().storyDraftCaptions);
  final carousel = List<bool>.from(FFAppState().storyDraftCarousel);
  final taggedUserIds =
      List<String>.from(FFAppState().pendingStoryTaggedUserIds);
  final durationHours = FFAppState().storyDraftDurationHours;
  final commentsEnabled = FFAppState().storyDraftCommentsEnabled;
  // Mute / trim / rotate / text chosen in the video editor, per video.
  final videoEdits = <int, StoryVideoEdit>{
    for (var i = 0; i < originals.length; i++)
      if (i < mediaTypes.length && mediaTypes[i] == 'video')
        i: StoryVideoEdits.draft(originals[i]),
  };
  StoryVideoEdits.clearDrafts();

  // Clear the draft right away so the user can carry on.
  FFAppState().storyDraftOriginalImages = [];
  FFAppState().storyDraftEditedImages = [];
  FFAppState().storyDraftMediaTypes = [];
  FFAppState().storyDraftCaptions = [];
  FFAppState().storyDraftCarousel = [];
  FFAppState().storyDraftEditingIndex = -1;
  // Next story starts again from the default in Story Settings (a
  // duration picked for this story only applied to this story).
  unawaited(resetStoryDraftDuration());
  FFAppState().storyDraftCommentsEnabled = true;
  FFAppState().pendingStoryTaggedUserIds = [];
  FFAppState().pendingStoryImagePaths = [];
  FFAppState().pendingWebStoryImages = [];

  if (originals.isEmpty) return;
  final hasVideo = mediaTypes.contains('video');
  if (hasVideo) {
    _toast('Posting story...', duration: const Duration(seconds: 2));
  }

  unawaited(() async {
    var posted = 0;
    String? lastError;
    try {
      final quality = await mediaQualityPreference('');
      final maxDim =
          quality == 'original' ? 0 : (quality == 'hd' ? 2560 : 1280);
      final jpegQuality =
          quality == 'original' ? 100 : (quality == 'hd' ? 92 : 82);

      final carouselCount = originals
          .asMap()
          .entries
          .where((e) => e.key < carousel.length && carousel[e.key])
          .length;
      final batchId = carouselCount >= 2 ? const Uuid().v4() : '';

      // Kick off every video now (no-op for ones already preparing).
      for (var i = 0; i < originals.length; i++) {
        if (i < mediaTypes.length && mediaTypes[i] == 'video') {
          await prepareStoryVideo(originals[i]);
        }
      }

      // Each post shows straight away in "Your story" as a blurry tile.
      final tiles = <int, PendingStoryUpload>{};
      for (var i = 0; i < originals.length; i++) {
        final useEdited = i < edited.length && edited[i].isNotEmpty;
        final b64 = useEdited ? edited[i] : originals[i];
        if (b64.isEmpty) continue;
        final isVideo = i < mediaTypes.length && mediaTypes[i] == 'video';
        Uint8List? preview;
        if (!isVideo) {
          try {
            preview = await compute(
                _compressForUpload, <dynamic>[base64Decode(b64), 160, 50]);
          } catch (_) {}
        }
        final t = PendingStoryUpload(
            '${DateTime.now().microsecondsSinceEpoch}_$i', preview, isVideo);
        tiles[i] = t;
        StoryUploads._add(t);
      }

      Future<bool> postOne(int i) async {
        try {
          final useEdited = i < edited.length && edited[i].isNotEmpty;
          final base64Str = useEdited ? edited[i] : originals[i];
          if (base64Str.isEmpty) return false;

          final mediaType = i < mediaTypes.length ? mediaTypes[i] : 'image';
          final caption = i < captions.length ? captions[i] : '';
          final isInCarousel = i < carousel.length && carousel[i];

          String url;
          if (mediaType == 'video') {
            final key = _prepKey(originals[i]);
            final prepared = await (_videoPrep[key] ??
                _uploadVideo(originals[i], quality));
            _videoPrep.remove(key);
            final prepError = _prepErrors.remove(key);
            if (prepared == null || prepared.isEmpty) {
              if (prepError != null) lastError = prepError;
              return false;
            }
            url = prepared;
          } else {
            final rawBytes = base64Decode(base64Str);
            if (rawBytes.isEmpty) return false;
            final bytes = await compute(
                _compressForUpload, <dynamic>[rawBytes, maxDim, jpegQuality]);
            final path =
                'status_media/${DateTime.now().millisecondsSinceEpoch}_$i.jpg';
            await SupaFlow.client.storage.from('chat-media').uploadBinary(
                  path,
                  bytes,
                  fileOptions: const FileOptions(
                      upsert: true, contentType: 'image/jpeg'),
                );
            url = SupaFlow.client.storage.from('chat-media').getPublicUrl(path);
          }

          final newStatusId = await postStory(
            userId,
            url,
            mediaType,
            caption,
            '',
            taggedUserIds,
            0,
            durationHours,
            isInCarousel ? batchId : '',
          );
          posted++;
          final edit = videoEdits[i];
          if (edit != null && !edit.isEmpty && newStatusId.isNotEmpty) {
            try {
              await SupaFlow.client
                  .from('statuses')
                  .update({'media_edits': edit.toJson()}).eq('id', newStatusId);
            } catch (_) {}
          }
          if (!commentsEnabled && newStatusId.isNotEmpty) {
            try {
              await SupaFlow.client
                  .from('statuses')
                  .update({'comments_enabled': false}).eq('id', newStatusId);
            } catch (_) {}
          }
          // Swap the blurry tile for the real post.
          try {
            FFAppState().myStoryGroup = await getMyStories(userId);
          } catch (_) {}
          return true;
        } catch (e) {
          lastError = serverErrorText(e);
          return false;
        }
      }

      for (final i in tiles.keys.toList()) {
        final t = tiles[i]!;
        if (await postOne(i)) {
          StoryUploads._remove(t.id);
        } else {
          // Stays in "Your story" with "Tap to retry".
          t.failed = true;
          t.retry = () async {
            t.failed = false;
            StoryUploads._changed();
            if (await postOne(i)) {
              StoryUploads._remove(t.id);
              _toast('Story posted');
            } else {
              t.failed = true;
              StoryUploads._changed();
              _toast(lastError ?? 'Could not post. Check your connection and try again.');
            }
          };
          StoryUploads._changed();
        }
      }
    } catch (_) {}
    if (hasVideo || posted == 0) {
      _toast(
        posted > 0
            ? 'Story posted'
            : (lastError ??
                'Could not post your story. Check your connection and try again.'),
        duration: Duration(seconds: posted > 0 ? 3 : 5),
      );
    }
  }());
}
// Set your action name, define your arguments and return parameter,
// and then add the boilerplate code using the `</>` button on the right!
