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
  /// **'Options'**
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
  /// **'The line is sent when it is right. Press Enter to send it with mistakes.'**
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

  /// No description provided for @pageTitle.
  ///
  /// In en, this message translates to:
  /// **'{name} - Typeoke'**
  String pageTitle(String name);

  /// No description provided for @simulatedTitlePrefix.
  ///
  /// In en, this message translates to:
  /// **'[Simulated] '**
  String get simulatedTitlePrefix;

  /// No description provided for @signInTitle.
  ///
  /// In en, this message translates to:
  /// **'Sign in'**
  String get signInTitle;

  /// No description provided for @newPasswordTitle.
  ///
  /// In en, this message translates to:
  /// **'Choose your password'**
  String get newPasswordTitle;

  /// No description provided for @resetTitle.
  ///
  /// In en, this message translates to:
  /// **'Reset password'**
  String get resetTitle;

  /// No description provided for @navPlay.
  ///
  /// In en, this message translates to:
  /// **'Play'**
  String get navPlay;

  /// No description provided for @navHistory.
  ///
  /// In en, this message translates to:
  /// **'History'**
  String get navHistory;

  /// No description provided for @navAccount.
  ///
  /// In en, this message translates to:
  /// **'Account'**
  String get navAccount;

  /// No description provided for @loading.
  ///
  /// In en, this message translates to:
  /// **'Loading…'**
  String get loading;

  /// No description provided for @errorInvalidUrl.
  ///
  /// In en, this message translates to:
  /// **'This is not a YouTube video link. Paste a link like https://youtu.be/…'**
  String get errorInvalidUrl;

  /// No description provided for @configurationErrorTitle.
  ///
  /// In en, this message translates to:
  /// **'This build is not configured'**
  String get configurationErrorTitle;

  /// No description provided for @configurationErrorBody.
  ///
  /// In en, this message translates to:
  /// **'Typeoke cannot reach its server because the settings it was built with are missing or not valid. Rebuild the app with valid values for TYPEOKE_API_URL, TYPEOKE_CLIENT_ID and TYPEOKE_REGION.'**
  String get configurationErrorBody;

  /// No description provided for @simulatedServer.
  ///
  /// In en, this message translates to:
  /// **'Simulated server'**
  String get simulatedServer;

  /// No description provided for @scenarioFreePlaysLeft.
  ///
  /// In en, this message translates to:
  /// **'Free plan, plays left'**
  String get scenarioFreePlaysLeft;

  /// No description provided for @scenarioFreeNoPlays.
  ///
  /// In en, this message translates to:
  /// **'Free plan, no plays left'**
  String get scenarioFreeNoPlays;

  /// No description provided for @scenarioPro30Days.
  ///
  /// In en, this message translates to:
  /// **'Pro plan, 30 days left'**
  String get scenarioPro30Days;

  /// No description provided for @scenarioMaxNearCeiling.
  ///
  /// In en, this message translates to:
  /// **'Max plan, 98 of 100 plays used'**
  String get scenarioMaxNearCeiling;

  /// No description provided for @scenarioFirstSignIn.
  ///
  /// In en, this message translates to:
  /// **'First sign-in with a temporary password'**
  String get scenarioFirstSignIn;

  /// No description provided for @scenarioPasswordReset.
  ///
  /// In en, this message translates to:
  /// **'Password reset required'**
  String get scenarioPasswordReset;

  /// No description provided for @scenarioStartDailyLimit.
  ///
  /// In en, this message translates to:
  /// **'Start refused: daily limit'**
  String get scenarioStartDailyLimit;

  /// No description provided for @scenarioStartSongNotResolved.
  ///
  /// In en, this message translates to:
  /// **'Start refused: song not checked'**
  String get scenarioStartSongNotResolved;

  /// No description provided for @scenarioStartPlanUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Start refused: plan unavailable'**
  String get scenarioStartPlanUnavailable;

  /// No description provided for @scenarioFinishFailsThree.
  ///
  /// In en, this message translates to:
  /// **'Saving the result fails three times'**
  String get scenarioFinishFailsThree;

  /// No description provided for @scenarioFinishTooFast.
  ///
  /// In en, this message translates to:
  /// **'Result rejected: typed too fast'**
  String get scenarioFinishTooFast;

  /// No description provided for @scenarioSignInExpires.
  ///
  /// In en, this message translates to:
  /// **'Sign-in expires during a play'**
  String get scenarioSignInExpires;

  /// No description provided for @scenarioVoucherInvalid.
  ///
  /// In en, this message translates to:
  /// **'Voucher code not valid'**
  String get scenarioVoucherInvalid;

  /// No description provided for @scenarioVoucherAttempts.
  ///
  /// In en, this message translates to:
  /// **'Too many wrong voucher codes'**
  String get scenarioVoucherAttempts;

  /// No description provided for @scenarioVoucherNeedsConfirmation.
  ///
  /// In en, this message translates to:
  /// **'Voucher needs a plan switch confirmation'**
  String get scenarioVoucherNeedsConfirmation;

  /// No description provided for @scenarioDeletionFailsOnce.
  ///
  /// In en, this message translates to:
  /// **'Account deletion fails once'**
  String get scenarioDeletionFailsOnce;

  /// No description provided for @signInInviteOnly.
  ///
  /// In en, this message translates to:
  /// **'Accounts are by invitation only.'**
  String get signInInviteOnly;

  /// No description provided for @emailLabel.
  ///
  /// In en, this message translates to:
  /// **'Email'**
  String get emailLabel;

  /// No description provided for @passwordLabel.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get passwordLabel;

  /// No description provided for @showPassword.
  ///
  /// In en, this message translates to:
  /// **'Show password'**
  String get showPassword;

  /// No description provided for @hidePassword.
  ///
  /// In en, this message translates to:
  /// **'Hide password'**
  String get hidePassword;

  /// No description provided for @signInAction.
  ///
  /// In en, this message translates to:
  /// **'Sign in'**
  String get signInAction;

  /// No description provided for @signingIn.
  ///
  /// In en, this message translates to:
  /// **'Signing in…'**
  String get signingIn;

  /// No description provided for @forgotPassword.
  ///
  /// In en, this message translates to:
  /// **'Forgot password?'**
  String get forgotPassword;

  /// No description provided for @signedOutBanner.
  ///
  /// In en, this message translates to:
  /// **'You signed out.'**
  String get signedOutBanner;

  /// No description provided for @accountDeletedBanner.
  ///
  /// In en, this message translates to:
  /// **'Your account was deleted.'**
  String get accountDeletedBanner;

  /// No description provided for @passwordChangedBanner.
  ///
  /// In en, this message translates to:
  /// **'Password changed. Sign in with your new password.'**
  String get passwordChangedBanner;

  /// No description provided for @signInExpiredBanner.
  ///
  /// In en, this message translates to:
  /// **'Your sign-in expired. Sign in again.'**
  String get signInExpiredBanner;

  /// No description provided for @authWrongCredentials.
  ///
  /// In en, this message translates to:
  /// **'Email or password is incorrect.'**
  String get authWrongCredentials;

  /// No description provided for @authTooManyAttempts.
  ///
  /// In en, this message translates to:
  /// **'Too many attempts. Wait a few minutes and try again.'**
  String get authTooManyAttempts;

  /// No description provided for @authUnreachable.
  ///
  /// In en, this message translates to:
  /// **'Could not reach the sign-in service. Check your connection and try again.'**
  String get authUnreachable;

  /// No description provided for @authServerError.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong on the server. Try again in a few minutes.'**
  String get authServerError;

  /// No description provided for @authPasswordPolicy.
  ///
  /// In en, this message translates to:
  /// **'Use at least 12 characters, with upper and lower case letters, a number and a symbol.'**
  String get authPasswordPolicy;

  /// No description provided for @authPasswordsDoNotMatch.
  ///
  /// In en, this message translates to:
  /// **'The passwords do not match.'**
  String get authPasswordsDoNotMatch;

  /// No description provided for @authTemporaryPasswordExpired.
  ///
  /// In en, this message translates to:
  /// **'Your temporary password expired. Ask the person who invited you for a new one.'**
  String get authTemporaryPasswordExpired;

  /// No description provided for @authStepTookTooLong.
  ///
  /// In en, this message translates to:
  /// **'This step took too long. Sign in again.'**
  String get authStepTookTooLong;

  /// No description provided for @authWrongResetCode.
  ///
  /// In en, this message translates to:
  /// **'This code is not correct. Check the email and try again.'**
  String get authWrongResetCode;

  /// No description provided for @authResetCodeExpired.
  ///
  /// In en, this message translates to:
  /// **'This code expired. Send a new code.'**
  String get authResetCodeExpired;

  /// No description provided for @authResetRequired.
  ///
  /// In en, this message translates to:
  /// **'You need to choose a new password. We sent a code to your email.'**
  String get authResetRequired;

  /// No description provided for @newPasswordIntro.
  ///
  /// In en, this message translates to:
  /// **'Your account has a temporary password. Choose a new one to continue.'**
  String get newPasswordIntro;

  /// No description provided for @newPasswordLabel.
  ///
  /// In en, this message translates to:
  /// **'New password'**
  String get newPasswordLabel;

  /// No description provided for @confirmPasswordLabel.
  ///
  /// In en, this message translates to:
  /// **'Confirm password'**
  String get confirmPasswordLabel;

  /// No description provided for @savePasswordAndSignIn.
  ///
  /// In en, this message translates to:
  /// **'Save password and sign in'**
  String get savePasswordAndSignIn;

  /// No description provided for @savingPassword.
  ///
  /// In en, this message translates to:
  /// **'Saving…'**
  String get savingPassword;

  /// No description provided for @backToSignIn.
  ///
  /// In en, this message translates to:
  /// **'Back to sign in'**
  String get backToSignIn;

  /// No description provided for @sendCode.
  ///
  /// In en, this message translates to:
  /// **'Send code'**
  String get sendCode;

  /// No description provided for @sendingCode.
  ///
  /// In en, this message translates to:
  /// **'Sending…'**
  String get sendingCode;

  /// No description provided for @sendNewCode.
  ///
  /// In en, this message translates to:
  /// **'Send a new code'**
  String get sendNewCode;

  /// No description provided for @codeLabel.
  ///
  /// In en, this message translates to:
  /// **'Code from the email'**
  String get codeLabel;

  /// No description provided for @saveNewPassword.
  ///
  /// In en, this message translates to:
  /// **'Save new password'**
  String get saveNewPassword;

  /// No description provided for @backAction.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get backAction;

  /// No description provided for @simulatedHint.
  ///
  /// In en, this message translates to:
  /// **'Simulated server: use the example account of the selected scenario.'**
  String get simulatedHint;

  /// No description provided for @codeSent.
  ///
  /// In en, this message translates to:
  /// **'If an account exists for {email}, we sent a code to it.'**
  String codeSent(String email);

  /// No description provided for @authFieldsRequired.
  ///
  /// In en, this message translates to:
  /// **'Fill in every field to continue.'**
  String get authFieldsRequired;

  /// No description provided for @newCodeSent.
  ///
  /// In en, this message translates to:
  /// **'A new code was sent.'**
  String get newCodeSent;

  /// No description provided for @planSection.
  ///
  /// In en, this message translates to:
  /// **'Plan'**
  String get planSection;

  /// No description provided for @todaySection.
  ///
  /// In en, this message translates to:
  /// **'Today'**
  String get todaySection;

  /// No description provided for @planFree.
  ///
  /// In en, this message translates to:
  /// **'Free'**
  String get planFree;

  /// No description provided for @planPro.
  ///
  /// In en, this message translates to:
  /// **'Pro'**
  String get planPro;

  /// No description provided for @planMax.
  ///
  /// In en, this message translates to:
  /// **'Max'**
  String get planMax;

  /// No description provided for @dayCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 day} other{{count} days}}'**
  String dayCount(int count);

  /// No description provided for @daysLeft.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 day left} other{{count} days left}}'**
  String daysLeft(int count);

  /// No description provided for @planUntil.
  ///
  /// In en, this message translates to:
  /// **'Until {date} ({left})'**
  String planUntil(DateTime date, String left);

  /// No description provided for @planNoEnd.
  ///
  /// In en, this message translates to:
  /// **'No end date'**
  String get planNoEnd;

  /// No description provided for @playsUsed.
  ///
  /// In en, this message translates to:
  /// **'Plays: {used} of {allowance} used, {left} left'**
  String playsUsed(int used, int allowance, int left);

  /// No description provided for @newSongsToday.
  ///
  /// In en, this message translates to:
  /// **'New songs: {left} of {limit} left'**
  String newSongsToday(int left, int limit);

  /// No description provided for @resetsAt.
  ///
  /// In en, this message translates to:
  /// **'Resets at {time} (00:00 UTC)'**
  String resetsAt(DateTime time);

  /// No description provided for @voucherLabel.
  ///
  /// In en, this message translates to:
  /// **'Voucher code'**
  String get voucherLabel;

  /// No description provided for @redeemCode.
  ///
  /// In en, this message translates to:
  /// **'Redeem code'**
  String get redeemCode;

  /// No description provided for @redeeming.
  ///
  /// In en, this message translates to:
  /// **'Redeeming…'**
  String get redeeming;

  /// No description provided for @voucherRedeemed.
  ///
  /// In en, this message translates to:
  /// **'Code redeemed. Your plan is {plan} until {date}.'**
  String voucherRedeemed(String plan, DateTime date);

  /// No description provided for @voucherRequired.
  ///
  /// In en, this message translates to:
  /// **'Enter your voucher code.'**
  String get voucherRequired;

  /// No description provided for @voucherInvalid.
  ///
  /// In en, this message translates to:
  /// **'This code is not valid. Check it and try again.'**
  String get voucherInvalid;

  /// No description provided for @voucherAttempts.
  ///
  /// In en, this message translates to:
  /// **'Too many wrong codes today. You can try again at {time}.'**
  String voucherAttempts(DateTime time);

  /// No description provided for @switchPlanTitle.
  ///
  /// In en, this message translates to:
  /// **'Switch to {newPlan}?'**
  String switchPlanTitle(String newPlan);

  /// No description provided for @switchPlanBody.
  ///
  /// In en, this message translates to:
  /// **'You have {plan} until {date} ({left}).'**
  String switchPlanBody(String plan, DateTime date, String left);

  /// No description provided for @switchPlanConsequence.
  ///
  /// In en, this message translates to:
  /// **'If you redeem this code, {newPlan} starts now for {voucherDays} and {days, plural, =1{the 1 day left of {plan} is} other{the {days} days left of {plan} are}} lost.'**
  String switchPlanConsequence(
    String newPlan,
    String voucherDays,
    String plan,
    int days,
  );

  /// No description provided for @switchPlanAction.
  ///
  /// In en, this message translates to:
  /// **'Switch to {newPlan}'**
  String switchPlanAction(String newPlan);

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @retry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get retry;

  /// No description provided for @tryAgain.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get tryAgain;

  /// No description provided for @signOut.
  ///
  /// In en, this message translates to:
  /// **'Sign out'**
  String get signOut;

  /// No description provided for @deleteSectionText.
  ///
  /// In en, this message translates to:
  /// **'Deleting your account removes your plan, your history and your lifetime total.'**
  String get deleteSectionText;

  /// No description provided for @deleteAccountEllipsis.
  ///
  /// In en, this message translates to:
  /// **'Delete account…'**
  String get deleteAccountEllipsis;

  /// No description provided for @deleteAccount.
  ///
  /// In en, this message translates to:
  /// **'Delete account'**
  String get deleteAccount;

  /// No description provided for @deleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete your account?'**
  String get deleteTitle;

  /// No description provided for @deleteLossPlan.
  ///
  /// In en, this message translates to:
  /// **'Your plan and any paid days left'**
  String get deleteLossPlan;

  /// No description provided for @deleteLossHistory.
  ///
  /// In en, this message translates to:
  /// **'Every play in your history'**
  String get deleteLossHistory;

  /// No description provided for @deleteLossTotal.
  ///
  /// In en, this message translates to:
  /// **'Your lifetime total'**
  String get deleteLossTotal;

  /// No description provided for @deleteCannotUndo.
  ///
  /// In en, this message translates to:
  /// **'This cannot be undone.'**
  String get deleteCannotUndo;

  /// No description provided for @deleteWord.
  ///
  /// In en, this message translates to:
  /// **'DELETE'**
  String get deleteWord;

  /// No description provided for @deleteTypeWord.
  ///
  /// In en, this message translates to:
  /// **'Type DELETE to confirm'**
  String get deleteTypeWord;

  /// No description provided for @deleteWordMismatch.
  ///
  /// In en, this message translates to:
  /// **'Type DELETE to confirm.'**
  String get deleteWordMismatch;

  /// No description provided for @deleting.
  ///
  /// In en, this message translates to:
  /// **'Deleting your account…'**
  String get deleting;

  /// No description provided for @deleteFailed.
  ///
  /// In en, this message translates to:
  /// **'Your account was not fully deleted. Try again to finish.'**
  String get deleteFailed;

  /// No description provided for @apiUnreachable.
  ///
  /// In en, this message translates to:
  /// **'Could not reach the server. Check your connection and try again.'**
  String get apiUnreachable;

  /// No description provided for @apiValidation.
  ///
  /// In en, this message translates to:
  /// **'Something in the request was not valid. Reload the page and try again.'**
  String get apiValidation;

  /// No description provided for @apiRateLimited.
  ///
  /// In en, this message translates to:
  /// **'Too many requests in a short time. Wait a moment and try again.'**
  String get apiRateLimited;

  /// No description provided for @apiPlanUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Your plan could not be checked right now. Try again in a few minutes.'**
  String get apiPlanUnavailable;

  /// No description provided for @apiServerError.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong on the server. Try again in a few minutes.'**
  String get apiServerError;

  /// No description provided for @voucherFieldLabel.
  ///
  /// In en, this message translates to:
  /// **'Code'**
  String get voucherFieldLabel;

  /// No description provided for @deleteWaitNote.
  ///
  /// In en, this message translates to:
  /// **'If you close this dialog, you may not be able to sign in again for up to one hour while the deletion finishes. Try again here to finish it now.'**
  String get deleteWaitNote;

  /// No description provided for @accountBeingDeletedBanner.
  ///
  /// In en, this message translates to:
  /// **'Your account is being deleted. Try again later.'**
  String get accountBeingDeletedBanner;

  /// No description provided for @linkLabel.
  ///
  /// In en, this message translates to:
  /// **'YouTube link'**
  String get linkLabel;

  /// No description provided for @linkHelper.
  ///
  /// In en, this message translates to:
  /// **'Paste a link like https://youtu.be/… or https://www.youtube.com/watch?v=…'**
  String get linkHelper;

  /// No description provided for @checkSong.
  ///
  /// In en, this message translates to:
  /// **'Check song'**
  String get checkSong;

  /// No description provided for @checking.
  ///
  /// In en, this message translates to:
  /// **'Checking…'**
  String get checking;

  /// No description provided for @checkingHint.
  ///
  /// In en, this message translates to:
  /// **'Checking the song… A new song can take up to 15 seconds.'**
  String get checkingHint;

  /// No description provided for @newSongsLeft.
  ///
  /// In en, this message translates to:
  /// **'New songs left today: {left} of {limit}'**
  String newSongsLeft(int left, int limit);

  /// No description provided for @playThisSong.
  ///
  /// In en, this message translates to:
  /// **'Play this song'**
  String get playThisSong;

  /// No description provided for @playCountsAtStart.
  ///
  /// In en, this message translates to:
  /// **'A play counts when you press Start.'**
  String get playCountsAtStart;

  /// No description provided for @playsLeft.
  ///
  /// In en, this message translates to:
  /// **'Plays left today: {left} of {allowance}'**
  String playsLeft(int left, int allowance);

  /// No description provided for @playsUsedUp.
  ///
  /// In en, this message translates to:
  /// **'You used all {allowance} plays of your {plan} plan today. You can play again at {time}.'**
  String playsUsedUp(int allowance, String plan, DateTime time);

  /// No description provided for @recentSongs.
  ///
  /// In en, this message translates to:
  /// **'Recently played'**
  String get recentSongs;

  /// No description provided for @recentEmpty.
  ///
  /// In en, this message translates to:
  /// **'Songs you play appear here.'**
  String get recentEmpty;

  /// No description provided for @recentError.
  ///
  /// In en, this message translates to:
  /// **'Could not load your recent songs.'**
  String get recentError;

  /// No description provided for @recentNotCounted.
  ///
  /// In en, this message translates to:
  /// **'Not counted'**
  String get recentNotCounted;

  /// No description provided for @statusAbandoned.
  ///
  /// In en, this message translates to:
  /// **'Abandoned'**
  String get statusAbandoned;

  /// No description provided for @statusExpired.
  ///
  /// In en, this message translates to:
  /// **'Expired'**
  String get statusExpired;

  /// No description provided for @practiceSongs.
  ///
  /// In en, this message translates to:
  /// **'Practice songs'**
  String get practiceSongs;

  /// No description provided for @developmentBuild.
  ///
  /// In en, this message translates to:
  /// **'Development build'**
  String get developmentBuild;

  /// No description provided for @playVideoNotFound.
  ///
  /// In en, this message translates to:
  /// **'This video does not exist or is private.'**
  String get playVideoNotFound;

  /// No description provided for @playNotEmbeddable.
  ///
  /// In en, this message translates to:
  /// **'The owner of this video does not allow playing it on other sites.'**
  String get playNotEmbeddable;

  /// No description provided for @playTooLong.
  ///
  /// In en, this message translates to:
  /// **'This video is longer than 5 minutes. Typeoke plays songs of up to 5 minutes.'**
  String get playTooLong;

  /// No description provided for @playNoSyncedLyrics.
  ///
  /// In en, this message translates to:
  /// **'No time-synced lyrics were found for this song, so it cannot be played.'**
  String get playNoSyncedLyrics;

  /// No description provided for @playNotASong.
  ///
  /// In en, this message translates to:
  /// **'This video does not look like a song.'**
  String get playNotASong;

  /// No description provided for @playSongNotIdentified.
  ///
  /// In en, this message translates to:
  /// **'This song could not be identified. Try again later.'**
  String get playSongNotIdentified;

  /// No description provided for @playUnsupportedLanguage.
  ///
  /// In en, this message translates to:
  /// **'This song is not in English or Spanish, or its lyrics use letters Typeoke does not support.'**
  String get playUnsupportedLanguage;

  /// No description provided for @playResolveLimit.
  ///
  /// In en, this message translates to:
  /// **'You checked {limit} new songs today, the daily limit. Songs you already played still work. You can check new songs again at {time}.'**
  String playResolveLimit(int limit, DateTime time);

  /// No description provided for @playResolveLimitNoSummary.
  ///
  /// In en, this message translates to:
  /// **'You reached today\'s limit of new songs. Songs you already played still work.'**
  String get playResolveLimitNoSummary;

  /// No description provided for @playUpstreamUnavailable.
  ///
  /// In en, this message translates to:
  /// **'A service Typeoke needs is not answering right now. Try again in a few minutes. This did not use one of your new songs.'**
  String get playUpstreamUnavailable;

  /// No description provided for @apiPlanRequired.
  ///
  /// In en, this message translates to:
  /// **'Your plan does not include this.'**
  String get apiPlanRequired;

  /// No description provided for @startCountsPlay.
  ///
  /// In en, this message translates to:
  /// **'Starting counts one play. Plays left today: {left} of {allowance}.'**
  String startCountsPlay(int left, int allowance);

  /// No description provided for @starting.
  ///
  /// In en, this message translates to:
  /// **'Starting…'**
  String get starting;

  /// No description provided for @waitingForLyrics.
  ///
  /// In en, this message translates to:
  /// **'Getting the lyrics… The video waits.'**
  String get waitingForLyrics;

  /// No description provided for @leaveTitle.
  ///
  /// In en, this message translates to:
  /// **'Leave this song?'**
  String get leaveTitle;

  /// No description provided for @leaveBody.
  ///
  /// In en, this message translates to:
  /// **'The play still counts toward today, and its score is not saved.'**
  String get leaveBody;

  /// No description provided for @keepPlaying.
  ///
  /// In en, this message translates to:
  /// **'Keep playing'**
  String get keepPlaying;

  /// No description provided for @leaveSong.
  ///
  /// In en, this message translates to:
  /// **'Leave song'**
  String get leaveSong;

  /// No description provided for @playStillCounts.
  ///
  /// In en, this message translates to:
  /// **'This play still counts toward today.'**
  String get playStillCounts;

  /// No description provided for @songNotResolved.
  ///
  /// In en, this message translates to:
  /// **'This song needs to be checked again. Go back to Play and paste the link again.'**
  String get songNotResolved;

  /// No description provided for @playsUsedUpNoDetails.
  ///
  /// In en, this message translates to:
  /// **'You used all your plays for today. Try again later.'**
  String get playsUsedUpNoDetails;

  /// No description provided for @playCountedPressStart.
  ///
  /// In en, this message translates to:
  /// **'This play is already counted. Press Start to begin.'**
  String get playCountedPressStart;

  /// No description provided for @savingResult.
  ///
  /// In en, this message translates to:
  /// **'Saving your result…'**
  String get savingResult;

  /// No description provided for @retryingSave.
  ///
  /// In en, this message translates to:
  /// **'Could not reach the server. Trying again ({n} of 3)…'**
  String retryingSave(int n);

  /// No description provided for @resultNotSaved.
  ///
  /// In en, this message translates to:
  /// **'Your result was not saved. The play still counts toward today.'**
  String get resultNotSaved;

  /// No description provided for @trySavingAgain.
  ///
  /// In en, this message translates to:
  /// **'Try saving again'**
  String get trySavingAgain;

  /// No description provided for @notSavedLabel.
  ///
  /// In en, this message translates to:
  /// **'Not saved'**
  String get notSavedLabel;

  /// No description provided for @resultSessionEnded.
  ///
  /// In en, this message translates to:
  /// **'Your result was not saved because the game session ended. The play still counts toward today.'**
  String get resultSessionEnded;

  /// No description provided for @resultAlreadySaved.
  ///
  /// In en, this message translates to:
  /// **'This result was already saved. You can see it in History.'**
  String get resultAlreadySaved;

  /// No description provided for @rejectedDamaged.
  ///
  /// In en, this message translates to:
  /// **'This play was not scored: the recording of your typing was damaged.'**
  String get rejectedDamaged;

  /// No description provided for @rejectedTooFast.
  ///
  /// In en, this message translates to:
  /// **'This play was not scored: the typing was faster than a person can type.'**
  String get rejectedTooFast;

  /// No description provided for @rejectedTooShort.
  ///
  /// In en, this message translates to:
  /// **'This play was not scored: the song advanced faster than real time.'**
  String get rejectedTooShort;

  /// No description provided for @rejectedOther.
  ///
  /// In en, this message translates to:
  /// **'This play was not scored.'**
  String get rejectedOther;

  /// No description provided for @rejectedStillCounts.
  ///
  /// In en, this message translates to:
  /// **'It still counts as one of today\'s plays.'**
  String get rejectedStillCounts;

  /// No description provided for @sessionExpiredTitle.
  ///
  /// In en, this message translates to:
  /// **'Sign in again'**
  String get sessionExpiredTitle;

  /// No description provided for @signInAgainBody.
  ///
  /// In en, this message translates to:
  /// **'Your sign-in expired. Sign in again to continue.'**
  String get signInAgainBody;

  /// No description provided for @leaveUnsentTitle.
  ///
  /// In en, this message translates to:
  /// **'Leave without saving?'**
  String get leaveUnsentTitle;

  /// No description provided for @leaveUnsentBody.
  ///
  /// In en, this message translates to:
  /// **'Your result is not saved yet. If you leave, it is discarded. The play still counts toward today.'**
  String get leaveUnsentBody;

  /// No description provided for @stay.
  ///
  /// In en, this message translates to:
  /// **'Stay'**
  String get stay;

  /// No description provided for @lifetimeTotal.
  ///
  /// In en, this message translates to:
  /// **'Lifetime total'**
  String get lifetimeTotal;

  /// No description provided for @historyEmpty.
  ///
  /// In en, this message translates to:
  /// **'No plays yet. Play a song and your scores appear here.'**
  String get historyEmpty;

  /// No description provided for @goToPlay.
  ///
  /// In en, this message translates to:
  /// **'Go to Play'**
  String get goToPlay;

  /// No description provided for @historyError.
  ///
  /// In en, this message translates to:
  /// **'Could not load your history.'**
  String get historyError;

  /// No description provided for @loadMore.
  ///
  /// In en, this message translates to:
  /// **'Load more'**
  String get loadMore;

  /// No description provided for @accentsIgnored.
  ///
  /// In en, this message translates to:
  /// **'Accents ignored'**
  String get accentsIgnored;

  /// No description provided for @accentsCounted.
  ///
  /// In en, this message translates to:
  /// **'Accents counted'**
  String get accentsCounted;

  /// No description provided for @caseIgnored.
  ///
  /// In en, this message translates to:
  /// **'Case ignored'**
  String get caseIgnored;

  /// No description provided for @caseCounted.
  ///
  /// In en, this message translates to:
  /// **'Case counted'**
  String get caseCounted;

  /// No description provided for @jumped.
  ///
  /// In en, this message translates to:
  /// **'Jumped'**
  String get jumped;

  /// No description provided for @statusNotCounted.
  ///
  /// In en, this message translates to:
  /// **'Not counted: {reason}'**
  String statusNotCounted(String reason);

  /// No description provided for @reasonDamaged.
  ///
  /// In en, this message translates to:
  /// **'the recording of your typing was damaged.'**
  String get reasonDamaged;

  /// No description provided for @reasonTooFast.
  ///
  /// In en, this message translates to:
  /// **'the typing was faster than a person can type.'**
  String get reasonTooFast;

  /// No description provided for @reasonTooShort.
  ///
  /// In en, this message translates to:
  /// **'the song advanced faster than real time.'**
  String get reasonTooShort;

  /// No description provided for @optionSpeed.
  ///
  /// In en, this message translates to:
  /// **'Speed'**
  String get optionSpeed;

  /// No description provided for @currentLineLabel.
  ///
  /// In en, this message translates to:
  /// **'Current line'**
  String get currentLineLabel;

  /// No description provided for @resultOnTime.
  ///
  /// In en, this message translates to:
  /// **'ON TIME'**
  String get resultOnTime;

  /// No description provided for @resultLate.
  ///
  /// In en, this message translates to:
  /// **'LATE'**
  String get resultLate;

  /// No description provided for @resultMiss.
  ///
  /// In en, this message translates to:
  /// **'MISS'**
  String get resultMiss;

  /// No description provided for @timeBarExtra.
  ///
  /// In en, this message translates to:
  /// **'Extra time'**
  String get timeBarExtra;

  /// No description provided for @timeBarWait.
  ///
  /// In en, this message translates to:
  /// **'Wait'**
  String get timeBarWait;

  /// No description provided for @timeBarSeconds.
  ///
  /// In en, this message translates to:
  /// **'{n}s'**
  String timeBarSeconds(int n);

  /// No description provided for @resultsPerfectLine.
  ///
  /// In en, this message translates to:
  /// **'+{bonus} perfect line'**
  String resultsPerfectLine(String bonus);

  /// No description provided for @speedRefused.
  ///
  /// In en, this message translates to:
  /// **'This video does not accept that speed. No result was saved. The play still counts toward today.'**
  String get speedRefused;

  /// No description provided for @playAtNormalSpeed.
  ///
  /// In en, this message translates to:
  /// **'Play at 1x'**
  String get playAtNormalSpeed;

  /// No description provided for @historySpeed.
  ///
  /// In en, this message translates to:
  /// **'Speed {speed}'**
  String historySpeed(String speed);

  /// No description provided for @popupPoints.
  ///
  /// In en, this message translates to:
  /// **'+{points}'**
  String popupPoints(String points);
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
