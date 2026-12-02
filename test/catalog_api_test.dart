import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lana_beauty/pos_api.dart';

void main() {
  const id = '10000000-0000-4000-8000-000000000001';
  const other = '20000000-0000-4000-8000-000000000001';
  final d = DeviceRegistration.fromJson({
    'device_id': id,
    'tenant_id': id,
    'establishment_id': id,
    'device_token': 'a' * 64,
    'subscription_ends_at': '2027-01-01T00:00:00Z',
  });
  final s = PosSession(
    PosContext(other, 'Demo', id, id, 'owner', {'catalog.read'}),
    'b' * 64,
    DateTime.utc(2027),
  );
  final payload = {
    'tenant_id': id,
    'establishment_id': id,
    'currency': 'MAD',
    'items': [
      {'name': 'Brushing', 'price_ttc': 90},
    ],
  };
  PosApi api(Map<String, dynamic> data, [int status = 200]) => PosApi(
    MockClient((r) async => http.Response(jsonEncode(data), status)),
    key: 'sb_publishable_test',
  );
  test('catalog sends credentials and reads local price', () async {
    final client = PosApi(
      MockClient((r) async {
        expect(r.url.path.endsWith('/pos-catalog'), isTrue);
        expect(jsonDecode(r.body), {
          'device_id': id,
          'device_token': 'a' * 64,
          'session_token': 'b' * 64,
        });
        return http.Response(jsonEncode(payload), 200);
      }),
      key: 'sb_publishable_test',
    );
    expect(
      (await client.readBusinessData(
        d,
        s,
        'pos-catalog',
      ))['items'][0]['price_ttc'],
      90,
    );
  });
  test('planning accepts empty arrays', () async {
    final data = {
      'tenant_id': id,
      'establishment_id': id,
      'resources': [],
      'requirements': [],
      'skills': [],
    };
    expect(
      (await api(data)
          .readBusinessData(d, s, 'pos-planning-resources'))['skills'],
      isEmpty,
    );
  });
  test('wrong tenant or establishment rejected', () async {
    await expectLater(
      api({...payload, 'tenant_id': other})
          .readBusinessData(d, s, 'pos-catalog'),
      throwsFormatException,
    );
    await expectLater(
      api({...payload, 'establishment_id': other})
          .readBusinessData(d, s, 'pos-catalog'),
      throwsFormatException,
    );
  });
  test('denied session fails closed', () async {
    await expectLater(
      api({}, 403).readBusinessData(d, s, 'pos-catalog'),
      throwsA(isA<PosAccessDenied>()),
    );
  });
  test('malformed arrays rejected', () async {
    await expectLater(
      api({
        ...payload,
        'items': [123],
      }).readBusinessData(d, s, 'pos-catalog'),
      throwsFormatException,
    );
  });
}
