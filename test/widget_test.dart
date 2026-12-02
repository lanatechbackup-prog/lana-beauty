import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lana_beauty/pos_api.dart';

void main() {
  final id = '10000000-0000-4000-8000-000000000001';
  final token = List.filled(64, 'a').join();
  final fixture = {
    'device_id': id,
    'tenant_id': id,
    'establishment_id': id,
    'device_token': token,
    'subscription_ends_at': '2027-01-01T00:00:00Z',
  };
  test('normalizes and validates activation codes', () {
    final code = List.filled(32, 'a').join();
    expect(normalizeCode(' $code '), code);
    expect(isActivationCode(code), isTrue);
    expect(isActivationCode('invalid'), isFalse);
  });
  test('rejects malformed credentials', () {
    expect(
      () => DeviceRegistration.fromJson({...fixture, 'device_token': 'bad'}),
      throwsFormatException,
    );
  });
  test('activation and validation API payloads', () async {
    final api = PosApi(
      MockClient((request) async {
        expect(request.headers['apikey'], 'sb_publishable_test');
        if (request.url.path.endsWith('/pos-activate')) {
          expect(jsonDecode(request.body), {
            'code': List.filled(32, 'a').join(),
          });
          return http.Response(jsonEncode(fixture), 200);
        }
        expect(jsonDecode(request.body), {
          'device_id': id,
          'device_token': token,
        });
        return http.Response('{"valid":true}', 200);
      }),
      key: 'sb_publishable_test',
    );
    final registration = await api.activate(List.filled(32, 'a').join());
    expect(await api.validate(registration), isTrue);
  });
  test('revoked device fails closed', () async {
    final api = PosApi(
      MockClient((_) async => http.Response('{"valid":false}', 403)),
      key: 'sb_publishable_test',
    );
    expect(await api.validate(DeviceRegistration.fromJson(fixture)), isFalse);
  });
}
