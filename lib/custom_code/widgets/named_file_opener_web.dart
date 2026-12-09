import 'dart:js_interop';

import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

String _mimeFor(String name) {
  final n = name.toLowerCase();
  if (n.endsWith('.pdf')) return 'application/pdf';
  if (n.endsWith('.png')) return 'image/png';
  if (n.endsWith('.jpg') || n.endsWith('.jpeg')) return 'image/jpeg';
  if (n.endsWith('.gif')) return 'image/gif';
  if (n.endsWith('.webp')) return 'image/webp';
  if (n.endsWith('.txt')) return 'text/plain';
  if (n.endsWith('.csv')) return 'text/csv';
  if (n.endsWith('.doc')) return 'application/msword';
  if (n.endsWith('.docx')) {
    return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
  }
  if (n.endsWith('.xls')) return 'application/vnd.ms-excel';
  if (n.endsWith('.xlsx')) {
    return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
  }
  if (n.endsWith('.ppt')) return 'application/vnd.ms-powerpoint';
  if (n.endsWith('.pptx')) {
    return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
  }
  if (n.endsWith('.zip')) return 'application/zip';
  return 'application/octet-stream';
}

/// Downloads the file and hands it to the browser with its real name.
Future<bool> openNamedFile(String url, String name) async {
  final fileName = name.trim().isEmpty ? 'document' : name.trim();
  try {
    final res = await http.get(Uri.parse(url));
    if (res.statusCode < 200 || res.statusCode >= 300) return false;
    final blob = web.Blob(
      [res.bodyBytes.toJS].toJS,
      web.BlobPropertyBag(type: _mimeFor(fileName)),
    );
    final objectUrl = web.URL.createObjectURL(blob);
    final a = web.HTMLAnchorElement()
      ..href = objectUrl
      ..download = fileName
      ..style.display = 'none';
    web.document.body?.append(a);
    a.click();
    a.remove();
    Future.delayed(const Duration(minutes: 1),
        () => web.URL.revokeObjectURL(objectUrl));
    return true;
  } catch (_) {
    return false;
  }
}
