import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lana_beauty/pos_api.dart';

void main() {
  const id = '10000000-0000-4000-8000-000000000001';
  const user = '20000000-0000-4000-8000-000000000001';
  final token = 'a' * 64;
  final sessionToken = 'b' * 64;
  final d = DeviceRegistration.fromJson({
    'device_id': id,
    'tenant_id': id,
    'establishment_id': id,
    'device_token': token,
    'subscription_ends_at': '2027-01-01T00:00:00Z',
  });
  final context = {
    'user_id': user,
    'display_name': 'Demo',
    'tenant_id': id,
    'establishment_id': id,
    'role': 'cashier',
    'permissions': ['sales.create'],
  };
  final login = {
    ...context,
    'session_token': sessionToken,
    'expires_at': '2027-01-01T00:00:00Z',
  };
  final credential = {'device_id': id, 'device_token': token};
  test('employee list and exact device payload', () async {
    final api = PosApi(
      MockClient((r) async {
        expect(r.url.path.endsWith('/pos-employees'), isTrue);
        expect(jsonDecode(r.body), credential);
        return http.Response(
          jsonEncode({
            'employees': [
              {'user_id': user, 'display_name': 'Demo'},
            ],
          }),
          200,
        );
      }),
      key: 'sb_publishable_test',
    );
    expect((await api.employees(d)).single.userId, user);
  });
  test('login, current permissions and logout payloads', () async {
    final api = PosApi(
      MockClient((r) async {
        expect(r.headers['apikey'], 'sb_publishable_test');
        if (r.url.path.endsWith('/pos-login')) {
          expect(jsonDecode(r.body), {
            ...credential,
            'user_id': user,
            'pin': '123456',
          });
          return http.Response(jsonEncode(login), 200);
        }
        expect(jsonDecode(r.body), {
          ...credential,
          'session_token': sessionToken,
        });
        if (r.url.path.endsWith('/pos-session')) {
          return http.Response(
            jsonEncode({...context, 'permissions': []}),
            200,
          );
        }
        expect(r.url.path.endsWith('/pos-logout'), isTrue);
        return http.Response('{"logged_out":true}', 200);
      }),
      key: 'sb_publishable_test',
    );
    final s = await api.login(d, user, '123456');
    expect(s.context.permissions.contains('sales.create'), isTrue);
    expect((await api.session(d, s)).permissions, isEmpty);
    await api.logout(d, s);
  });
  test('incorrect PIN and revoked session rejected', () async {
    final api = PosApi(
      MockClient((_) async => http.Response('{}', 403)),
      key: 'sb_publishable_test',
    );
    await expectLater(
      api.login(d, user, '123456'),
      throwsA(isA<PosAccessDenied>()),
    );
    await expectLater(
      api.session(d, PosSession.fromJson(login)),
      throwsA(isA<PosAccessDenied>()),
    );
  });
  test('invalid tenant context fails closed', () async {
    final api = PosApi(
      MockClient(
        (_) async =>
            http.Response(jsonEncode({...login, 'tenant_id': user}), 200),
      ),
      key: 'sb_publishable_test',
    );
    await expectLater(api.login(d, user, '123456'), throwsFormatException);
  });
  test('invalid PIN never sends request', () async {
    final api = PosApi(
      MockClient((_) async => throw StateError('Unexpected request')),
      key: 'sb_publishable_test',
    );
    await expectLater(api.login(d, user, '123'), throwsA(isA<PosApiError>()));
  });
}
