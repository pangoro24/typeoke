/// The development export as a browser file download (15.7, 18.4).
///
/// Browser only (`package:web`). The file is built in memory, offered once
/// through a temporary link the player's click triggers, and released soon
/// after;
/// nothing is stored in the browser. Only `main.dart` creates it, and only in a
/// development build.
library;

import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../game/recording_export.dart';

/// Saves a recording through a download of the browser.
class BrowserRecordingSaver implements RecordingSaver {
  @override
  void save({required String fileName, required String json}) {
    final blob = web.Blob(
      [json.toJS].toJS,
      web.BlobPropertyBag(type: 'application/json'),
    );
    final url = web.URL.createObjectURL(blob);
    final link = web.HTMLAnchorElement()
      ..href = url
      ..download = fileName;
    web.document.body!.append(link);
    link.click();
    link.remove();
    // The browser starts the download after the click; the address is released
    // on a later turn of the event loop.
    Timer(const Duration(seconds: 1), () => web.URL.revokeObjectURL(url));
  }
}
