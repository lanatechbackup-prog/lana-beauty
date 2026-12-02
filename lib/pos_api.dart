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
    if (response.statusCode == 429)
      throw const PosApiError('Trop de demandes. Réessayez dans une minute.');
    return response;
  }

  Future<DeviceRegistration> activate(String code) async {
    if (!isActivationCode(code))
      throw const PosApiError(
        'Code invalide : 32 caractères hexadécimaux attendus.',
      );
    final r = await _post('pos-activate', {'code': code});
    if (r.statusCode == 403)
      throw const PosApiError(
        'Activation refusée : code utilisé, expiré, inconnu ou abonnement non autorisé.',
      );
    if (r.statusCode != 200)
      throw const PosApiError(
        'Activation non confirmée. Réessayez ou contactez LANATECH.',
      );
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
    if (r.statusCode != 200)
      throw const PosApiError(
        'Serveur indisponible. Vérifiez votre connexion et réessayez.',
      );
    if ((jsonDecode(r.body) as Map<String, dynamic>)['valid'] != true)
      throw const PosApiError('Réponse serveur invalide.');
    return true;
  }

  Map<String, dynamic> _deviceBody(DeviceRegistration d) => {
    'device_id': d.deviceId,
    'device_token': d.token,
  };
  Map<String, dynamic> _object(http.Response r) {
    if (r.statusCode == 403 || r.statusCode == 401) {
      throw const PosAccessDenied();
    }
    if (r.statusCode != 200) {
      throw const PosApiError('Service indisponible. Réessayez.');
    }
    final data = jsonDecode(r.body);
    if (data is! Map<String, dynamic>) {
      throw const FormatException('Invalid response');
    }
    return data;
  }

  Future<List<PosEmployee>> employees(DeviceRegistration d) async {
    final data = _object(await _post('pos-employees', _deviceBody(d)));
    final list = data['employees'];
    if (list is! List) {
      throw const FormatException('Invalid employees');
    }
    return list
        .map((e) => PosEmployee.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<PosSession> login(
    DeviceRegistration d,
    String userId,
    String pin,
  ) async {
    if (!_uuid.hasMatch(userId) || !RegExp(r'^[0-9]{6}$').hasMatch(pin)) {
      throw const PosApiError('Code PIN invalide.');
    }
    final data = _object(
      await _post('pos-login', {
        ..._deviceBody(d),
        'user_id': userId,
        'pin': pin,
      }),
    );
    final session = PosSession.fromJson(data);
    session.context.checkBinding(d, userId);
    return session;
  }

  Future<PosContext> session(DeviceRegistration d, PosSession s) async {
    final data = _object(
      await _post('pos-session', {..._deviceBody(d), 'session_token': s.token}),
    );
    final context = PosContext.fromJson(data);
    context.checkBinding(d, s.context.userId);
    return context;
  }

  Future<Map<String, dynamic>> readBusinessData(
    DeviceRegistration d,
    PosSession s,
    String endpoint,
  ) async {
    if (!['pos-catalog', 'pos-planning-resources'].contains(endpoint)) {
      throw ArgumentError('Unsupported endpoint');
    }
    s.context.checkBinding(d, s.context.userId);
    final data = _object(
      await _post(endpoint, {..._deviceBody(d), 'session_token': s.token}),
    );
    if (data['tenant_id'] != d.tenantId ||
        data['establishment_id'] != d.establishmentId) {
      throw const FormatException('Invalid business data binding');
    }
    final fields = endpoint == 'pos-catalog'
        ? ['items']
        : ['resources', 'requirements', 'skills'];
    for (final field in fields) {
      final value = data[field];
      if (value is! List || value.any((v) => v is! Map<String, dynamic>)) {
        throw const FormatException('Invalid business data list');
      }
    }
    if (endpoint == 'pos-catalog' && data['currency'] is! String) {
      throw const FormatException('Invalid currency');
    }
    return data;
  }

  Future<void> logout(DeviceRegistration d, PosSession s) async {
    final data = _object(
      await _post('pos-logout', {..._deviceBody(d), 'session_token': s.token}),
    );
    if (data['logged_out'] != true) {
      throw const FormatException('Logout not confirmed');
    }
  }
}

class PosAccessDenied extends PosApiError {
  const PosAccessDenied()
    : super('Accès refusé : vérifiez le PIN, la session ou la licence.');
}

class PosEmployee {
  final String userId, name;
  const PosEmployee(this.userId, this.name);
  factory PosEmployee.fromJson(Map<String, dynamic> json) {
    final id = json['user_id'], name = json['display_name'];
    if (id is! String ||
        !_uuid.hasMatch(id) ||
        name is! String ||
        name.trim().isEmpty) {
      throw const FormatException('Invalid employee');
    }
    return PosEmployee(id, name);
  }
}

class PosContext {
  final String userId, name, tenantId, establishmentId, role;
  final Set<String> permissions;
  PosContext(
    this.userId,
    this.name,
    this.tenantId,
    this.establishmentId,
    this.role,
    Set<String> permissions,
  ) : permissions = Set.unmodifiable(permissions);
  factory PosContext.fromJson(Map<String, dynamic> json) {
    final e = PosEmployee.fromJson(json);
    final t = json['tenant_id'],
        s = json['establishment_id'],
        r = json['role'],
        p = json['permissions'];
    if (t is! String ||
        !_uuid.hasMatch(t) ||
        s is! String ||
        !_uuid.hasMatch(s) ||
        r is! String ||
        !['owner', 'manager', 'cashier', 'practitioner'].contains(r) ||
        p is! List ||
        p.any((v) => v is! String)) {
      throw const FormatException('Invalid session context');
    }
    return PosContext(e.userId, e.name, t, s, r, p.cast<String>().toSet());
  }
  void checkBinding(DeviceRegistration d, String user) {
    if (tenantId != d.tenantId ||
        establishmentId != d.establishmentId ||
        userId != user) {
      throw const FormatException('Invalid session binding');
    }
  }
}

class PosSession {
  final PosContext context;
  final String token;
  final DateTime expiresAt;
  const PosSession(this.context, this.token, this.expiresAt);
  factory PosSession.fromJson(Map<String, dynamic> json) {
    final token = json['session_token'], expires = json['expires_at'];
    if (token is! String || !_token.hasMatch(token) || expires is! String) {
      throw const FormatException('Invalid session');
    }
    return PosSession(
      PosContext.fromJson(json),
      token,
      DateTime.parse(expires),
    );
  }
}
