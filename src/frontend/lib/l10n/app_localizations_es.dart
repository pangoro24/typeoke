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
  String get songListTitle => 'Canciones';

  @override
  String get songListIntro => 'Elige una canción para jugar.';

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
  String get optionsTitle => 'Comparación de palabras';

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
      'Escribe la palabra resaltada y pulsa Espacio o Intro.';

  @override
  String get typingHintReady => 'Pulsa Empezar y escribe aquí.';

  @override
  String get noticeKeyboardLost =>
      'El área de escritura perdió el teclado. Haz clic aquí, o pulsa Tab hasta seleccionarla, para seguir escribiendo.';

  @override
  String get lineNotYet => 'Todavía no';

  @override
  String get wordLockedLabel => 'Palabra actual, espera a que empiece la línea';

  @override
  String get wordCurrentLabel => 'Palabra actual';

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
  String resultsLineBonus(String bonus) {
    return '+$bonus de bonificación de línea';
  }

  @override
  String get playAgain => 'Jugar de nuevo';

  @override
  String get exportRecording => 'Exportar grabación';

  @override
  String get exportDone => 'Grabación exportada.';
}
