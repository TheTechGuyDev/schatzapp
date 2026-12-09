// Saves or opens a chat document under its real file name.
// In the browser it downloads the file as "Report.pdf" instead of showing
// the storage link; on phones it returns false so the caller opens it.
export 'named_file_opener_io.dart'
    if (dart.library.js_interop) 'named_file_opener_web.dart';
