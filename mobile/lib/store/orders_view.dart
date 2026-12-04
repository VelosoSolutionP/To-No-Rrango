import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../admin/danfe.dart';
import '../admin/kit.dart';
import '../admin/share.dart';
import '../core/api.dart';
import '../core/format.dart';
import '../core/widgets.dart';

class OrdersView extends StatefulWidget {
  const OrdersView({super.key, required this.panel, required this.orders, required this.reload});

  final Panel panel;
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

  Api get _api => widget.panel.api;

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
      _act(order['id'] as String, () => _api.patch('/api/admin/orders/${order['id']}/status', {'status': status, 'reason': reason, 'changedBy': null}));

  Future<void> _cancel(Json order) async {
    final reason = await askText(context, title: 'Cancelar o pedido?', label: 'Motivo', confirm: 'Cancelar pedido');
    if (reason != null) await _status(order, 'Cancelled', reason);
  }

  Future<void> _photo(Json order) async {
    final photo = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 1280, imageQuality: 80);
    if (photo == null) return;
    await _act(order['id'] as String, () async => _api.upload('/api/admin/orders/${order['id']}/ready-photo', await photo.readAsBytes()));
    if (mounted) toast(context, 'Foto enviada.');
  }

  Future<void> _refund(Json order) async {
    if (!await confirm(context, 'Estornar o pagamento online?', message: 'O valor volta para o cliente pelo Mercado Pago.', yes: 'Estornar')) return;
    await _act(order['id'] as String, () => _api.post('/api/admin/orders/${order['id']}/refund'));
  }

  Future<void> _ticket(Json order) => attempt(context, () async {
    final bytes = await ticketPdf(
      order,
      '${widget.panel.store['name']}',
      paymentLabels[order['paymentMethod']] ?? '',
      '${fulfillmentLabels[order['fulfillmentType']]} ${order['tableLabel'] ?? ''}',
    );
    await shareBytes(bytes, 'comanda-${order['code']}.pdf', 'application/pdf');
  });

  Future<void> _courier(Json order) async {
    var couriers = <Json>[];
    if (!await attempt(
          context,
          () async => couriers = (await widget.panel.list('${widget.panel.base}/couriers')).where((c) => c['isActive'] == true).toList(),
        ) ||
        !mounted) {
      return;
    }
    if (couriers.isEmpty) return toast(context, 'Cadastre entregadores em Distribuição.');
    await chooseAction(context, 'Quem leva?', [
      for (final c in couriers)
        (
          Icons.delivery_dining,
          '${c['name']}',
          () => _act(order['id'] as String, () async {
            final result = await _api.post('/api/admin/orders/${order['id']}/courier', {'courierId': c['id']}) as Json;
            if (result['sentToCourier'] == true) {
              if (mounted) toast(context, 'Enviado para ${c['name']} pelo WhatsApp da loja.');
            } else {
              await openWhatsApp('${c['phone']}', 'Entrega do pedido ${order['code']}. Abra para iniciar: $apiUrl/entrega/${result['token']}');
            }
          }),
        ),
    ]);
  }

  void _history(Json order) => showDialog<void>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('Linha do tempo'),
      children: [
        for (final entry in rows(order['statusHistory']))
          ListTile(
            dense: true,
            title: Text('${statusLabels[entry['toStatus']]} · ${hourMinute(entry['changedAt'] as String?)}'),
            subtitle: Text([entry['changedBy'], entry['reason']].nonNulls.join(' · ')),
          ),
      ],
    ),
  );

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
                  onPressed: busy ? null : () => _act(order['id'] as String, () => _api.post('/api/admin/orders/${order['id']}/paid')),
                  icon: const Icon(Icons.payments_outlined),
                  label: const Text('Recebi o pagamento'),
                ),
              TextButton.icon(onPressed: () => _ticket(order), icon: const Icon(Icons.print_outlined), label: const Text('Comanda')),
              TextButton.icon(onPressed: () => _history(order), icon: const Icon(Icons.history), label: const Text('Histórico')),
              if (widget.panel.has('rastreio') && order['fulfillmentType'] == 'Delivery' && status != 'Delivered' && status != 'Cancelled')
                TextButton.icon(onPressed: busy ? null : () => _courier(order), icon: const Icon(Icons.delivery_dining), label: const Text('Entregador')),
              if (widget.panel.canManage && widget.panel.has('pagamentos') && order['paymentStatus'] == 'Paid' && order['paymentMethod'] == 'Online')
                TextButton.icon(onPressed: busy ? null : () => _refund(order), icon: const Icon(Icons.undo), label: const Text('Estornar')),
              if (canCancel(status))
                TextButton.icon(onPressed: busy ? null : () => _cancel(order), icon: const Icon(Icons.cancel_outlined), label: const Text('Cancelar')),
            ],
          ),
        ],
      ),
    );
  }
}
