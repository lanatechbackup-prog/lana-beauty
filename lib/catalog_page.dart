import 'dart:async';

import 'package:flutter/material.dart';

import 'pos_api.dart';

class CatalogPage extends StatefulWidget {
  final PosApi api;
  final DeviceRegistration device;
  final PosSession session;
  final bool planning, canReadCatalog;
  final VoidCallback onBack, onDenied;
  final Future<void> Function() onLock;
  const CatalogPage({
    super.key,
    required this.api,
    required this.device,
    required this.session,
    required this.planning,
    required this.canReadCatalog,
    required this.onBack,
    required this.onDenied,
    required this.onLock,
  });
  @override
  State<CatalogPage> createState() => _CatalogPageState();
}

class _CatalogPageState extends State<CatalogPage> {
  Map<String, dynamic>? data;
  String? error;
  bool loading = true;
  String query = '', kind = 'service';
  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  Future<void> load() async {
    if (!mounted) {
      return;
    }
    setState(() {
      loading = true;
      data = null;
      error = null;
    });
    try {
      final result = await widget.api.readBusinessData(
        widget.device,
        widget.session,
        widget.planning ? 'pos-planning-resources' : 'pos-catalog',
      );
      // Only consult catalog if explicitly authorized. Planning alone stays useful.
      if (widget.planning && widget.canReadCatalog) {
        final catalog = await widget.api.readBusinessData(
          widget.device,
          widget.session,
          'pos-catalog',
        );
        result['items'] = catalog['items'];
      }
      if (mounted) {
        setState(() {
          data = result;
        });
      }
    } on PosAccessDenied {
      if (mounted) {
        setState(() {
          error = 'Accès refusé. Vérifiez votre session.';
        });
        widget.onDenied();
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          error = 'Données indisponibles. Vérifiez votre connexion.';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          loading = false;
        });
      }
    }
  }

  List<Map<String, dynamic>> rows(String key) =>
      (data?[key] as List? ?? []).cast<Map<String, dynamic>>();
  String text(Object? value) => value?.toString() ?? '';
  String serviceName(Object? id) {
    for (final item in rows('items')) {
      if (item['id'] == id) {
        return text(item['name']);
      }
    }
    return 'Prestation non accessible';
  }

  String amount(Object? value) => value is num ? value.toStringAsFixed(2) : '—';
  Widget heading(String label) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 8),
    child: Text(label, style: Theme.of(context).textTheme.titleLarge),
  );
  Widget empty(String label) =>
      Padding(padding: const EdgeInsets.all(16), child: Text(label));
  @override
  Widget build(BuildContext context) {
    final items = rows('items')
        .where(
          (r) =>
              r['kind'] == kind &&
              [
                r['name'],
                r['name_ar'],
                r['category_name'],
                r['reference'],
                r['barcode'],
              ].any(
                (v) =>
                    text(v).toLowerCase().contains(query.toLowerCase().trim()),
              ),
        )
        .toList();
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: widget.onBack,
          icon: const Icon(Icons.arrow_back),
        ),
        title: Text(
          widget.planning
              ? 'Ressources et compétences'
              : 'Prestations et produits',
        ),
        actions: [
          IconButton(
            tooltip: 'Actualiser',
            onPressed: loading ? null : load,
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: 'Verrouiller',
            onPressed: widget.onLock,
            icon: const Icon(Icons.lock_outline),
          ),
        ],
      ),
      body: SafeArea(
        child: loading
            ? const Center(child: CircularProgressIndicator())
            : error != null
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(error!),
                    OutlinedButton(
                      onPressed: load,
                      child: const Text('Réessayer'),
                    ),
                  ],
                ),
              )
            : ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  const Text('Consultation • établissement actuel'),
                  if (!widget.planning) ...[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 10,
                      children: [
                        ChoiceChip(
                          label: const Text('Prestations'),
                          selected: kind == 'service',
                          onSelected: (_) => setState(() => kind = 'service'),
                        ),
                        ChoiceChip(
                          label: const Text('Produits'),
                          selected: kind == 'product',
                          onSelected: (_) => setState(() => kind = 'product'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        labelText:
                            'Rechercher par nom, catégorie ou code-barres',
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (v) => setState(() => query = v),
                    ),
                    heading(
                      '${items.length} ${kind == 'service' ? 'prestation(s)' : 'produit(s)'}',
                    ),
                    if (items.isEmpty) empty('Aucun article correspondant.'),
                    for (final item in items)
                      Card(
                        child: ListTile(
                          leading: Icon(
                            kind == 'service'
                                ? Icons.spa_outlined
                                : Icons.inventory_2_outlined,
                          ),
                          title: Text(text(item['name'])),
                          subtitle: Text(
                            [
                              text(item['category_name']),
                              if (text(item['name_ar']).isNotEmpty)
                                text(item['name_ar']),
                              if (kind == 'service')
                                '${item['duration_minutes']} min',
                              if (text(item['barcode']).isNotEmpty)
                                'Code : ${item['barcode']}',
                              'TVA ${text(item['vat_rate'])} %',
                            ].join(' • '),
                          ),
                          trailing: Text(
                            '${amount(item['price_ttc'])} ${text(data?['currency'])}',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                  ] else ...[
                    heading('Cabines et équipements'),
                    if (rows('resources').isEmpty)
                      empty('Aucune ressource affectée.'),
                    for (final r in rows('resources'))
                      Card(
                        child: ListTile(
                          leading: const Icon(Icons.event_seat_outlined),
                          title: Text(text(r['name'])),
                          subtitle: Text(text(r['resource_type_name'])),
                          trailing: Text('Capacité : ${r['capacity']}'),
                        ),
                      ),
                    heading('Compétences autorisées'),
                    if (rows('skills').isEmpty)
                      empty('Aucune compétence affectée ou accessible.'),
                    for (final r in rows('skills'))
                      Card(
                        child: ListTile(
                          leading: const Icon(Icons.badge_outlined),
                          title: Text(text(r['display_name'])),
                          subtitle: Text(serviceName(r['service_id'])),
                        ),
                      ),
                    heading('Ressources requises par prestation'),
                    if (rows('requirements').isEmpty)
                      empty('Aucun besoin de ressource configuré.'),
                    for (final r in rows('requirements'))
                      Card(
                        child: ListTile(
                          title: Text(serviceName(r['service_id'])),
                          subtitle: Text(
                            '${text(r['resource_type_name'])}${r['resource_type_active'] == false ? ' • type désactivé' : ''}',
                          ),
                          trailing: Text('× ${r['quantity']}'),
                        ),
                      ),
                  ],
                  const SizedBox(height: 16),
                  const Text('V0.0.3 — consultation uniquement'),
                ],
              ),
      ),
    );
  }
}
