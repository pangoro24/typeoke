// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Spanish Castilian (`es`).
class AppLocalizationsEs extends AppLocalizations {
  AppLocalizationsEs([String locale = 'es']) : super(locale);

  @override
  String get appTitle => 'Typeoke';

  @override
  String get languageLabel => 'Idioma';

  @override
  String get languageEnglish => 'English';

  @override
  String get languageSpanish => 'Español';

  @override
  String get reduceMotion => 'Reducir movimiento';

  @override
  String get reduceMotionSystem => 'Tu sistema pide menos movimiento.';

  @override
  String get deviceNotice =>
      'Typeoke funciona mejor en una computadora con teclado físico y una ventana de al menos 1280 x 720.';

  @override
  String get continueAnyway => 'Continuar de todos modos';

  @override
  String get songLanguageEn => 'Inglés';

  @override
  String get songLanguageEs => 'Español';

  @override
  String get loadingSongs => 'Cargando canciones…';

  @override
  String get noSongs => 'No se encontraron canciones.';

  @override
  String get songsLoadFailed => 'No se pudieron cargar las canciones.';

  @override
  String get songUnavailable => 'No disponible';

  @override
  String get fieldTitle => 'título';

  @override
  String get fieldLanguage => 'idioma';

  @override
  String get fieldDuration => 'duración';

  @override
  String get fieldVideoId => 'id del video';

  @override
  String get fieldLines => 'líneas';

  @override
  String get fieldWords => 'palabras';

  @override
  String get fieldText => 'texto';

  @override
  String get fieldStart => 'inicio';

  @override
  String get fieldEnd => 'fin';

  @override
  String get fieldExpectedTime => 'tiempo esperado';

  @override
  String get fixtureUnreadable => 'No se pudo leer el archivo.';

  @override
  String get fixtureNotJsonObject => 'El archivo no es un archivo de canción.';

  @override
  String fixtureMissingField(String detail) {
    return 'Falta un campo obligatorio: $detail.';
  }

  @override
  String fixtureWrongType(String detail) {
    return 'Un campo tiene un tipo incorrecto: $detail.';
  }

  @override
  String fixtureUnsupportedLanguage(String detail) {
    return 'El idioma no es compatible: $detail.';
  }

  @override
  String get fixtureDurationOutOfRange =>
      'La duración debe estar entre 1 y 300 segundos.';

  @override
  String get fixtureInvalidVideoId => 'El id del video no es válido.';

  @override
  String fixtureTimeOutOfRange(String detail) {
    return 'Un tiempo está fuera de rango: $detail.';
  }

  @override
  String fixtureTimesNotIncreasing(String detail) {
    return 'Los tiempos no van en aumento: $detail.';
  }

  @override
  String fixtureTimeBeyondDuration(String detail) {
    return 'Un tiempo está después del final de la canción: $detail.';
  }

  @override
  String fixtureWordWithoutTime(String detail) {
    return 'Una palabra no tiene tiempo: $detail.';
  }

  @override
  String fixtureTimeOnUnscorableWord(String detail) {
    return 'Una palabra sin letras tiene tiempo: $detail.';
  }

  @override
  String get optionsTitle => 'Opciones';

  @override
  String get optionIgnoreAccents => 'Ignorar acentos';

  @override
  String get optionIgnoreCase => 'Ignorar mayúsculas y minúsculas';

  @override
  String get optionOn => 'Activado';

  @override
  String get optionOff => 'Desactivado';

  @override
  String get optionsEditableHelp =>
      'Puedes cambiarlas hasta que empiece la canción.';

  @override
  String get optionsLockedHelp => 'Fijas durante esta partida.';

  @override
  String get resultsOptionsUsed => 'Opciones usadas';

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
  String get backToSongs => 'Volver a las canciones';

  @override
  String get playerLabel => 'Reproductor de YouTube';

  @override
  String get start => 'Empezar';

  @override
  String get loadingPlayer => 'Cargando el reproductor…';

  @override
  String get hudScore => 'Puntos';

  @override
  String get hudCombo => 'Combo';

  @override
  String hudComboValue(String count, String multiplier) {
    return '$count x$multiplier';
  }

  @override
  String get hudAccuracy => 'Precisión';

  @override
  String get hudNoValue => '–';

  @override
  String get lyricsLabel => 'Letra';

  @override
  String get errorTitle => 'Este video no se puede reproducir.';

  @override
  String get errorInvalidVideoId =>
      'El id del video de esta canción no es válido.';

