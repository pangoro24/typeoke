import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/api/api_client.dart';
import 'package:typeoke_frontend/api/api_errors.dart';

/// `flutter test` runs from the package root, `src/frontend`.
String _read(String path) => File('../../$path').readAsStringSync();

Set<String> _enumAfter(String text, String start) {
  final block = RegExp('$start[\\s\\S]*?reason:[\\s\\S]*?enum: \\[([^\\]]*)\\]')
      .firstMatch(text)!
      .group(1)!;
  return block.split(',').map((s) => s.trim()).toSet();
}

void main() {
  final openapi = _read('docs/openapi.yaml');

  test('every error code of docs/openapi.yaml is handled, and no other', () {
    final inFile = RegExp(r'code: \{const: ([A-Z_]+)\}')
        .allMatches(openapi)
        .map((m) => m.group(1)!)
        .toSet();
    // Every error schema carries one `x-status`; a code written in another
    // spelling would not be seen by the pattern above, and this catches it.
    final errorSchemas = RegExp(r'x-status:').allMatches(openapi).length;
    expect(inFile, isNotEmpty);
    expect(inFile.length, errorSchemas);
    final handled = {
      for (final code in ApiErrorCode.values)
        if (code.wire != null) code.wire!,
    };
    expect(handled, inFile);
  });

  test(
    'the PLAY_REJECTED and history reasons of docs/openapi.yaml are handled',
    () {
      final handled = {for (final r in PlayRejectedReason.values) r.wire};
      expect(_enumAfter(openapi, 'ErrorPlayRejected:'), handled);
      expect(_enumAfter(openapi, 'PlayHistoryEntry:'), handled);
    },
  );

  test('route timeouts are a little above the integration timeouts', () {
    final template = _read('template.yaml');
    final integrations = {
      for (final m in RegExp(
        r'  (\w+Integration):\n[\s\S]*?TimeoutInMillis: (\d+)',
      ).allMatches(template))
        m.group(1)!: Duration(milliseconds: int.parse(m.group(2)!)),
    };
    final integrationOfRoute = {
      for (final m in RegExp(
        r'RouteKey: (.+)\n[\s\S]*?Target: !Sub integrations/\$\{(\w+)\}',
      ).allMatches(template))
        m.group(1)!: m.group(2)!,
    };
    const routeKeys = {
      ApiRoute.resolveSong: 'POST /v1/songs/resolve',
      ApiRoute.startSession: 'POST /v1/sessions',
      ApiRoute.finishSession: 'POST /v1/sessions/{sessionId}/finish',
      ApiRoute.getAccount: 'GET /v1/me',
      ApiRoute.listPlays: 'GET /v1/me/plays',
      ApiRoute.redeemVoucher: 'POST /v1/me/vouchers',
      ApiRoute.deleteAccount: 'DELETE /v1/me',
    };
    expect(integrationOfRoute.length, ApiRoute.values.length);
    for (final route in ApiRoute.values) {
      final integration = integrations[integrationOfRoute[routeKeys[route]]]!;
      expect(route.timeout, greaterThan(integration), reason: '$route');
      expect(
        route.timeout - integration,
        lessThanOrEqualTo(const Duration(seconds: 5)),
        reason: '$route',
      );
    }
  });
}
