/// Names and the saving interface of the development export (18.4, 15.7).
///
/// The export is a golden-vector JSON text made by `GameSession.exportJson`. The
/// browser implementation lives in `player/browser_download.dart`; it is built
/// only in a development build, so a release build carries none of it.
library;

/// Saves a recording the player asked for, as a file download. Nothing is kept
/// in the browser.
abstract interface class RecordingSaver {
  /// Offers [json] to the player as the file [fileName].
  void save({required String fileName, required String json});
}

final RegExp _notSlug = RegExp('[^a-z0-9]+');

/// The vector name of a recording of the song [title]: `recording-` and the
/// title in lowercase letters and digits separated by single hyphens, the form
/// `vector.schema.json` requires. A title with none of them gives
/// `recording-play`.
String recordingName(String title) {
  final slug = title
      .toLowerCase()
      .replaceAll(_notSlug, '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return slug.isEmpty ? 'recording-play' : 'recording-$slug';
}

/// The file name of the recording called [name].
String recordingFileName(String name) => '$name.json';