  @override
  String get errorVideoNotFound => 'El video no existe o es privado.';

  @override
  String get errorNotEmbeddable =>
      'El video no está disponible o su dueño no permite reproducirlo en otros sitios.';

  @override
  String get errorPlaybackError =>
      'El video se detuvo por un error de reproducción.';

  @override
  String get errorPlayerNotLoaded =>
      'No se pudo cargar el reproductor. Revisa tu conexión a internet.';

  @override
  String get errorGameFailed => 'El juego se detuvo por un problema interno.';

  @override
  String get errorNoPlay => 'No se registró ninguna partida.';

  @override
  String get typingAreaLabel => 'Área de escritura';

  @override
  String get typingHint =>
      'La línea se envía sola cuando está bien. Pulsa Enter para enviarla con errores.';

  @override
  String get typingHintReady => 'Pulsa Empezar y escribe aquí.';

  @override
  String get noticeKeyboardLost =>
      'El área de escritura perdió el teclado. Haz clic aquí, o pulsa Tab hasta seleccionarla, para seguir escribiendo.';

  @override
  String get resume => 'Reanudar';

  @override
  String get noticePaused =>
      'En pausa. Pulsa Reanudar o reproduce el video para seguir.';

  @override
  String get noticePausedHidden =>
      'En pausa porque saliste de la pestaña. Pulsa Reanudar para seguir.';

  @override
  String get noticeBuffering => 'Cargando el video… El juego espera.';

  @override
  String get noticeSeeked =>
      'Saltaste en el video, así que esta partida no será válida para las clasificaciones.';

  @override
  String get resultsTitle => 'Resultados';

  @override
  String get resultsScore => 'Puntos';

  @override
  String get resultsRank => 'Rango';

  @override
  String get resultsAccuracy => 'Precisión';

  @override
  String get resultsHitRate => 'Aciertos';

  @override
  String get resultsBestCombo => 'Mejor combo';

  @override
  String get resultsSeeked =>
      'No válida para las clasificaciones: saltaste en el video.';

  @override
  String get resultsBreakdown => 'Línea por línea';

  @override
  String resultsLine(String number) {
    return 'Línea $number';
  }

  @override
  String resultsLinePoints(String points) {
    return '$points puntos';
  }

  @override
  String get playAgain => 'Jugar de nuevo';

  @override
  String get exportRecording => 'Exportar grabación';

  @override
  String get exportDone => 'Grabación exportada.';

  @override
  String pageTitle(String name) {
    return '$name - Typeoke';
  }

  @override
  String get simulatedTitlePrefix => '[Simulado] ';

  @override
  String get signInTitle => 'Iniciar sesión';

  @override
  String get newPasswordTitle => 'Elige tu contraseña';

  @override
  String get resetTitle => 'Restablecer contraseña';

  @override
  String get navPlay => 'Jugar';

  @override
  String get navHistory => 'Historial';

  @override
  String get navAccount => 'Cuenta';

  @override
  String get loading => 'Cargando…';

  @override
  String get errorInvalidUrl =>
      'Este no es un enlace a un video de YouTube. Pega un enlace como https://youtu.be/…';

  @override
  String get configurationErrorTitle => 'Esta versión no está configurada';

  @override
  String get configurationErrorBody =>
      'Typeoke no puede conectarse con su servidor porque faltan los ajustes con los que se compiló o no son válidos. Compila la aplicación de nuevo con valores válidos para TYPEOKE_API_URL, TYPEOKE_CLIENT_ID y TYPEOKE_REGION.';

  @override
  String get simulatedServer => 'Servidor simulado';

  @override
  String get scenarioFreePlaysLeft => 'Plan Free, con partidas disponibles';

  @override
  String get scenarioFreeNoPlays => 'Plan Free, sin partidas disponibles';

  @override
  String get scenarioPro30Days => 'Plan Pro, quedan 30 días';

  @override
  String get scenarioMaxNearCeiling => 'Plan Max, 98 de 100 partidas usadas';

  @override
  String get scenarioFirstSignIn =>
      'Primer inicio de sesión con contraseña temporal';

  @override
  String get scenarioPasswordReset =>
      'Restablecimiento de contraseña requerido';

  @override
  String get scenarioStartDailyLimit => 'Inicio rechazado: límite diario';

  @override
  String get scenarioStartSongNotResolved =>
      'Inicio rechazado: canción sin revisar';

  @override
  String get scenarioStartPlanUnavailable =>
      'Inicio rechazado: plan no disponible';

