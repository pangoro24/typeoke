import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_es.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('es'),
  ];

  /// No description provided for @appTitle.
  ///
  /// In en, this message translates to:
  /// **'Typeoke'**
  String get appTitle;

  /// No description provided for @songListTitle.
  ///
  /// In en, this message translates to:
  /// **'Songs'**
  String get songListTitle;

  /// No description provided for @songListIntro.
  ///
  /// In en, this message translates to:
  /// **'Choose a song to play.'**
  String get songListIntro;

  /// No description provided for @languageLabel.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get languageLabel;

  /// No description provided for @languageEnglish.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get languageEnglish;

  /// No description provided for @languageSpanish.
  ///
  /// In en, this message translates to:
  /// **'Español'**
  String get languageSpanish;

  /// No description provided for @reduceMotion.
  ///
  /// In en, this message translates to:
  /// **'Reduce motion'**
  String get reduceMotion;

  /// No description provided for @reduceMotionSystem.
  ///
  /// In en, this message translates to:
  /// **'Your system asks for less motion.'**
  String get reduceMotionSystem;

  /// No description provided for @deviceNotice.
  ///
  /// In en, this message translates to:
  /// **'Typeoke works best on a computer with a physical keyboard and a window of at least 1280 x 720.'**
  String get deviceNotice;

  /// No description provided for @continueAnyway.
  ///
  /// In en, this message translates to:
  /// **'Continue anyway'**
  String get continueAnyway;

  /// No description provided for @songLanguageEn.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get songLanguageEn;

  /// No description provided for @songLanguageEs.
  ///
  /// In en, this message translates to:
  /// **'Spanish'**
  String get songLanguageEs;

  /// No description provided for @loadingSongs.
  ///
  /// In en, this message translates to:
  /// **'Loading songs…'**
  String get loadingSongs;

  /// No description provided for @noSongs.
  ///
  /// In en, this message translates to:
  /// **'No songs found.'**
  String get noSongs;

  /// No description provided for @songsLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'The songs could not be loaded.'**
  String get songsLoadFailed;

  /// No description provided for @songUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Unavailable'**
  String get songUnavailable;

  /// No description provided for @fieldTitle.
  ///
  /// In en, this message translates to:
  /// **'title'**
  String get fieldTitle;

  /// No description provided for @fieldLanguage.
  ///
  /// In en, this message translates to:
  /// **'language'**
  String get fieldLanguage;

  /// No description provided for @fieldDuration.
  ///
  /// In en, this message translates to:
  /// **'duration'**
  String get fieldDuration;

  /// No description provided for @fieldVideoId.
  ///
  /// In en, this message translates to:
  /// **'video id'**
  String get fieldVideoId;

  /// No description provided for @fieldLines.
  ///
  /// In en, this message translates to:
  /// **'lines'**
  String get fieldLines;

  /// No description provided for @fieldWords.
  ///
  /// In en, this message translates to:
  /// **'words'**
  String get fieldWords;

  /// No description provided for @fieldText.
  ///
  /// In en, this message translates to:
  /// **'text'**
  String get fieldText;

  /// No description provided for @fieldStart.
  ///
  /// In en, this message translates to:
  /// **'start'**
  String get fieldStart;

  /// No description provided for @fieldEnd.
  ///
  /// In en, this message translates to:
  /// **'end'**
  String get fieldEnd;

  /// No description provided for @fieldExpectedTime.
  ///
  /// In en, this message translates to:
  /// **'expected time'**
  String get fieldExpectedTime;

  /// No description provided for @fixtureUnreadable.
  ///
  /// In en, this message translates to:
  /// **'The file could not be read.'**
  String get fixtureUnreadable;

  /// No description provided for @fixtureNotJsonObject.
  ///
  /// In en, this message translates to:
  /// **'The file is not a song file.'**
  String get fixtureNotJsonObject;

  /// No description provided for @fixtureMissingField.
  ///
  /// In en, this message translates to:
  /// **'A required field is missing: {detail}.'**
  String fixtureMissingField(String detail);

  /// No description provided for @fixtureWrongType.
  ///
  /// In en, this message translates to:
  /// **'A field has the wrong type: {detail}.'**
  String fixtureWrongType(String detail);

  /// No description provided for @fixtureUnsupportedLanguage.
  ///
  /// In en, this message translates to:
  /// **'The language is not supported: {detail}.'**
  String fixtureUnsupportedLanguage(String detail);

  /// No description provided for @fixtureDurationOutOfRange.
  ///
  /// In en, this message translates to:
  /// **'The duration must be between 1 and 300 seconds.'**
  String get fixtureDurationOutOfRange;

  /// No description provided for @fixtureInvalidVideoId.
  ///
  /// In en, this message translates to:
  /// **'The video id is not valid.'**
  String get fixtureInvalidVideoId;

  /// No description provided for @fixtureTimeOutOfRange.
  ///
  /// In en, this message translates to:
  /// **'A time is out of range: {detail}.'**
  String fixtureTimeOutOfRange(String detail);

  /// No description provided for @fixtureTimesNotIncreasing.
  ///
  /// In en, this message translates to:
  /// **'The times do not increase: {detail}.'**
  String fixtureTimesNotIncreasing(String detail);

  /// No description provided for @fixtureTimeBeyondDuration.
  ///
  /// In en, this message translates to:
  /// **'A time is after the end of the song: {detail}.'**
  String fixtureTimeBeyondDuration(String detail);

  /// No description provided for @fixtureWordWithoutTime.
  ///
  /// In en, this message translates to:
  /// **'A word has no time: {detail}.'**
  String fixtureWordWithoutTime(String detail);

  /// No description provided for @fixtureTimeOnUnscorableWord.
  ///
  /// In en, this message translates to:
  /// **'A word with no letters has a time: {detail}.'**
  String fixtureTimeOnUnscorableWord(String detail);

  /// No description provided for @optionsTitle.
  ///
  /// In en, this message translates to:
  /// **'Word comparison'**
  String get optionsTitle;

  /// No description provided for @optionIgnoreAccents.
  ///
  /// In en, this message translates to:
  /// **'Ignore accents'**
  String get optionIgnoreAccents;

  /// No description provided for @optionIgnoreCase.
  ///
  /// In en, this message translates to:
  /// **'Ignore letter case'**
  String get optionIgnoreCase;

  /// No description provided for @optionOn.
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get optionOn;

  /// No description provided for @optionOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get optionOff;

  /// No description provided for @optionsEditableHelp.
  ///
  /// In en, this message translates to:
  /// **'You can change these until the song starts.'**
  String get optionsEditableHelp;

  /// No description provided for @optionsLockedHelp.
  ///
  /// In en, this message translates to:
  /// **'Fixed for this play.'**
  String get optionsLockedHelp;

  /// No description provided for @resultsOptionsUsed.
  ///
  /// In en, this message translates to:
  /// **'Options used'**
  String get resultsOptionsUsed;

  /// No description provided for @resultsOptionValue.
  ///
  /// In en, this message translates to:
  /// **'{option}: {state}'**
  String resultsOptionValue(String option, String state);

  /// No description provided for @gameHeading.
  ///
  /// In en, this message translates to:
  /// **'{title} - {language}'**
  String gameHeading(String title, String language);

  /// No description provided for @gamePageTitle.
  ///
  /// In en, this message translates to:
  /// **'{title} - Typeoke'**
  String gamePageTitle(String title);

  /// No description provided for @backToSongs.
  ///
  /// In en, this message translates to:
  /// **'Back to songs'**
  String get backToSongs;

  /// No description provided for @playerLabel.
  ///
  /// In en, this message translates to:
  /// **'YouTube player'**
  String get playerLabel;

  /// No description provided for @start.
  ///
  /// In en, this message translates to:
  /// **'Start'**
  String get start;

  /// No description provided for @loadingPlayer.
  ///
  /// In en, this message translates to:
  /// **'Loading the player…'**
  String get loadingPlayer;

  /// No description provided for @hudScore.
  ///
  /// In en, this message translates to:
  /// **'Score'**
  String get hudScore;

  /// No description provided for @hudCombo.
  ///
  /// In en, this message translates to:
  /// **'Combo'**
  String get hudCombo;

  /// No description provided for @hudComboValue.
  ///
  /// In en, this message translates to:
  /// **'{count} x{multiplier}'**
  String hudComboValue(String count, String multiplier);

  /// No description provided for @hudAccuracy.
  ///
  /// In en, this message translates to:
  /// **'Accuracy'**
  String get hudAccuracy;

  /// No description provided for @hudNoValue.
  ///
  /// In en, this message translates to:
  /// **'–'**
  String get hudNoValue;

  /// No description provided for @lyricsLabel.
  ///
  /// In en, this message translates to:
  /// **'Lyrics'**
  String get lyricsLabel;

  /// No description provided for @errorTitle.
  ///
  /// In en, this message translates to:
  /// **'This video cannot be played.'**
  String get errorTitle;

  /// No description provided for @errorInvalidVideoId.
  ///
  /// In en, this message translates to:
  /// **'The video id of this song is not valid.'**
  String get errorInvalidVideoId;

  /// No description provided for @errorVideoNotFound.
  ///
  /// In en, this message translates to:
  /// **'The video was not found or is private.'**
  String get errorVideoNotFound;

  /// No description provided for @errorNotEmbeddable.
  ///
  /// In en, this message translates to:
  /// **'The video is unavailable or the owner does not allow playing it on other sites.'**
  String get errorNotEmbeddable;

  /// No description provided for @errorPlaybackError.
  ///
  /// In en, this message translates to:
  /// **'The video stopped because of a playback error.'**
  String get errorPlaybackError;

  /// No description provided for @errorPlayerNotLoaded.
  ///
  /// In en, this message translates to:
  /// **'The player could not be loaded. Check your internet connection.'**
  String get errorPlayerNotLoaded;

  /// No description provided for @errorGameFailed.
  ///
  /// In en, this message translates to:
  /// **'The game stopped because of an internal problem.'**
  String get errorGameFailed;

  /// No description provided for @errorNoPlay.
  ///
  /// In en, this message translates to:
  /// **'No play was recorded.'**
  String get errorNoPlay;

  /// No description provided for @typingAreaLabel.
  ///
  /// In en, this message translates to:
  /// **'Typing area'**
  String get typingAreaLabel;

  /// No description provided for @typingHint.
  ///
  /// In en, this message translates to:
  /// **'Type the highlighted word, then press Space or Enter.'**
  String get typingHint;

  /// No description provided for @typingHintReady.
  ///
  /// In en, this message translates to:
  /// **'Press Start, then type here.'**
  String get typingHintReady;

  /// No description provided for @noticeKeyboardLost.
  ///
  /// In en, this message translates to:
  /// **'The typing area lost the keyboard. Click here, or press Tab until it is selected, to keep typing.'**
  String get noticeKeyboardLost;

  /// No description provided for @lineNotYet.
  ///
  /// In en, this message translates to:
  /// **'Not yet'**
  String get lineNotYet;

  /// No description provided for @wordLockedLabel.
  ///
  /// In en, this message translates to:
  /// **'Current word, wait for the line to start'**
  String get wordLockedLabel;

  /// No description provided for @wordCurrentLabel.
  ///
  /// In en, this message translates to:
  /// **'Current word'**
  String get wordCurrentLabel;

  /// No description provided for @tierPerfect.
  ///
  /// In en, this message translates to:
  /// **'PERFECT'**
  String get tierPerfect;

  /// No description provided for @tierGreat.
  ///
  /// In en, this message translates to:
  /// **'GREAT'**
  String get tierGreat;

  /// No description provided for @tierGood.
  ///
  /// In en, this message translates to:
  /// **'GOOD'**
  String get tierGood;

  /// No description provided for @tierOk.
  ///
  /// In en, this message translates to:
  /// **'OK'**
  String get tierOk;

  /// No description provided for @tierEarly.
  ///
  /// In en, this message translates to:
  /// **'EARLY'**
  String get tierEarly;

  /// No description provided for @tierMiss.
  ///
  /// In en, this message translates to:
  /// **'MISS'**
  String get tierMiss;

  /// No description provided for @resume.
  ///
  /// In en, this message translates to:
  /// **'Resume'**
  String get resume;

  /// No description provided for @noticePaused.
  ///
  /// In en, this message translates to:
  /// **'Paused. Press Resume or play the video to continue.'**
  String get noticePaused;

  /// No description provided for @noticePausedHidden.
  ///
  /// In en, this message translates to:
  /// **'Paused because you left the tab. Press Resume to continue.'**
  String get noticePausedHidden;

  /// No description provided for @noticeBuffering.
  ///
  /// In en, this message translates to:
  /// **'Loading the video… The game waits.'**
  String get noticeBuffering;

  /// No description provided for @noticeSeeked.
  ///
  /// In en, this message translates to:
  /// **'You jumped in the video, so this play will not be eligible for leaderboards.'**
  String get noticeSeeked;

  /// No description provided for @resultsTitle.
  ///
  /// In en, this message translates to:
  /// **'Results'**
  String get resultsTitle;

  /// No description provided for @resultsScore.
  ///
  /// In en, this message translates to:
  /// **'Score'**
  String get resultsScore;

  /// No description provided for @resultsRank.
  ///
  /// In en, this message translates to:
  /// **'Rank'**
  String get resultsRank;

  /// No description provided for @resultsAccuracy.
  ///
  /// In en, this message translates to:
  /// **'Accuracy'**
  String get resultsAccuracy;

  /// No description provided for @resultsHitRate.
  ///
  /// In en, this message translates to:
  /// **'Hit rate'**
  String get resultsHitRate;

  /// No description provided for @resultsBestCombo.
  ///
  /// In en, this message translates to:
  /// **'Best combo'**
  String get resultsBestCombo;

  /// No description provided for @resultsSeeked.
  ///
  /// In en, this message translates to:
  /// **'Not eligible for leaderboards: you jumped in the video.'**
  String get resultsSeeked;

  /// No description provided for @resultsBreakdown.
  ///
  /// In en, this message translates to:
  /// **'Line by line'**
  String get resultsBreakdown;

  /// No description provided for @resultsLine.
  ///
  /// In en, this message translates to:
  /// **'Line {number}'**
  String resultsLine(String number);

  /// No description provided for @resultsLinePoints.
  ///
  /// In en, this message translates to:
  /// **'{points} points'**
  String resultsLinePoints(String points);

  /// No description provided for @resultsLineBonus.
  ///
  /// In en, this message translates to:
  /// **'+{bonus} line bonus'**
  String resultsLineBonus(String bonus);

  /// No description provided for @playAgain.
  ///
  /// In en, this message translates to:
  /// **'Play again'**
  String get playAgain;

  /// No description provided for @exportRecording.
  ///
  /// In en, this message translates to:
  /// **'Export recording'**
  String get exportRecording;

  /// No description provided for @exportDone.
  ///
  /// In en, this message translates to:
  /// **'Recording exported.'**
  String get exportDone;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'es'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'es':
      return AppLocalizationsEs();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
