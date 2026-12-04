import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/widgets.dart';

class OrdersView extends StatefulWidget {
  const OrdersView({super.key, required this.api, required this.orders, required this.reload});

  final Api api;
  final List<Json> orders;
  final Future<void> Function() reload;

  @override
  State<OrdersView> createState() => _OrdersViewState();
}

class _OrdersViewState extends State<OrdersView> {
  static const _filters = {
    'Novos': ['Pending'],
    'Em andamento': ['Confirmed', 'Preparing'],
    'Prontos': ['Ready', 'OutForDelivery'],
    'Encerrados': ['Delivered', 'Cancelled'],
  };

  String _filter = 'Novos';
  String? _busy;

  Future<void> _act(String id, Future<dynamic> Function() action) async {
    setState(() => _busy = id);
    try {
      await action();
      await widget.reload();
    } catch (error) {
      if (mounted) toast(context, error);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _status(Json order, String status, [String? reason]) =>
      _act(order['id'] as String, () => widget.api.patch('/api/admin/orders/${order['id']}/status', {'status': status, 'reason': reason, 'changedBy': null}));

  Future<void> _cancel(Json order) async {
    final reason = await askText(context, title: 'Cancelar o pedido?', label: 'Motivo', confirm: 'Cancelar pedido');
    if (reason != null) await _status(order, 'Cancelled', reason);
  }

  Future<void> _photo(Json order) async {
    final photo = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 1280, imageQuality: 80);
    if (photo == null) return;
    await _act(order['id'] as String, () async => widget.api.upload('/api/admin/orders/${order['id']}/ready-photo', await photo.readAsBytes()));
    if (mounted) toast(context, 'Foto enviada.');
  }

  @override
  Widget build(BuildContext context) {
    final shown = widget.orders.where((order) => _filters[_filter]!.contains(order['status'])).toList();
    if (_filter != 'Encerrados') shown.sort((a, b) => '${a['createdAt']}'.compareTo('${b['createdAt']}'));
    return Column(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              for (final name in _filters.keys)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text('$name (${widget.orders.where((order) => _filters[name]!.contains(order['status'])).length})'),
                    selected: _filter == name,
                    onSelected: (_) => setState(() => _filter = name),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: widget.reload,
            child: shown.isEmpty
                ? ListView(
                    children: const [
                      Padding(
                        padding: EdgeInsets.all(48),
                        child: Center(child: Text('Nenhum pedido aqui.')),
                      ),
                    ],
                  )
                : ListView.builder(padding: const EdgeInsets.all(12), itemCount: shown.length, itemBuilder: (context, index) => _card(context, shown[index])),
          ),
        ),
      ],
    );
  }

  Widget _card(BuildContext context, Json order) {
    final status = order['status'] as String;
    final step = nextStep(status, order['fulfillmentType'] as String);
    final busy = _busy == order['id'];
    final address = order['deliveryAddress'] as Json?;
    final code = order['code'] as String;
    return Card(
      key: ValueKey(order['id']),
      child: ExpansionTile(
        initiallyExpanded: status == 'Pending',
        title: Text('#${code.substring(code.length - 4)} · ${order['customerName']}'),
        subtitle: Text(
          '${statusLabels[status]} · ${fulfillmentLabels[order['fulfillmentType']]}${order['tableLabel'] == null ? '' : ' ${order['tableLabel']}'} · ${brl(order['totalInCents'] as int)} · ${hourMinute(order['createdAt'] as String)}',
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final item in (order['items'] as List).cast<Json>())
            Text(
              '${item['quantity']}× ${item['name']}${(item['options'] as List).isEmpty ? '' : ' (${(item['options'] as List).map((option) => (option as Json)['name']).join(', ')})'}${item['notes'] == null ? '' : ' · ${item['notes']}'}',
            ),
          if (order['notes'] != null) Text('Observação: ${order['notes']}'),
          if (address != null)
            Text(
              '${address['street']}, ${address['number']} ${address['complement'] ?? ''} · ${address['district']}${address['reference'] == null ? '' : ' · ${address['reference']}'}',
            ),
          Text(
            '${paymentLabels[order['paymentMethod']]} · ${order['paymentStatus'] == 'Paid'
                ? 'PAGO'
                : order['paymentStatus'] == 'Refunded'
                ? 'estornado'
                : 'a receber'}',
          ),
          if (order['deliveryIssue'] != null)
            Text('Problema na entrega: ${order['deliveryIssue']}', style: TextStyle(color: Theme.of(context).colorScheme.error)),
          const SizedBox(height: 12),
          if (step != null) FilledButton(onPressed: busy ? null : () => _status(order, step.status), child: Text(busy ? 'Aguarde…' : step.label)),
          Wrap(
            spacing: 8,
            children: [
              TextButton.icon(
                onPressed: () => launchUrl(Uri(scheme: 'tel', path: digits('${order['customerPhone']}'))),
                icon: const Icon(Icons.call),
                label: const Text('Ligar'),
              ),
              if (status == 'Preparing' || status == 'Ready')
                TextButton.icon(onPressed: busy ? null : () => _photo(order), icon: const Icon(Icons.photo_camera), label: const Text('Foto do pedido')),
              if (order['paymentStatus'] == 'Pending' && status != 'Cancelled')
                TextButton.icon(
                  onPressed: busy ? null : () => _act(order['id'] as String, () => widget.api.post('/api/admin/orders/${order['id']}/paid')),
                  icon: const Icon(Icons.payments_outlined),
                  label: const Text('Recebi o pagamento'),
                ),
              if (canCancel(status))
                TextButton.icon(onPressed: busy ? null : () => _cancel(order), icon: const Icon(Icons.cancel_outlined), label: const Text('Cancelar')),
            ],
          ),
        ],
      ),
    );
  }
}