  @override
  String get scenarioFinishFailsThree =>
      'Guardar el resultado falla tres veces';

  @override
  String get scenarioFinishTooFast =>
      'Resultado rechazado: se escribió demasiado rápido';

  @override
  String get scenarioSignInExpires => 'La sesión expira durante una partida';

  @override
  String get scenarioVoucherInvalid => 'Código de cupón no válido';

  @override
  String get scenarioVoucherAttempts =>
      'Demasiados códigos de cupón incorrectos';

  @override
  String get scenarioVoucherNeedsConfirmation =>
      'El cupón pide confirmar el cambio de plan';

  @override
  String get scenarioDeletionFailsOnce =>
      'La eliminación de la cuenta falla una vez';

  @override
  String get signInInviteOnly => 'Las cuentas son solo por invitación.';

  @override
  String get emailLabel => 'Correo';

  @override
  String get passwordLabel => 'Contraseña';

  @override
  String get showPassword => 'Mostrar contraseña';

  @override
  String get hidePassword => 'Ocultar contraseña';

  @override
  String get signInAction => 'Iniciar sesión';

  @override
  String get signingIn => 'Iniciando sesión…';

  @override
  String get forgotPassword => '¿Olvidaste tu contraseña?';

  @override
  String get signedOutBanner => 'Cerraste sesión.';

  @override
  String get accountDeletedBanner => 'Tu cuenta se eliminó.';

  @override
  String get passwordChangedBanner =>
      'Contraseña cambiada. Inicia sesión con tu nueva contraseña.';

  @override
  String get signInExpiredBanner => 'Tu sesión expiró. Inicia sesión de nuevo.';

  @override
  String get authWrongCredentials =>
      'El correo o la contraseña no son correctos.';

  @override
  String get authTooManyAttempts =>
      'Demasiados intentos. Espera unos minutos e inténtalo de nuevo.';

  @override
  String get authUnreachable =>
      'No se pudo conectar con el servicio de inicio de sesión. Revisa tu conexión e inténtalo de nuevo.';

  @override
  String get authServerError =>
      'Algo falló en el servidor. Inténtalo de nuevo en unos minutos.';

  @override
  String get authPasswordPolicy =>
      'Usa al menos 12 caracteres, con mayúsculas, minúsculas, un número y un símbolo.';

  @override
  String get authPasswordsDoNotMatch => 'Las contraseñas no coinciden.';

  @override
  String get authTemporaryPasswordExpired =>
      'Tu contraseña temporal expiró. Pide una nueva a quien te invitó.';

  @override
  String get authStepTookTooLong =>
      'Este paso tardó demasiado. Inicia sesión de nuevo.';

  @override
  String get authWrongResetCode =>
      'Este código no es correcto. Revisa el correo e inténtalo de nuevo.';

  @override
  String get authResetCodeExpired =>
      'Este código expiró. Envía un código nuevo.';

  @override
  String get authResetRequired =>
      'Necesitas elegir una contraseña nueva. Enviamos un código a tu correo.';

  @override
  String get newPasswordIntro =>
      'Tu cuenta tiene una contraseña temporal. Elige una nueva para continuar.';

  @override
  String get newPasswordLabel => 'Contraseña nueva';

  @override
  String get confirmPasswordLabel => 'Confirma la contraseña';

  @override
  String get savePasswordAndSignIn => 'Guardar contraseña e iniciar sesión';

  @override
  String get savingPassword => 'Guardando…';

  @override
  String get backToSignIn => 'Volver a iniciar sesión';

  @override
  String get sendCode => 'Enviar código';

  @override
  String get sendingCode => 'Enviando…';

  @override
  String get sendNewCode => 'Enviar un código nuevo';

  @override
  String get codeLabel => 'Código del correo';

  @override
  String get saveNewPassword => 'Guardar contraseña nueva';

  @override
  String get backAction => 'Atrás';

  @override
  String get simulatedHint =>
      'Servidor simulado: usa la cuenta de ejemplo del escenario elegido.';

  @override
  String codeSent(String email) {
    return 'Si existe una cuenta para $email, le enviamos un código.';
  }

  @override
  String get authFieldsRequired => 'Completa todos los campos para continuar.';

  @override
  String get newCodeSent => 'Se envió un código nuevo.';

  @override
  String get planSection => 'Plan';

