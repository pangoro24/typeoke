import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/app/runtime_config.dart';

const _url = 'https://api.example.test/';
const _client = 'abc123DEF456';

RuntimeConfig _resolve({
  required bool development,
  String url = _url,
  String client = _client,
  String region = 'us-east-1',
}) => RuntimeConfig.resolve(
  development: development,
  apiBaseUrl: url,
  cognitoClientId: client,
  region: region,
);

List<String> _problems(RuntimeConfig config) =>
    (config as ConfigurationErrorConfig).problems;

void main() {
  group('with every value', () {
    for (final development in [false, true]) {
      test('uses the server (development: $development)', () {
        final config = _resolve(development: development) as ServerConfig;
        expect(config.apiBaseUrl, 'https://api.example.test');
        expect(config.cognitoClientId, _client);
        expect(config.region, 'us-east-1');
      });
    }
  });

  test('strips every trailing slash of the base URL', () {
    final config = _resolve(
      development: false,
      url: 'https://api.example.test//',
    ) as ServerConfig;
    expect(config.apiBaseUrl, 'https://api.example.test');
  });

  group('without values', () {
    test('a development build uses the simulated server', () {
      expect(
        _resolve(development: true, url: '', client: ''),
        isA<SimulatedServerConfig>(),
      );
    });

    test('a release build is a configuration error', () {
      final config = _resolve(development: false, url: '', client: '');
      expect(_problems(config), [
        'TYPEOKE_API_URL is missing',
        'TYPEOKE_CLIENT_ID is missing',
      ]);
    });
  });

  group('with wrong values', () {
    test('a partial development configuration is an error', () {
      expect(_problems(_resolve(development: true, client: '')), [
        'TYPEOKE_CLIENT_ID is missing',
      ]);
    });

    for (final url in [
      'http://api.example.test',
      'https://',
      'https://user@api.example.test',
      'https://api.example.test/?a=b',
      'not a url',
    ]) {
      test('rejects the API URL "$url"', () {
        expect(_problems(_resolve(development: false, url: url)), [
          'TYPEOKE_API_URL is not an https URL',
        ]);
      });
    }

    test('rejects a malformed client id and another Region', () {
      final config = _resolve(
        development: false,
        client: 'bad id!',
        region: 'eu-west-1',
      );
      expect(_problems(config), [
        'TYPEOKE_CLIENT_ID is malformed',
        'TYPEOKE_REGION must be us-east-1',
      ]);
    });

    test('never repeats a value in the problem text', () {
      final config = _resolve(
        development: false,
        url: 'http://secret.example.test',
        client: 'bad id!',
      );
      expect(_problems(config).join(' '), isNot(contains('secret')));
      expect(_problems(config).join(' '), isNot(contains('bad id')));
    });
  });

  test('the build defines are absent in a test run', () {
    expect(
      RuntimeConfig.resolve(development: true),
      isA<SimulatedServerConfig>(),
    );
    expect(
      RuntimeConfig.resolve(development: false),
      isA<ConfigurationErrorConfig>(),
    );
  });
}
