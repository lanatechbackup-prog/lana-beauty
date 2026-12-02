import 'dart:async';

import 'package:flutter/material.dart';

import 'pos_api.dart';
import 'catalog_page.dart';

String roleLabel(String role) =>
    const {
      'owner': 'Propriétaire',
      'manager': 'Gérant',
      'cashier': 'Caissier',
      'practitioner': 'Praticien',
    }[role] ??
    role;

// The device registration remains in secure storage, but employee sessions and PINs
// are memory-only. The server remains authoritative for all future business calls.
class EmployeePage extends StatefulWidget {
  final PosApi api;
  final DeviceRegistration device;
  final Future<void> Function() onCheckDevice;
  const EmployeePage({
    super.key,
    required this.api,
    required this.device,
    required this.onCheckDevice,
  });
  @override
  State<EmployeePage> createState() => _EmployeePageState();
}

class _EmployeePageState extends State<EmployeePage>
    with WidgetsBindingObserver {
  List<PosEmployee> employees = [];
  PosEmployee? selected;
  String pin = '';
  PosSession? session;
  PosContext? access;
  bool busy = true;
  bool suspended = false;
  int generation = 0;
  String? message;
  Timer? timer;
  String? module;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(refresh());
    timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!suspended && !busy && session != null) {
        unawaited(checkSession());
      }
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!suspended) {
        return;
      }
      setState(() {
        suspended = false;
      });
      unawaited(refresh());
    } else if (!suspended) {
      final old = session;
      // Drop access immediately, including any in-flight response.
      setState(() {
        generation++;
        module = null;
        suspended = true;
        busy = false;
        pin = '';
        selected = null;
        session = null;
        access = null;
      });
      if (old != null) {
        unawaited(bestEffortLogout(old));
      }
    }
  }

  Future<void> bestEffortLogout(PosSession old) async {
    try {
      await widget.api.logout(widget.device, old);
    } catch (_) {
      /* Token is discarded locally; server expiry or next login remains authoritative. */
    }
  }

  bool current(int g) => mounted && generation == g && !suspended;
  String readable(Object e) => e is PosApiError
      ? e.message
      : 'Connexion indisponible ou réponse invalide. Réessayez.';
  Future<void> refresh() async {
    if (!mounted || suspended) {
      return;
    }
    final g = ++generation;
    setState(() {
      busy = true;
      module = null;
      message = null;
      employees = [];
      selected = null;
      pin = '';
      session = null;
      access = null;
    });
    try {
      final list = await widget.api.employees(widget.device);
      if (current(g)) {
        setState(() {
          employees = list;
        });
      }
    } on PosAccessDenied {
      if (current(g)) {
        await widget.onCheckDevice();
      }
    } catch (e) {
      if (current(g)) {
        setState(() {
          message = readable(e);
        });
      }
    } finally {
      if (current(g)) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  Future<void> submitPin() async {
    final employee = selected;
    if (busy || suspended || employee == null || pin.length != 6) {
      return;
    }
    final g = ++generation;
    final input = pin;
    setState(() {
      busy = true;
      pin = '';
      message = null;
    });
    try {
      final result = await widget.api.login(
        widget.device,
        employee.userId,
        input,
      );
      if (!current(g)) {
        unawaited(bestEffortLogout(result));
        return;
      }
      setState(() {
        session = result;
        access = result.context;
      });
    } catch (e) {
      if (current(g)) {
        setState(() {
          message = e is PosAccessDenied
              ? 'PIN incorrect ou accès temporairement bloqué. Vérifiez vos droits.'
              : readable(e);
        });
      }
    } finally {
      if (current(g)) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  Future<void> checkSession() async {
    final old = session;
    if (old == null || busy || suspended) {
      return;
    }
    final g = ++generation;
    setState(() {
      busy = true;
      access = null;
    });
    try {
      final result = await widget.api.session(widget.device, old);
      if (current(g)) {
        setState(() {
          access = result;
        });
      }
    } catch (e) {
      if (current(g)) {
        setState(() {
          module = null;
          session = null;
          access = null;
          selected = null;
          pin = '';
          message = 'Session verrouillée. ${readable(e)}';
        });
      }
      unawaited(bestEffortLogout(old));
    } finally {
      if (current(g)) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  Future<void> signOut() async {
    final old = session;
    if (busy || old == null) {
      return;
    }
    final g = ++generation;
    setState(() {
      busy = true;
      module = null;
      session = null;
      access = null;
      selected = null;
      pin = '';
      message = null;
    });
    try {
      await widget.api.logout(widget.device, old);
    } on PosAccessDenied {
      /* Already unavailable. */
    } catch (_) {
      if (current(g)) {
        setState(() {
          message =
              'Poste verrouillé localement. Déconnexion serveur non confirmée.';
        });
      }
    } finally {
      if (current(g)) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  void digit(String value) {
    if (busy || selected == null) {
      return;
    }
    setState(() {
      if (value == 'C') {
        pin = '';
      } else if (value == '⌫') {
        if (pin.isNotEmpty) {
          pin = pin.substring(0, pin.length - 1);
        }
      } else if (pin.length < 6) {
        pin += value;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (suspended || (session != null && access == null)) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final user = access;
    if (session != null && user != null) {
      final allowed = module == 'catalog'
          ? user.permissions.contains('catalog.read')
          : module == 'planning' &&
                [
                  'agenda.read_all',
                  'agenda.read_own',
                  'agenda.manage',
                  'employees.manage',
                ].any(user.permissions.contains);
      if (module != null && allowed) {
        return CatalogPage(
          api: widget.api,
          device: widget.device,
          session: session!,
          planning: module == 'planning',
          canReadCatalog: user.permissions.contains('catalog.read'),
          onBack: () => setState(() {
            module = null;
          }),
          onLock: signOut,
          onDenied: () {
            unawaited(signOut());
          },
        );
      }
      return Scaffold(
        appBar: AppBar(
          title: const Text('LANA BEAUTY  •  POS'),
          actions: [
            TextButton.icon(
              onPressed: busy ? null : signOut,
              icon: const Icon(Icons.lock_outline),
              label: const Text('Verrouiller / changer'),
            ),
            const SizedBox(width: 12),
          ],
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text(
                'Bonjour, ${user.name}',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              Text('${roleLabel(user.role)} • Poste autorisé'),
              const SizedBox(height: 20),
              const Text(
                'Menu principal',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final item in const [
                    (
                      'Agenda',
                      Icons.calendar_month,
                      ['agenda.read_all', 'agenda.read_own', 'agenda.manage'],
                    ),
                    (
                      'Caisse',
                      Icons.point_of_sale,
                      ['sales.create', 'payments.collect'],
                    ),
                    ('Clients', Icons.people_outline, ['customers.manage']),
                    (
                      'Prestations et produits',
                      Icons.spa_outlined,
                      ['catalog.read'],
                    ),
                    (
                      'Ressources et compétences',
                      Icons.event_seat_outlined,
                      [
                        'agenda.read_all',
                        'agenda.read_own',
                        'agenda.manage',
                        'employees.manage',
                      ],
                    ),
                    (
                      'Comptes clients',
                      Icons.account_balance_wallet_outlined,
                      ['credit.authorize', 'credit.collect'],
                    ),
                    (
                      'Commissions',
                      Icons.percent,
                      ['commissions.read_own', 'commissions.manage'],
                    ),
                    ('Rapports', Icons.bar_chart, ['reports.read']),
                    ('Employés', Icons.badge_outlined, ['employees.manage']),
                  ])
                    if (item.$3.any(user.permissions.contains))
                      SizedBox(
                        width: 235,
                        height: 112,
                        child: Card(
                          child: InkWell(
                            onTap: item.$1 == 'Prestations et produits'
                                ? () => setState(() {
                                    module = 'catalog';
                                  })
                                : item.$1 == 'Ressources et compétences'
                                ? () => setState(() {
                                    module = 'planning';
                                  })
                                : null,
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    item.$2,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .primary,
                                  ),
                                  const SizedBox(height: 5),
                                  Text(item.$1, textAlign: TextAlign.center),
                                  Text(
                                    [
                                          'Prestations et produits',
                                          'Ressources et compétences',
                                        ].contains(item.$1)
                                        ? 'Consulter'
                                        : 'À venir',
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                ],
              ),
              const SizedBox(height: 20),
              const Text('V0.0.3 — aucune opération de caisse active.'),
              OutlinedButton(
                onPressed: busy ? null : checkSession,
                child: const Text('Vérifier la session'),
              ),
            ],
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('LANA BEAUTY'),
        actions: [
          TextButton(
            onPressed: busy ? null : widget.onCheckDevice,
            child: const Text('Vérifier la licence'),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 850),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Identification des employés',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Poste autorisé • Sélectionnez votre profil',
                    textAlign: TextAlign.center,
                  ),
                  if (busy) const LinearProgressIndicator(),
                  const SizedBox(height: 14),
                  if (employees.isEmpty && !busy)
                    const Text(
                      'Aucun employé disponible. Contactez votre responsable.',
                      textAlign: TextAlign.center,
                    ),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final e in employees)
                        ChoiceChip(
                          avatar: const Icon(Icons.person_outline),
                          label: Text(e.name),
                          selected: selected?.userId == e.userId,
                          onSelected: busy
                              ? null
                              : (_) => setState(() {
                                  selected = e;
                                  pin = '';
                                  message = null;
                                }),
                        ),
                    ],
                  ),
                  if (selected != null) ...[
                    const SizedBox(height: 16),
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 330),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'PIN de ${selected!.name}',
                              textAlign: TextAlign.center,
                            ),
                            Text(
                              '●' * pin.length + '○' * (6 - pin.length),
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 28,
                                letterSpacing: 6,
                              ),
                            ),
                            const SizedBox(height: 8),
                            GridView.count(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              crossAxisCount: 3,
                              childAspectRatio: 1.9,
                              crossAxisSpacing: 8,
                              mainAxisSpacing: 8,
                              children: [
                                for (final k in [
                                  '1',
                                  '2',
                                  '3',
                                  '4',
                                  '5',
                                  '6',
                                  '7',
                                  '8',
                                  '9',
                                  'C',
                                  '0',
                                  '⌫',
                                ])
                                  OutlinedButton(
                                    onPressed: busy ? null : () => digit(k),
                                    child: Text(
                                      k,
                                      style: const TextStyle(fontSize: 20),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            FilledButton(
                              onPressed: !busy && pin.length == 6
                                  ? submitPin
                                  : null,
                              child: const Text('Se connecter'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  if (message != null)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        message!,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  TextButton(
                    onPressed: busy ? null : refresh,
                    child: const Text('Actualiser les employés'),
                  ),
                  const Text(
                    'V0.0.3 • Version de test',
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
