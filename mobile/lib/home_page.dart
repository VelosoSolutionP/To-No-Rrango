import 'package:material_ui/material_ui.dart';

import 'core/format.dart';
import 'core/storage.dart';
import 'core/api.dart';
import 'core/widgets.dart';
import 'customer/menu_page.dart';
import 'customer/tracking_page.dart';
import 'store/store_gate.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _input = TextEditingController();
  List<Json> _stores = [];
  List<Json> _orders = [];

  @override
  void initState() {
    super.initState();
    _refresh();
    // Whoever works at the store goes straight to the system.
    SessionStore.load()
        .then((session) {
          if (session != null && mounted) _open(const StoreGate());
        })
        .catchError((Object _) {});
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final stores = await Memory.stores();
    final orders = await Memory.orders();
    if (mounted) {
      setState(() {
        _stores = stores;
        _orders = orders;
      });
    }
  }

  Future<void> _open(Widget page) async {
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));
    await _refresh();
  }

  void _openStore() {
    final slug = storeSlug(_input.text);
    if (slug == null) {
      toast(context, 'Cole o link da loja ou digite o nome curto dela.');
      return;
    }
    _input.clear();
    _open(MenuPage(slug: slug));
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('To-No-Rango')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          OutlinedButton.icon(
            onPressed: () => _open(const StoreGate()),
            icon: const Icon(Icons.badge_outlined),
            label: const Text('Sou da loja: abrir o sistema'),
          ),
          const SizedBox(height: 24),
          Text('Bateu a fome?', style: text.headlineMedium),
          const SizedBox(height: 4),
          const Text('Abra a loja pelo link que ela mandou.'),
          const SizedBox(height: 16),
          TextField(
            controller: _input,
            autocorrect: false,
            textInputAction: TextInputAction.go,
            onSubmitted: (_) => _openStore(),
            decoration: const InputDecoration(labelText: 'Link ou nome da loja', prefixIcon: Icon(Icons.storefront)),
          ),
          const SizedBox(height: 12),
          FilledButton(onPressed: _openStore, child: const Text('Ver cardápio')),
          if (_stores.isNotEmpty) ...[
            const SizedBox(height: 24),
            Text('Minhas lojas', style: text.titleMedium),
            for (final store in _stores)
              Card(
                child: ListTile(
                  leading: CircleAvatar(
                    foregroundImage: store['logoUrl'] == null ? null : NetworkImage(store['logoUrl'] as String),
                    child: const Icon(Icons.restaurant),
                  ),
                  title: Text('${store['name']}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(MenuPage(slug: store['slug'] as String)),
                ),
              ),
          ],
          if (_orders.isNotEmpty) ...[
            const SizedBox(height: 24),
            Text('Meus pedidos', style: text.titleMedium),
            for (final order in _orders.take(10))
              Card(
                child: ListTile(
                  title: Text('${order['store']}'),
                  subtitle: Text('${hourMinute(order['at'] as String?)} · ${brl(order['totalInCents'] as int)}'),
                  trailing: TextButton(
                    onPressed: () => _open(MenuPage(slug: order['slug'] as String, again: (order['items'] as List).cast<Json>())),
                    child: const Text('Pedir de novo'),
                  ),
                  onTap: () => _open(TrackingPage(code: order['code'] as String)),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
