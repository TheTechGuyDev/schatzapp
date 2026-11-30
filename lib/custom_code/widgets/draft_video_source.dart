// Picks the right way to play a draft video from raw bytes:
// a temp file on Android/iOS, a Blob URL in the browser.
export 'draft_video_source_io.dart'
    if (dart.library.js_interop) 'draft_video_source_web.dart';
