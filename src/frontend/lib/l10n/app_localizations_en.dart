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
  String get optionsTitle => 'Options';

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
      'The line is sent when it is right. Press Enter to send it with mistakes.';

  @override
  String get typingHintReady => 'Press Start, then type here.';

  @override
  String get noticeKeyboardLost =>
      'The typing area lost the keyboard. Click here, or press Tab until it is selected, to keep typing.';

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
  String get playAgain => 'Play again';

  @override
  String get exportRecording => 'Export recording';

  @override
  String get exportDone => 'Recording exported.';

  @override
  String pageTitle(String name) {
    return '$name - Typeoke';
  }

  @override
  String get simulatedTitlePrefix => '[Simulated] ';

  @override
  String get signInTitle => 'Sign in';

  @override
  String get newPasswordTitle => 'Choose your password';

  @override
  String get resetTitle => 'Reset password';

  @override
  String get navPlay => 'Play';

  @override
  String get navHistory => 'History';

  @override
  String get navAccount => 'Account';

  @override
  String get loading => 'Loading…';

  @override
  String get errorInvalidUrl =>
      'This is not a YouTube video link. Paste a link like https://youtu.be/…';

  @override
  String get configurationErrorTitle => 'This build is not configured';

  @override
  String get configurationErrorBody =>
      'Typeoke cannot reach its server because the settings it was built with are missing or not valid. Rebuild the app with valid values for TYPEOKE_API_URL, TYPEOKE_CLIENT_ID and TYPEOKE_REGION.';

  @override
  String get simulatedServer => 'Simulated server';

  @override
  String get scenarioFreePlaysLeft => 'Free plan, plays left';

  @override
  String get scenarioFreeNoPlays => 'Free plan, no plays left';

  @override
  String get scenarioPro30Days => 'Pro plan, 30 days left';

  @override
  String get scenarioMaxNearCeiling => 'Max plan, 98 of 100 plays used';

  @override
  String get scenarioFirstSignIn => 'First sign-in with a temporary password';

  @override
  String get scenarioPasswordReset => 'Password reset required';

  @override
  String get scenarioStartDailyLimit => 'Start refused: daily limit';

  @override
  String get scenarioStartSongNotResolved => 'Start refused: song not checked';

  @override
  String get scenarioStartPlanUnavailable => 'Start refused: plan unavailable';

  @override
  String get scenarioFinishFailsThree => 'Saving the result fails three times';

  @override
  String get scenarioFinishTooFast => 'Result rejected: typed too fast';

  @override
  String get scenarioSignInExpires => 'Sign-in expires during a play';

  @override
  String get scenarioVoucherInvalid => 'Voucher code not valid';

  @override
  String get scenarioVoucherAttempts => 'Too many wrong voucher codes';

  @override
  String get scenarioVoucherNeedsConfirmation =>
      'Voucher needs a plan switch confirmation';

  @override
  String get scenarioDeletionFailsOnce => 'Account deletion fails once';

  @override
  String get signInInviteOnly => 'Accounts are by invitation only.';

  @override
  String get emailLabel => 'Email';

  @override
  String get passwordLabel => 'Password';

  @override
  String get showPassword => 'Show password';

  @override
  String get hidePassword => 'Hide password';

  @override
  String get signInAction => 'Sign in';

  @override
  String get signingIn => 'Signing in…';

  @override
  String get forgotPassword => 'Forgot password?';

  @override
  String get signedOutBanner => 'You signed out.';

  @override
  String get accountDeletedBanner => 'Your account was deleted.';

  @override
  String get passwordChangedBanner =>
      'Password changed. Sign in with your new password.';

  @override
  String get signInExpiredBanner => 'Your sign-in expired. Sign in again.';

  @override
  String get authWrongCredentials => 'Email or password is incorrect.';

  @override
  String get authTooManyAttempts =>
      'Too many attempts. Wait a few minutes and try again.';

  @override
  String get authUnreachable =>
      'Could not reach the sign-in service. Check your connection and try again.';

  @override
  String get authServerError =>
      'Something went wrong on the server. Try again in a few minutes.';

  @override
  String get authPasswordPolicy =>
      'Use at least 12 characters, with upper and lower case letters, a number and a symbol.';

  @override
  String get authPasswordsDoNotMatch => 'The passwords do not match.';

  @override
  String get authTemporaryPasswordExpired =>
      'Your temporary password expired. Ask the person who invited you for a new one.';

  @override
  String get authStepTookTooLong => 'This step took too long. Sign in again.';

  @override
  String get authWrongResetCode =>
      'This code is not correct. Check the email and try again.';

  @override
  String get authResetCodeExpired => 'This code expired. Send a new code.';

  @override
  String get authResetRequired =>
      'You need to choose a new password. We sent a code to your email.';

  @override
  String get newPasswordIntro =>
      'Your account has a temporary password. Choose a new one to continue.';

  @override
  String get newPasswordLabel => 'New password';

  @override
  String get confirmPasswordLabel => 'Confirm password';

  @override
  String get savePasswordAndSignIn => 'Save password and sign in';

  @override
  String get savingPassword => 'Saving…';

  @override
  String get backToSignIn => 'Back to sign in';

  @override
  String get sendCode => 'Send code';

  @override
  String get sendingCode => 'Sending…';

  @override
  String get sendNewCode => 'Send a new code';

  @override
  String get codeLabel => 'Code from the email';

  @override
  String get saveNewPassword => 'Save new password';

  @override
  String get backAction => 'Back';

  @override
  String get simulatedHint =>
      'Simulated server: use the example account of the selected scenario.';

  @override
  String codeSent(String email) {
    return 'If an account exists for $email, we sent a code to it.';
  }

  @override
  String get authFieldsRequired => 'Fill in every field to continue.';

  @override
  String get newCodeSent => 'A new code was sent.';

  @override
  String get planSection => 'Plan';

  @override
  String get todaySection => 'Today';

  @override
  String get planFree => 'Free';

  @override
  String get planPro => 'Pro';

  @override
  String get planMax => 'Max';

  @override
  String dayCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count days',
      one: '1 day',
    );
    return '$_temp0';
  }

  @override
  String daysLeft(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count days left',
      one: '1 day left',
    );
    return '$_temp0';
  }

  @override
  String planUntil(DateTime date, String left) {
    final intl.DateFormat dateDateFormat = intl.DateFormat.yMMMd(localeName);
    final String dateString = dateDateFormat.format(date);

    return 'Until $dateString ($left)';
  }

  @override
  String get planNoEnd => 'No end date';

  @override
  String playsUsed(int used, int allowance, int left) {
    return 'Plays: $used of $allowance used, $left left';
  }

  @override
  String newSongsToday(int left, int limit) {
    return 'New songs: $left of $limit left';
  }

  @override
  String resetsAt(DateTime time) {
    final intl.DateFormat timeDateFormat = intl.DateFormat.jm(localeName);
    final String timeString = timeDateFormat.format(time);

    return 'Resets at $timeString (00:00 UTC)';
  }

  @override
  String get voucherLabel => 'Voucher code';

  @override
  String get redeemCode => 'Redeem code';

  @override
  String get redeeming => 'Redeeming…';

  @override
  String voucherRedeemed(String plan, DateTime date) {
    final intl.DateFormat dateDateFormat = intl.DateFormat.yMMMd(localeName);
    final String dateString = dateDateFormat.format(date);

    return 'Code redeemed. Your plan is $plan until $dateString.';
  }

  @override
  String get voucherRequired => 'Enter your voucher code.';

  @override
  String get voucherInvalid =>
      'This code is not valid. Check it and try again.';

  @override
  String voucherAttempts(DateTime time) {
    final intl.DateFormat timeDateFormat = intl.DateFormat.jm(localeName);
    final String timeString = timeDateFormat.format(time);

    return 'Too many wrong codes today. You can try again at $timeString.';
  }

  @override
  String switchPlanTitle(String newPlan) {
    return 'Switch to $newPlan?';
  }

  @override
  String switchPlanBody(String plan, DateTime date, String left) {
    final intl.DateFormat dateDateFormat = intl.DateFormat.yMMMd(localeName);
    final String dateString = dateDateFormat.format(date);

    return 'You have $plan until $dateString ($left).';
  }

  @override
  String switchPlanConsequence(
    String newPlan,
    String voucherDays,
    String plan,
    int days,
  ) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'the $days days left of $plan are',
      one: 'the 1 day left of $plan is',
    );
    return 'If you redeem this code, $newPlan starts now for $voucherDays and $_temp0 lost.';
  }

  @override
  String switchPlanAction(String newPlan) {
    return 'Switch to $newPlan';
  }

  @override
  String get cancel => 'Cancel';

  @override
  String get retry => 'Retry';

  @override
  String get tryAgain => 'Try again';

  @override
  String get signOut => 'Sign out';

  @override
  String get deleteSectionText =>
      'Deleting your account removes your plan, your history and your lifetime total.';

  @override
  String get deleteAccountEllipsis => 'Delete account…';

  @override
  String get deleteAccount => 'Delete account';

  @override
  String get deleteTitle => 'Delete your account?';

  @override
  String get deleteLossPlan => 'Your plan and any paid days left';

  @override
  String get deleteLossHistory => 'Every play in your history';

  @override
  String get deleteLossTotal => 'Your lifetime total';

  @override
  String get deleteCannotUndo => 'This cannot be undone.';

  @override
  String get deleteWord => 'DELETE';

  @override
  String get deleteTypeWord => 'Type DELETE to confirm';

  @override
  String get deleteWordMismatch => 'Type DELETE to confirm.';

  @override
  String get deleting => 'Deleting your account…';

  @override
  String get deleteFailed =>
      'Your account was not fully deleted. Try again to finish.';

  @override
  String get apiUnreachable =>
      'Could not reach the server. Check your connection and try again.';

  @override
  String get apiValidation =>
      'Something in the request was not valid. Reload the page and try again.';

  @override
  String get apiRateLimited =>
      'Too many requests in a short time. Wait a moment and try again.';

  @override
  String get apiPlanUnavailable =>
      'Your plan could not be checked right now. Try again in a few minutes.';

  @override
  String get apiServerError =>
      'Something went wrong on the server. Try again in a few minutes.';

  @override
  String get voucherFieldLabel => 'Code';

  @override
  String get deleteWaitNote =>
      'If you close this dialog, you may not be able to sign in again for up to one hour while the deletion finishes. Try again here to finish it now.';

  @override
  String get accountBeingDeletedBanner =>
      'Your account is being deleted. Try again later.';

  @override
  String get linkLabel => 'YouTube link';

  @override
  String get linkHelper =>
      'Paste a link like https://youtu.be/… or https://www.youtube.com/watch?v=…';

  @override
  String get checkSong => 'Check song';

  @override
  String get checking => 'Checking…';

  @override
  String get checkingHint =>
      'Checking the song… A new song can take up to 15 seconds.';

  @override
  String newSongsLeft(int left, int limit) {
    return 'New songs left today: $left of $limit';
  }

  @override
  String get playThisSong => 'Play this song';

  @override
  String get playCountsAtStart => 'A play counts when you press Start.';

  @override
  String playsLeft(int left, int allowance) {
    return 'Plays left today: $left of $allowance';
  }

  @override
  String playsUsedUp(int allowance, String plan, DateTime time) {
    final intl.DateFormat timeDateFormat = intl.DateFormat.jm(localeName);
    final String timeString = timeDateFormat.format(time);

    return 'You used all $allowance plays of your $plan plan today. You can play again at $timeString.';
  }

  @override
  String get recentSongs => 'Recently played';

  @override
  String get recentEmpty => 'Songs you play appear here.';

  @override
  String get recentError => 'Could not load your recent songs.';

  @override
  String get recentNotCounted => 'Not counted';

  @override
  String get statusAbandoned => 'Abandoned';

  @override
  String get statusExpired => 'Expired';

  @override
  String get practiceSongs => 'Practice songs';

  @override
  String get developmentBuild => 'Development build';

  @override
  String get playVideoNotFound => 'This video does not exist or is private.';

  @override
  String get playNotEmbeddable =>
      'The owner of this video does not allow playing it on other sites.';

  @override
  String get playTooLong =>
      'This video is longer than 5 minutes. Typeoke plays songs of up to 5 minutes.';

  @override
  String get playNoSyncedLyrics =>
      'No time-synced lyrics were found for this song, so it cannot be played.';

  @override
  String get playNotASong => 'This video does not look like a song.';

  @override
  String get playSongNotIdentified =>
      'This song could not be identified. Try again later.';

  @override
  String get playUnsupportedLanguage =>
      'This song is not in English or Spanish, or its lyrics use letters Typeoke does not support.';

  @override
  String playResolveLimit(int limit, DateTime time) {
    final intl.DateFormat timeDateFormat = intl.DateFormat.jm(localeName);
    final String timeString = timeDateFormat.format(time);

    return 'You checked $limit new songs today, the daily limit. Songs you already played still work. You can check new songs again at $timeString.';
  }

  @override
  String get playResolveLimitNoSummary =>
      'You reached today\'s limit of new songs. Songs you already played still work.';

  @override
  String get playUpstreamUnavailable =>
      'A service Typeoke needs is not answering right now. Try again in a few minutes. This did not use one of your new songs.';

  @override
  String get apiPlanRequired => 'Your plan does not include this.';

  @override
  String startCountsPlay(int left, int allowance) {
    return 'Starting counts one play. Plays left today: $left of $allowance.';
  }

  @override
  String get starting => 'Starting…';

  @override
  String get waitingForLyrics => 'Getting the lyrics… The video waits.';

  @override
  String get leaveTitle => 'Leave this song?';

  @override
  String get leaveBody =>
      'The play still counts toward today, and its score is not saved.';

  @override
  String get keepPlaying => 'Keep playing';

  @override
  String get leaveSong => 'Leave song';

  @override
  String get playStillCounts => 'This play still counts toward today.';

  @override
  String get songNotResolved =>
      'This song needs to be checked again. Go back to Play and paste the link again.';

  @override
  String get playsUsedUpNoDetails =>
      'You used all your plays for today. Try again later.';

  @override
  String get playCountedPressStart =>
      'This play is already counted. Press Start to begin.';

  @override
  String get savingResult => 'Saving your result…';

  @override
  String retryingSave(int n) {
    return 'Could not reach the server. Trying again ($n of 3)…';
  }

  @override
  String get resultNotSaved =>
      'Your result was not saved. The play still counts toward today.';

  @override
  String get trySavingAgain => 'Try saving again';

  @override
  String get notSavedLabel => 'Not saved';

  @override
  String get resultSessionEnded =>
      'Your result was not saved because the game session ended. The play still counts toward today.';

  @override
  String get resultAlreadySaved =>
      'This result was already saved. You can see it in History.';

  @override
  String get rejectedDamaged =>
      'This play was not scored: the recording of your typing was damaged.';

  @override
  String get rejectedTooFast =>
      'This play was not scored: the typing was faster than a person can type.';

  @override
  String get rejectedTooShort =>
      'This play was not scored: the song advanced faster than real time.';

  @override
  String get rejectedOther => 'This play was not scored.';

  @override
  String get rejectedStillCounts => 'It still counts as one of today\'s plays.';

  @override
  String get sessionExpiredTitle => 'Sign in again';

  @override
  String get signInAgainBody =>
      'Your sign-in expired. Sign in again to continue.';

  @override
  String get leaveUnsentTitle => 'Leave without saving?';

  @override
  String get leaveUnsentBody =>
      'Your result is not saved yet. If you leave, it is discarded. The play still counts toward today.';

  @override
  String get stay => 'Stay';

  @override
  String get lifetimeTotal => 'Lifetime total';

  @override
  String get historyEmpty =>
      'No plays yet. Play a song and your scores appear here.';

  @override
  String get goToPlay => 'Go to Play';

  @override
  String get historyError => 'Could not load your history.';

  @override
  String get loadMore => 'Load more';

  @override
  String get accentsIgnored => 'Accents ignored';

  @override
  String get accentsCounted => 'Accents counted';

  @override
  String get caseIgnored => 'Case ignored';

  @override
  String get caseCounted => 'Case counted';

  @override
  String get jumped => 'Jumped';

  @override
  String statusNotCounted(String reason) {
    return 'Not counted: $reason';
  }

  @override
  String get reasonDamaged => 'the recording of your typing was damaged.';

  @override
  String get reasonTooFast => 'the typing was faster than a person can type.';

  @override
  String get reasonTooShort => 'the song advanced faster than real time.';

  @override
  String get optionSpeed => 'Speed';

  @override
  String get currentLineLabel => 'Current line';

  @override
  String get resultOnTime => 'ON TIME';

  @override
  String get resultLate => 'LATE';

  @override
  String get resultMiss => 'MISS';

  @override
  String get timeBarExtra => 'Extra time';

  @override
  String get timeBarWait => 'Wait';

  @override
  String timeBarSeconds(int n) {
    return '${n}s';
  }

  @override
  String resultsPerfectLine(String bonus) {
    return '+$bonus perfect line';
  }

  @override
  String get speedRefused =>
      'This video does not accept that speed. No result was saved. The play still counts toward today.';

  @override
  String get playAtNormalSpeed => 'Play at 1x';

  @override
  String historySpeed(String speed) {
    return 'Speed $speed';
  }

  @override
  String popupPoints(String points) {
    return '+$points';
  }
}
