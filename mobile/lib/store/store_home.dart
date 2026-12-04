import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/api.dart';
import '../core/widgets.dart';
import 'kitchen_view.dart';
import 'orders_view.dart';

class StoreHome extends StatefulWidget {
  const StoreHome({super.key, required this.session, required this.onSignOut});

  final Json session;
  final VoidCallback onSignOut;

  @override
  State<StoreHome> createState() => _StoreHomeState();
}

class _StoreHomeState extends State<StoreHome> {
  late final _api = Api(token: widget.session['token'] as String, onUnauthorized: widget.onSignOut);
  late int _tab = (widget.session['user'] as Json)['role'] == 'Kitchen' ? 1 : 0;
  String? _establishmentId;
  final _seen = <String>{};
  bool _first = true;

  @override
  void initState() {
    super.initState();
    // The screen stays on while the team is working.
    WakelockPlus.enable().catchError((Object _) {});
  }

  @override
  void dispose() {
    WakelockPlus.disable().catchError((Object _) {});
    super.dispose();
  }

  Future<({List<Json> stores, List<Json> orders})> _load() async {
    final stores = ((await _api.get('/api/admin/establishments')) as List).cast<Json>();
    if (stores.isEmpty) return (stores: stores, orders: <Json>[]);
    _establishmentId ??= stores.first['id'] as String;
    final orders = ((await _api.get('/api/admin/establishments/$_establishmentId/orders?take=100')) as List).cast<Json>();
    final waiting = orders.where((order) => order['status'] == 'Pending').map((order) => order['id'] as String).toSet();
    if (!_first && waiting.difference(_seen).isNotEmpty) {
      await SystemSound.play(SystemSoundType.alert);
      await HapticFeedback.vibrate();
      if (mounted) toast(context, 'Chegou pedido novo!');
    }
    _seen.addAll(waiting);
    _first = false;
    return (stores: stores, orders: orders);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_tab == 0 ? 'Pedidos' : 'Cozinha'),
      actions: [
        IconButton(
          tooltip: 'Painel completo no navegador',
          icon: const Icon(Icons.open_in_browser),
          onPressed: () => launchUrl(Uri.parse('$apiUrl/admin'), mode: LaunchMode.externalApplication),
        ),
        IconButton(tooltip: 'Sair', icon: const Icon(Icons.logout), onPressed: widget.onSignOut),
      ],
    ),
    body: Loader<({List<Json> stores, List<Json> orders})>(
      key: ValueKey(_establishmentId),
      load: _load,
      every: const Duration(seconds: 6),
      builder: (context, data, reload) {
        if (data.stores.isEmpty) return const Center(child: Text('Nenhuma loja neste usuário.'));
        return Column(
          children: [
            if (data.stores.length > 1)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: DropdownButton<String>(
                  isExpanded: true,
                  value: _establishmentId,
                  items: [for (final store in data.stores) DropdownMenuItem(value: store['id'] as String, child: Text(store['name'] as String))],
                  onChanged: (id) => setState(() {
                    _establishmentId = id;
                    _seen.clear();
                    _first = true;
                  }),
                ),
              ),
            Expanded(
              child: _tab == 0 ? OrdersView(api: _api, orders: data.orders, reload: reload) : KitchenView(api: _api, orders: data.orders, reload: reload),
            ),
          ],
        );
      },
    ),
    bottomNavigationBar: NavigationBar(
      selectedIndex: _tab,
      onDestinationSelected: (index) => setState(() => _tab = index),
      destinations: const [
        NavigationDestination(icon: Icon(Icons.receipt_long), label: 'Pedidos'),
        NavigationDestination(icon: Icon(Icons.soup_kitchen), label: 'Cozinha'),
      ],
    ),
  );
}
