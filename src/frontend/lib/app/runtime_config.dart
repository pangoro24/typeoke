/// Runtime configuration of the app, read from `--dart-define` values.
///
/// The values are public by design (API base URL, Cognito client id, Region);
/// there is no committed configuration file. A release build with a missing or
/// malformed value is a configuration error and makes no request; a
/// development build without values uses the simulated server (requirements
/// 15.6 and 14.7, assumption A24).
library;

import 'build_flags.dart';

const String _apiBaseUrlDefine = String.fromEnvironment('TYPEOKE_API_URL');
const String _clientIdDefine = String.fromEnvironment('TYPEOKE_CLIENT_ID');
const String _regionDefine = String.fromEnvironment(
  'TYPEOKE_REGION',
  defaultValue: requiredRegion,
);

/// The only Region the app talks to.
const String requiredRegion = 'us-east-1';

/// What the app does with the configuration it was built with.
sealed class RuntimeConfig {
  const RuntimeConfig();

  /// Resolves the configuration of this build.
  ///
  /// [development] is the build flag; tests pass the values directly.
  factory RuntimeConfig.resolve({
    bool? development,
    String apiBaseUrl = _apiBaseUrlDefine,
    String cognitoClientId = _clientIdDefine,
    String region = _regionDefine,
  }) {
    final isDevelopment = development ?? developmentBuild;
    final url = apiBaseUrl.trim();
    final clientId = cognitoClientId.trim();
    final anyValue = url.isNotEmpty || clientId.isNotEmpty;

    if (isDevelopment && !anyValue) return const SimulatedServerConfig();

    final problems = <String>[
      if (url.isEmpty)
        'TYPEOKE_API_URL is missing'
      else if (!_isHttpsBase(url))
        'TYPEOKE_API_URL is not an https URL',
      if (clientId.isEmpty)
        'TYPEOKE_CLIENT_ID is missing'
      else if (!_clientIdPattern.hasMatch(clientId))
        'TYPEOKE_CLIENT_ID is malformed',
      if (region != requiredRegion) 'TYPEOKE_REGION must be $requiredRegion',
    ];
    if (problems.isNotEmpty) {
      // A development build with only part of the values is a mistake worth
      // showing; the values themselves are never put in the message.
      return ConfigurationErrorConfig(problems);
    }
    return ServerConfig(
      apiBaseUrl: url.replaceAll(RegExp(r'/+$'), ''),
      cognitoClientId: clientId,
      region: region,
    );
  }
}

/// The app talks to the real API and Cognito.
final class ServerConfig extends RuntimeConfig {
  const ServerConfig({
    required this.apiBaseUrl,
    required this.cognitoClientId,
    required this.region,
  });

  /// The API base URL without a trailing slash.
  final String apiBaseUrl;

  /// The public client id of the Cognito user pool client.
  final String cognitoClientId;

  /// The Cognito Region.
  final String region;
}

/// A development build without values: the app uses the simulated server.
final class SimulatedServerConfig extends RuntimeConfig {
  const SimulatedServerConfig();
}

/// A build that cannot reach the backend: the app shows a plain configuration
/// error screen and makes no request.
final class ConfigurationErrorConfig extends RuntimeConfig {
  const ConfigurationErrorConfig(this.problems);

  /// Which defines are wrong, by name; never their values.
  final List<String> problems;
}

final RegExp _clientIdPattern = RegExp(r'^[A-Za-z0-9]{1,128}$');

bool _isHttpsBase(String value) {
  final uri = Uri.tryParse(value);
  return uri != null &&
      uri.scheme == 'https' &&
      uri.host.isNotEmpty &&
      !uri.hasQuery &&
      !uri.hasFragment &&
      uri.userInfo.isEmpty;
}
