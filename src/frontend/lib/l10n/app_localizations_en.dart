// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Typeoke';

  @override
  String get songListTitle => 'Songs';

  @override
  String get songListIntro => 'Choose a song to play.';

  @override
  String get languageLabel => 'Language';

  @override
  String get languageEnglish => 'English';

  @override
  String get languageSpanish => 'Español';

  @override
  String get reduceMotion => 'Reduce motion';

  @override
  String get reduceMotionSystem => 'Your system asks for less motion.';

  @override
  String get deviceNotice =>
      'Typeoke works best on a computer with a physical keyboard and a window of at least 1280 x 720.';

  @override
  String get continueAnyway => 'Continue anyway';

  @override
  String get songLanguageEn => 'English';

  @override
  String get songLanguageEs => 'Spanish';

  @override
  String get loadingSongs => 'Loading songs…';

  @override
  String get noSongs => 'No songs found.';

  @override
  String get songsLoadFailed => 'The songs could not be loaded.';

  @override
  String get songUnavailable => 'Unavailable';

  @override
  String get fieldTitle => 'title';

  @override
  String get fieldLanguage => 'language';

  @override
  String get fieldDuration => 'duration';

  @override
  String get fieldVideoId => 'video id';

  @override
  String get fieldLines => 'lines';

  @override
  String get fieldWords => 'words';

  @override
  String get fieldText => 'text';

  @override
  String get fieldStart => 'start';

  @override
  String get fieldEnd => 'end';

  @override
  String get fieldExpectedTime => 'expected time';

  @override
  String get fixtureUnreadable => 'The file could not be read.';

  @override
  String get fixtureNotJsonObject => 'The file is not a song file.';

  @override
  String fixtureMissingField(String detail) {
    return 'A required field is missing: $detail.';
  }

  @override
  String fixtureWrongType(String detail) {
    return 'A field has the wrong type: $detail.';
  }

  @override
  String fixtureUnsupportedLanguage(String detail) {
    return 'The language is not supported: $detail.';
  }

  @override
  String get fixtureDurationOutOfRange =>
      'The duration must be between 1 and 300 seconds.';

  @override
  String get fixtureInvalidVideoId => 'The video id is not valid.';

  @override
  String fixtureTimeOutOfRange(String detail) {
    return 'A time is out of range: $detail.';
  }

  @override
  String fixtureTimesNotIncreasing(String detail) {
    return 'The times do not increase: $detail.';
  }

  @override
  String fixtureTimeBeyondDuration(String detail) {
    return 'A time is after the end of the song: $detail.';
  }

  @override
  String fixtureWordWithoutTime(String detail) {
    return 'A word has no time: $detail.';
  }

  @override
  String fixtureTimeOnUnscorableWord(String detail) {
    return 'A word with no letters has a time: $detail.';
  }

  @override
  String get optionsTitle => 'Word comparison';

  @override
  String get optionIgnoreAccents => 'Ignore accents';

  @override
  String get optionIgnoreCase => 'Ignore letter case';

  @override
  String get optionOn => 'On';

  @override
  String get optionOff => 'Off';

  @override
  String get optionsEditableHelp =>
      'You can change these until the song starts.';

  @override
  String get optionsLockedHelp => 'Fixed for this play.';

  @override
  String get resultsOptionsUsed => 'Options used';

  @override
  String resultsOptionValue(String option, String state) {
    return '$option: $state';
  }

  @override
  String gameHeading(String title, String language) {
    return '$title - $language';
  }

  @override
  String gamePageTitle(String title) {
    return '$title - Typeoke';
  }

  @override
  String get backToSongs => 'Back to songs';

  @override
  String get playerLabel => 'YouTube player';

  @override
  String get start => 'Start';

  @override
  String get loadingPlayer => 'Loading the player…';

  @override
  String get hudScore => 'Score';

  @override
  String get hudCombo => 'Combo';

  @override
  String hudComboValue(String count, String multiplier) {
    return '$count x$multiplier';
  }

  @override
  String get hudAccuracy => 'Accuracy';

  @override
  String get hudNoValue => '–';

  @override
  String get lyricsLabel => 'Lyrics';

  @override
  String get errorTitle => 'This video cannot be played.';

  @override
  String get errorInvalidVideoId => 'The video id of this song is not valid.';

  @override
  String get errorVideoNotFound => 'The video was not found or is private.';

  @override
  String get errorNotEmbeddable =>
      'The video is unavailable or the owner does not allow playing it on other sites.';

  @override
  String get errorPlaybackError =>
      'The video stopped because of a playback error.';

  @override
  String get errorPlayerNotLoaded =>
      'The player could not be loaded. Check your internet connection.';

  @override
  String get errorGameFailed =>
      'The game stopped because of an internal problem.';

  @override
  String get errorNoPlay => 'No play was recorded.';

  @override
  String get typingAreaLabel => 'Typing area';

  @override
  String get typingHint =>
      'Type the highlighted word, then press Space or Enter.';

  @override
  String get typingHintReady => 'Press Start, then type here.';

  @override
  String get noticeKeyboardLost =>
      'The typing area lost the keyboard. Click here, or press Tab until it is selected, to keep typing.';

  @override
  String get lineNotYet => 'Not yet';

  @override
  String get wordLockedLabel => 'Current word, wait for the line to start';

  @override
  String get wordCurrentLabel => 'Current word';

  @override
  String get tierPerfect => 'PERFECT';

  @override
  String get tierGreat => 'GREAT';

  @override
  String get tierGood => 'GOOD';

  @override
  String get tierOk => 'OK';

  @override
  String get tierEarly => 'EARLY';

  @override
  String get tierMiss => 'MISS';

  @override
  String get resume => 'Resume';

  @override
  String get noticePaused =>
      'Paused. Press Resume or play the video to continue.';

  @override
  String get noticePausedHidden =>
      'Paused because you left the tab. Press Resume to continue.';

  @override
  String get noticeBuffering => 'Loading the video… The game waits.';

  @override
  String get noticeSeeked =>
      'You jumped in the video, so this play will not be eligible for leaderboards.';

  @override
  String get resultsTitle => 'Results';

  @override
  String get resultsScore => 'Score';

  @override
  String get resultsRank => 'Rank';

  @override
  String get resultsAccuracy => 'Accuracy';

  @override
  String get resultsHitRate => 'Hit rate';

  @override
  String get resultsBestCombo => 'Best combo';

  @override
  String get resultsSeeked =>
      'Not eligible for leaderboards: you jumped in the video.';

  @override
  String get resultsBreakdown => 'Line by line';

  @override
  String resultsLine(String number) {
    return 'Line $number';
  }

  @override
  String resultsLinePoints(String points) {
    return '$points points';
  }

  @override
  String resultsLineBonus(String bonus) {
    return '+$bonus line bonus';
  }

  @override
  String get playAgain => 'Play again';

  @override
  String get exportRecording => 'Export recording';

  @override
  String get exportDone => 'Recording exported.';
}