  @override
  String get todaySection => 'Hoy';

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
      other: '$count días',
      one: '1 día',
    );
    return '$_temp0';
  }

  @override
  String daysLeft(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'quedan $count días',
      one: 'queda 1 día',
    );
    return '$_temp0';
  }

  @override
  String planUntil(DateTime date, String left) {
    final intl.DateFormat dateDateFormat = intl.DateFormat.yMMMd(localeName);
    final String dateString = dateDateFormat.format(date);

    return 'Hasta el $dateString ($left)';
  }

  @override
  String get planNoEnd => 'Sin fecha de fin';

  @override
  String playsUsed(int used, int allowance, int left) {
    return 'Partidas: $used de $allowance usadas, quedan $left';
  }

  @override
  String newSongsToday(int left, int limit) {
    return 'Canciones nuevas: quedan $left de $limit';
  }

  @override
  String resetsAt(DateTime time) {
    final intl.DateFormat timeDateFormat = intl.DateFormat.jm(localeName);
    final String timeString = timeDateFormat.format(time);

    return 'Se reinicia a las $timeString (00:00 UTC)';
  }

  @override
  String get voucherLabel => 'Código de cupón';

  @override
  String get redeemCode => 'Canjear código';

  @override
  String get redeeming => 'Canjeando…';

  @override
  String voucherRedeemed(String plan, DateTime date) {
    final intl.DateFormat dateDateFormat = intl.DateFormat.yMMMd(localeName);
    final String dateString = dateDateFormat.format(date);

    return 'Código canjeado. Tu plan es $plan hasta el $dateString.';
  }

  @override
  String get voucherRequired => 'Escribe tu código de cupón.';

  @override
  String get voucherInvalid =>
      'Este código no es válido. Revísalo e inténtalo de nuevo.';

  @override
  String voucherAttempts(DateTime time) {
    final intl.DateFormat timeDateFormat = intl.DateFormat.jm(localeName);
    final String timeString = timeDateFormat.format(time);

    return 'Demasiados códigos incorrectos hoy. Puedes intentarlo de nuevo a las $timeString.';
  }

  @override
  String switchPlanTitle(String newPlan) {
    return '¿Cambiar a $newPlan?';
  }

  @override
  String switchPlanBody(String plan, DateTime date, String left) {
    final intl.DateFormat dateDateFormat = intl.DateFormat.yMMMd(localeName);
    final String dateString = dateDateFormat.format(date);

    return 'Tienes $plan hasta el $dateString ($left).';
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
      other: 'se pierden los $days días que quedan de $plan',
      one: 'se pierde el día que queda de $plan',
    );
    return 'Si canjeas este código, $newPlan empieza ahora por $voucherDays y $_temp0.';
  }

  @override
  String switchPlanAction(String newPlan) {
    return 'Cambiar a $newPlan';
  }

  @override
  String get cancel => 'Cancelar';

  @override
  String get retry => 'Reintentar';

  @override
  String get tryAgain => 'Intentar de nuevo';

  @override
  String get signOut => 'Cerrar sesión';

  @override
  String get deleteSectionText =>
      'Eliminar tu cuenta borra tu plan, tu historial y tu total histórico.';

  @override
  String get deleteAccountEllipsis => 'Eliminar cuenta…';

  @override
  String get deleteAccount => 'Eliminar cuenta';

  @override
  String get deleteTitle => '¿Eliminar tu cuenta?';

  @override
  String get deleteLossPlan => 'Tu plan y los días pagados que queden';

  @override
  String get deleteLossHistory => 'Todas las partidas de tu historial';

  @override
  String get deleteLossTotal => 'Tu total histórico';

  @override
  String get deleteCannotUndo => 'Esto no se puede deshacer.';

  @override
  String get deleteWord => 'ELIMINAR';

  @override
  String get deleteTypeWord => 'Escribe ELIMINAR para confirmar';

  @override
  String get deleteWordMismatch => 'Escribe ELIMINAR para confirmar.';

  @override
  String get deleting => 'Eliminando tu cuenta…';

  @override
  String get deleteFailed =>
      'Tu cuenta no se eliminó por completo. Inténtalo de nuevo para terminar.';

  @override
  String get apiUnreachable =>
      'No se pudo conectar con el servidor. Revisa tu conexión e inténtalo de nuevo.';

  @override
  String get apiValidation =>
      'Algo en la solicitud no era válido. Recarga la página e inténtalo de nuevo.';

  @override
  String get apiRateLimited =>
      'Demasiadas solicitudes en poco tiempo. Espera un momento e inténtalo de nuevo.';

  @override
  String get apiPlanUnavailable =>
      'No se pudo revisar tu plan en este momento. Inténtalo de nuevo en unos minutos.';

  @override
  String get apiServerError =>
      'Algo falló en el servidor. Inténtalo de nuevo en unos minutos.';

  @override
  String get voucherFieldLabel => 'Código';

  @override
  String get deleteWaitNote =>
      'Si cierras este diálogo, quizá no puedas iniciar sesión de nuevo durante hasta una hora mientras termina la eliminación. Pulsa Intentar de nuevo aquí para terminarla ahora.';

  @override
  String get accountBeingDeletedBanner =>
      'Tu cuenta se está eliminando. Inténtalo más tarde.';

  @override
  String get linkLabel => 'Enlace de YouTube';

  @override
  String get linkHelper =>
      'Pega un enlace como https://youtu.be/… o https://www.youtube.com/watch?v=…';

  @override
  String get checkSong => 'Revisar canción';

  @override
  String get checking => 'Revisando…';

  @override
  String get checkingHint =>
      'Revisando la canción… Una canción nueva puede tardar hasta 15 segundos.';

  @override
  String newSongsLeft(int left, int limit) {
    return 'Canciones nuevas restantes hoy: $left de $limit';
  }

  @override
  String get playThisSong => 'Jugar esta canción';

  @override
  String get playCountsAtStart => 'Una partida cuenta cuando pulsas Empezar.';

  @override
  String playsLeft(int left, int allowance) {
    return 'Partidas restantes hoy: $left de $allowance';
  }

  @override
  String playsUsedUp(int allowance, String plan, DateTime time) {
    final intl.DateFormat timeDateFormat = intl.DateFormat.jm(localeName);
    final String timeString = timeDateFormat.format(time);

    return 'Usaste las $allowance partidas de tu plan $plan de hoy. Puedes jugar de nuevo a las $timeString.';
  }

  @override
  String get recentSongs => 'Jugadas recientemente';

  @override
  String get recentEmpty => 'Aquí aparecen las canciones que juegues.';

  @override
  String get recentError => 'No se pudieron cargar tus canciones recientes.';

  @override
  String get recentNotCounted => 'No contada';

  @override
  String get statusAbandoned => 'Abandonada';

  @override
  String get statusExpired => 'Expirada';

  @override
  String get practiceSongs => 'Canciones de práctica';

  @override
  String get developmentBuild => 'Versión de desarrollo';

  @override
  String get playVideoNotFound => 'Este video no existe o es privado.';

  @override
  String get playNotEmbeddable =>
      'El dueño de este video no permite reproducirlo en otros sitios.';

  @override
  String get playTooLong =>
      'Este video dura más de 5 minutos. Typeoke solo admite canciones de hasta 5 minutos.';

  @override
  String get playNoSyncedLyrics =>
      'No se encontró letra sincronizada para esta canción, así que no se puede jugar.';

  @override
  String get playNotASong => 'Este video no parece una canción.';

  @override
  String get playSongNotIdentified =>
      'No se pudo identificar esta canción. Inténtalo de nuevo más tarde.';

  @override
  String get playUnsupportedLanguage =>
      'Esta canción no está en inglés ni en español, o su letra usa letras que Typeoke no admite.';

  @override
  String playResolveLimit(int limit, DateTime time) {
    final intl.DateFormat timeDateFormat = intl.DateFormat.jm(localeName);
    final String timeString = timeDateFormat.format(time);

    return 'Ya revisaste $limit canciones nuevas hoy, el límite diario. Las canciones que ya jugaste siguen funcionando. Puedes revisar canciones nuevas otra vez a las $timeString.';
  }

  @override
  String get playResolveLimitNoSummary =>
      'Llegaste al límite de canciones nuevas de hoy. Las canciones que ya jugaste siguen funcionando.';

  @override
  String get playUpstreamUnavailable =>
      'Un servicio que Typeoke necesita no responde en este momento. Inténtalo de nuevo en unos minutos. Esto no usó ninguna de tus canciones nuevas.';

  @override
  String get apiPlanRequired => 'Tu plan no incluye esto.';

  @override
  String startCountsPlay(int left, int allowance) {
    return 'Empezar cuenta una partida. Partidas restantes hoy: $left de $allowance.';
  }

  @override
  String get starting => 'Empezando…';

  @override
  String get waitingForLyrics => 'Obteniendo la letra… El video espera.';

  @override
  String get leaveTitle => '¿Salir de esta canción?';

  @override
  String get leaveBody =>
      'La partida sigue contando para hoy y su puntaje no se guarda.';

  @override
  String get keepPlaying => 'Seguir jugando';

  @override
  String get leaveSong => 'Salir de la canción';

  @override
  String get playStillCounts => 'Esta partida sigue contando para hoy.';

  @override
  String get songNotResolved =>
      'Hay que revisar esta canción otra vez. Vuelve a Jugar y pega el enlace de nuevo.';

  @override
  String get playsUsedUpNoDetails =>
      'Usaste todas tus partidas de hoy. Inténtalo más tarde.';

  @override
  String get playCountedPressStart =>
      'Esta partida ya cuenta. Pulsa Empezar para comenzar.';

  @override
  String get savingResult => 'Guardando tu resultado…';

  @override
  String retryingSave(int n) {
    return 'No se pudo conectar con el servidor. Intentando de nuevo ($n de 3)…';
  }

  @override
  String get resultNotSaved =>
      'Tu resultado no se guardó. La partida sigue contando para hoy.';

  @override
  String get trySavingAgain => 'Intentar guardar de nuevo';

  @override
  String get notSavedLabel => 'No guardado';

  @override
  String get resultSessionEnded =>
      'Tu resultado no se guardó porque la sesión de juego terminó. La partida sigue contando para hoy.';

  @override
  String get resultAlreadySaved =>
      'Este resultado ya se guardó. Puedes verlo en el Historial.';

  @override
  String get rejectedDamaged =>
      'Esta partida no se puntuó: la grabación de lo que escribiste estaba dañada.';

  @override
  String get rejectedTooFast =>
      'Esta partida no se puntuó: se escribió más rápido de lo que una persona puede.';

  @override
  String get rejectedTooShort =>
      'Esta partida no se puntuó: la canción avanzó más rápido que el tiempo real.';

  @override
  String get rejectedOther => 'Esta partida no se puntuó.';

  @override
  String get rejectedStillCounts =>
      'Igual cuenta como una de las partidas de hoy.';

  @override
  String get sessionExpiredTitle => 'Inicia sesión de nuevo';

  @override
  String get signInAgainBody =>
      'Tu sesión expiró. Inicia sesión de nuevo para continuar.';

  @override
  String get leaveUnsentTitle => '¿Salir sin guardar?';

  @override
  String get leaveUnsentBody =>
      'Tu resultado aún no se ha guardado. Si sales, se descarta. La partida sigue contando para hoy.';

  @override
  String get stay => 'Quedarme';

  @override
  String get lifetimeTotal => 'Total histórico';

  @override
  String get historyEmpty =>
      'Aún no hay partidas. Juega una canción y aquí aparecerán tus puntajes.';

  @override
  String get goToPlay => 'Ir a Jugar';

  @override
  String get historyError => 'No se pudo cargar tu historial.';

  @override
  String get loadMore => 'Cargar más';

  @override
  String get accentsIgnored => 'Acentos ignorados';

  @override
  String get accentsCounted => 'Acentos contados';

  @override
  String get caseIgnored => 'Mayúsculas ignoradas';

  @override
  String get caseCounted => 'Mayúsculas contadas';

  @override
  String get jumped => 'Saltada';

  @override
  String statusNotCounted(String reason) {
    return 'No contada: $reason';
  }

  @override
  String get reasonDamaged =>
      'la grabación de lo que escribiste estaba dañada.';

  @override
  String get reasonTooFast =>
      'se escribió más rápido de lo que una persona puede.';

  @override
  String get reasonTooShort =>
      'la canción avanzó más rápido que el tiempo real.';

  @override
  String get optionSpeed => 'Velocidad';

  @override
  String get currentLineLabel => 'Línea actual';

  @override
  String get resultOnTime => 'ON TIME';

  @override
  String get resultLate => 'LATE';

  @override
  String get resultMiss => 'MISS';

  @override
  String get timeBarExtra => 'Tiempo extra';

  @override
  String get timeBarWait => 'Espera';

  @override
  String timeBarSeconds(int n) {
    return '$n s';
  }

  @override
  String resultsPerfectLine(String bonus) {
    return '+$bonus línea perfecta';
  }

  @override
  String get speedRefused =>
      'Este video no acepta esa velocidad. No se guardó ningún resultado. La partida sigue contando para hoy.';

  @override
  String get playAtNormalSpeed => 'Jugar a 1x';

  @override
  String historySpeed(String speed) {
    return 'Velocidad $speed';
  }

  @override
  String popupPoints(String points) {
    return '+$points';
  }
}
