import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'pos_api.dart';

void main() => runApp(const LanaBeautyApp());

class LanaBeautyApp extends StatelessWidget {
  const LanaBeautyApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'LANA BEAUTY',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF31685F)),
      scaffoldBackgroundColor: const Color(0xFFF5F7F6),
    ),
    home: const ActivationPage(),
  );
}

class ActivationPage extends StatefulWidget {
  const ActivationPage({super.key});
  @override
  State<ActivationPage> createState() => _ActivationPageState();
}

class _ActivationPageState extends State<ActivationPage>
    with WidgetsBindingObserver {
  static const storageKey = 'lana_pos_registration_v1';
  final storage = const FlutterSecureStorage();
  final codeController = TextEditingController();
  final client = http.Client();
  late final api = PosApi(client);
  DeviceRegistration? device;
  bool busy = true, valid = false, loaded = false;
  String? message;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(load());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        loaded &&
        device != null &&
        !busy) {
      unawaited(check());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    codeController.dispose();
    client.close();
    super.dispose();
  }

  String errorMessage(Object e) => e is PosApiError
      ? e.message
      : 'Connexion ou stockage indisponible. Vérifiez la connexion et contactez LANATECH si le problème persiste.';
  Future<void> load() async {
    if (!mounted) return;
    setState(() {
      busy = true;
      valid = false;
      message = null;
    });
    try {
      final raw = await storage.read(key: storageKey);
      if (!mounted) return;
      device = raw == null
          ? null
          : DeviceRegistration.fromJson(
              jsonDecode(raw) as Map<String, dynamic>,
            );
      loaded = true;
      if (device != null) {
        await check();
        return;
      }
      setState(() {
        busy = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          loaded = false;
          message =
              'Stockage local illisible. Réessayez ou contactez LANATECH.';
        });
      }
    }
  }

  Future<void> check() async {
    final current = device;
    if (current == null || !mounted) return;
    setState(() {
      busy = true;
      valid = false;
      message = null;
    });
    try {
      final ok = await api.validate(current);
      if (mounted) {
        setState(() {
          valid = ok;
          message = ok ? null : 'Tablette non autorisée ou abonnement indisponible. Contactez LANATECH.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          message = errorMessage(e);
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  Future<void> activateDevice() async {
    if (busy || !loaded || device != null) return;
    final code = normalizeCode(codeController.text);
    if (!isActivationCode(code)) {
      setState(() {
        message = 'Saisissez les 32 caractères du code fourni par LANATECH.';
      });
      return;
    }
    setState(() {
      busy = true;
      valid = false;
      message = null;
    });
    bool received = false;
    try {
      final registration = await api.activate(code);
      received = true;
      await storage.write(
        key: storageKey,
        value: jsonEncode(registration.toJson()),
      );
      if (!mounted) return;
      codeController.clear();
      device = registration;
      await check();
    } catch (e) {
      if (mounted) {
        setState(() {
          message = received
              ? 'Activation reçue mais non sauvegardée. Contactez LANATECH pour vérifier le poste et réémettre un code si nécessaire.'
              : errorMessage(e);
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'LANA BEAUTY',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: 2,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'POS • LANATECH',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 28),
                  Card(
                    elevation: 0,
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Icon(
                            valid
                                ? Icons.verified_outlined
                                : Icons.tablet_android,
                            size: 48,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            valid
                                ? 'Tablette autorisée'
                                : (device == null
                                      ? 'Activation du poste'
                                      : 'Vérification de la licence'),
                            textAlign: TextAlign.center,
                            style: theme.textTheme.headlineSmall,
                          ),
                          const SizedBox(height: 16),
                          if (busy) ...[
                            const LinearProgressIndicator(),
                            const SizedBox(height: 16),
                          ],
                          if (loaded && device == null) ...[
                            const Text(
                              'Saisissez le code d’activation fourni par LANATECH.',
                            ),
                            const SizedBox(height: 16),
                            TextField(
                              controller: codeController,
                              enabled: !busy,
                              obscureText: true,
                              autocorrect: false,
                              enableSuggestions: false,
                              decoration: const InputDecoration(
                                labelText: 'Code d’activation',
                                border: OutlineInputBorder(),
                              ),
                              onSubmitted: (_) => unawaited(activateDevice()),
                            ),
                            const SizedBox(height: 16),
                            FilledButton(
                              onPressed: busy ? null : activateDevice,
                              child: const Padding(
                                padding: EdgeInsets.all(12),
                                child: Text('Activer la tablette'),
                              ),
                            ),
                          ],
                          if (device != null) ...[
                            if (valid) ...[
                              const Text(
                                'Connexion au serveur validée. Le module d’identification des employés sera ajouté à la prochaine version.',
                              ),
                              const SizedBox(height: 14),
                              SelectableText('Poste : ${device!.deviceId}'),
                              SelectableText(
                                'Établissement : ${device!.establishmentId}',
                              ),
                            ] else
                              const Text(
                                'Accès bloqué tant que le serveur n’a pas confirmé l’autorisation.',
                              ),
                            const SizedBox(height: 16),
                            OutlinedButton(
                              onPressed: busy ? null : check,
                              child: const Text('Vérifier la licence'),
                            ),
                          ],
                          if (!loaded && !busy)
                            OutlinedButton(
                              onPressed: load,
                              child: const Text('Réessayer'),
                            ),
                          if (message != null) ...[
                            const SizedBox(height: 16),
                            Text(
                              message!,
                              style: TextStyle(color: theme.colorScheme.error),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'V0.0.1 • Version de test — aucune opération de caisse',
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
