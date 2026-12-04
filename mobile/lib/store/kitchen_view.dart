import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/widgets.dart';

/// Confirmed and in preparation, oldest first. The color tells how late each one is.
class KitchenView extends StatefulWidget {
  const KitchenView({super.key, required this.api, required this.orders, required this.reload});

  final Api api;
  final List<Json> orders;
  final Future<void> Function() reload;

  @override
  State<KitchenView> createState() => _KitchenViewState();
}

class _KitchenViewState extends State<KitchenView> {
  bool _busy = false;

  Future<void> _move(Json order, Json item, String status) async {
    setState(() => _busy = true);
    try {
      await widget.api.patch('/api/admin/orders/${order['id']}/items/${item['id']}/prep', {'status': status});
      await widget.reload();
    } catch (error) {
      if (mounted) toast(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _allReady(Json order) async {
    setState(() => _busy = true);
    try {
      // The order walks one step at a time.
      if (order['status'] == 'Confirmed') {
        await widget.api.patch('/api/admin/orders/${order['id']}/status', {'status': 'Preparing', 'reason': null, 'changedBy': null});
      }
      await widget.api.patch('/api/admin/orders/${order['id']}/status', {'status': 'Ready', 'reason': null, 'changedBy': null});
      await widget.reload();
    } catch (error) {
      if (mounted) toast(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final queue =
        widget.orders
            .where((order) => (order['status'] == 'Confirmed' || order['status'] == 'Preparing') && minutesSince(order['createdAt'] as String) < 24 * 60)
            .toList()
          ..sort((a, b) => '${a['createdAt']}'.compareTo('${b['createdAt']}'));
    if (queue.isEmpty) return const Center(child: Text('Cozinha em dia.'));
    return GridView.extent(
      maxCrossAxisExtent: 460,
      childAspectRatio: 0.9,
      padding: const EdgeInsets.all(12),
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      children: [for (final order in queue) _ticket(context, order)],
    );
  }

  Widget _ticket(BuildContext context, Json order) {
    final minutes = minutesSince((order['confirmedAt'] ?? order['createdAt']) as String);
    final color = minutes >= 30
        ? Colors.red
        : minutes >= 15
        ? Colors.orange
        : Colors.green;
    final code = order['code'] as String;
    return Card(
      key: ValueKey(order['id']),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: color.shade700,
            padding: const EdgeInsets.all(12),
            child: Text(
              '#${code.substring(code.length - 4)} · ${order['customerName']} · $minutes min',
              style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ),
          Expanded(
            child: ListView(
              children: [
                if (order['notes'] != null) ListTile(dense: true, leading: const Icon(Icons.warning_amber), title: Text('${order['notes']}')),
                for (final item in (order['items'] as List).cast<Json>()) _item(order, item),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: FilledButton(onPressed: _busy ? null : () => _allReady(order), child: const Text('PEDIDO PRONTO')),
          ),
        ],
      ),
    );
  }

  Widget _item(Json order, Json item) {
    final status = item['prepStatus'] as String? ?? 'Queued';
    final ready = status == 'Ready' || status == 'Delivered';
    final next = status == 'Preparing' || status == 'Finishing' ? 'Ready' : 'Preparing';
    final details = [...(item['options'] as List).map((option) => (option as Json)['name']), if (item['notes'] != null) item['notes']].join(' · ');
    return ListTile(
      title: Text('${item['quantity']}× ${item['name']}', style: TextStyle(fontSize: 17, decoration: ready ? TextDecoration.lineThrough : null)),
      subtitle: details.isEmpty ? null : Text(details),
      trailing: ready
          ? const Icon(Icons.check_circle, color: Colors.green)
          : OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(96, 44)),
              onPressed: _busy ? null : () => _move(order, item, next),
              child: Text(next == 'Ready' ? 'Pronto' : 'Preparar'),
            ),
    );
  }
}
