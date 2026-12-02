import 'dart:convert';

import 'package:http/http.dart' as http;

const posBase = 'https://lanabeauty.lanatech.ovh/functions/v1';
const publishableKey = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);
final _token = RegExp(r'^[0-9a-f]{64}$');
final _code = RegExp(r'^[0-9a-f]{32}$');
String normalizeCode(String code) =>
    code.trim().toLowerCase().replaceAll(RegExp(r'[\s-]'), '');
bool isActivationCode(String code) => _code.hasMatch(code);

class DeviceRegistration {
  final String deviceId, tenantId, establishmentId, token;
  final DateTime initialExpiry;
  DeviceRegistration._(
    this.deviceId,
    this.tenantId,
    this.establishmentId,
    this.token,
    this.initialExpiry,
  );
  factory DeviceRegistration.fromJson(Map<String, dynamic> data) {
    final d = data['device_id'],
        t = data['tenant_id'],
        e = data['establishment_id'],
        k = data['device_token'],
        end = data['subscription_ends_at'];
    if (d is! String ||
        !_uuid.hasMatch(d) ||
        t is! String ||
        !_uuid.hasMatch(t) ||
        e is! String ||
        !_uuid.hasMatch(e) ||
        k is! String ||
        !_token.hasMatch(k) ||
        end is! String) {
      throw const FormatException('Invalid registration');
    }
    return DeviceRegistration._(d, t, e, k, DateTime.parse(end));
  }
  Map<String, dynamic> toJson() => {
    'device_id': deviceId,
    'tenant_id': tenantId,
    'establishment_id': establishmentId,
    'device_token': token,
    'subscription_ends_at': initialExpiry.toIso8601String(),
  };
}

class PosApiError implements Exception {
  final String message;
  const PosApiError(this.message);
}

class PosApi {
  final http.Client client;
  final String key;
  PosApi(this.client, {this.key = publishableKey});
  Future<http.Response> _post(
    String endpoint,
    Map<String, dynamic> body,
  ) async {
    if (!key.startsWith('sb_publishable_')) {
      throw const PosApiError(
        'Clé publique absente ou incorrecte. Contactez LANATECH.',
      );
    }
    final request = http.Request('POST', Uri.parse('$posBase/$endpoint'))
      ..followRedirects = false
      ..headers.addAll({'apikey': key, 'Content-Type': 'application/json'})
      ..body = jsonEncode(body);
    final response = await client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 25));
    if (response.statusCode == 429) {
      throw const PosApiError('Trop de demandes. Réessayez dans une minute.');
    }
    return response;
  }

  Future<DeviceRegistration> activate(String code) async {
    if (!isActivationCode(code)) {
      throw const PosApiError(
        'Code invalide : 32 caractères hexadécimaux attendus.',
      );
    }
    final r = await _post('pos-activate', {'code': code});
    if (r.statusCode == 403) {
      throw const PosApiError(
        'Activation refusée : code utilisé, expiré, inconnu ou abonnement non autorisé.',
      );
    }
    if (r.statusCode != 200) {
      throw const PosApiError(
        'Activation non confirmée. Réessayez ou contactez LANATECH.',
      );
    }
    return DeviceRegistration.fromJson(
      jsonDecode(r.body) as Map<String, dynamic>,
    );
  }

  Future<bool> validate(DeviceRegistration device) async {
    final r = await _post('pos-validate', {
      'device_id': device.deviceId,
      'device_token': device.token,
    });
    if (r.statusCode == 403) return false;
    if (r.statusCode != 200) {
      throw const PosApiError(
        'Serveur indisponible. Vérifiez votre connexion et réessayez.',
      );
    }
    if ((jsonDecode(r.body) as Map<String, dynamic>)['valid'] != true) {
      throw const PosApiError('Réponse serveur invalide.');
    }
    return true;
  }
}
