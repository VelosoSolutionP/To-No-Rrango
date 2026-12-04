import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/widgets.dart';
import 'rating_card.dart';

class TrackingPage extends StatefulWidget {
  const TrackingPage({super.key, required this.code});

  final String code;

  @override
  State<TrackingPage> createState() => _TrackingPageState();
}

class _TrackingPageState extends State<TrackingPage> {
  final _api = Api();
  Json? _payment;
  Json? _options;
  bool _paying = false;

  String get _base => '/api/public/orders/${Uri.encodeComponent(widget.code)}';

  Future<Json> _load() async {
    final order = await _api.get(_base) as Json;
    if (order['paymentStatus'] == 'Pending' && (order['paymentMethod'] == 'Pix' || order['paymentMethod'] == 'Online')) {
      try {
        _options ??= await _api.get('$_base/payment-options') as Json;
        _payment = await _api.get('$_base/payment') as Json?;
      } catch (_) {
        // The order is shown even when the payment cannot be read right now.
      }
    }
    return order;
  }

  Future<void> _pay(Future<void> Function() action) async {
    setState(() => _paying = true);
    try {
      await action();
    } catch (error) {
      if (mounted) toast(context, error);
    } finally {
      if (mounted) setState(() => _paying = false);
    }
  }

  Future<void> _createPix() => _pay(() async => _payment = await _api.post('$_base/payments/pix', {'payerEmail': null}) as Json);

  Future<void> _openCheckout() => _pay(() async {
    final link = await _api.post('$_base/payments/checkout') as Json;
    if (!await launchUrl(Uri.parse(link['url'] as String), mode: LaunchMode.externalApplication)) {
      throw ApiException('Não consegui abrir a página de pagamento.');
    }
  });

  List<Widget> _paymentArea(Json order) {
    if (order['paymentStatus'] == 'Paid') {
      return const [
        Card(
          child: ListTile(leading: Icon(Icons.verified), title: Text('Pagamento confirmado')),
        ),
      ];
    }
    if (order['status'] == 'Cancelled') return const [];
    final method = order['paymentMethod'];
    if (method != 'Pix' && method != 'Online') return const [];
    final code = _payment?['status'] == 'Pending' ? _payment!['pixQrCode'] as String? : null;
    final image = _payment?['pixQrCodeBase64'] as String?;
    return [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              if (code != null) ...[
                const Text('Pague com Pix'),
                if (image != null) Image.memory(base64Decode(image), height: 220, gaplessPlayback: true),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: code));
                    if (mounted) toast(context, 'Código Pix copiado.');
                  },
                  icon: const Icon(Icons.copy),
                  label: const Text('Copiar código Pix'),
                ),
              ] else if (_options?['pixOnline'] == true)
                FilledButton(onPressed: _paying ? null : _createPix, child: const Text('Gerar Pix')),
              if (method == 'Online' && _options?['checkoutLink'] == true) ...[
                const SizedBox(height: 8),
                OutlinedButton(onPressed: _paying ? null : _openCheckout, child: const Text('Pagar com cartão')),
              ],
              if (_options != null && _options!['pixOnline'] != true && method == 'Pix') const Text('Combine o Pix com a loja.'),
            ],
          ),
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Seu pedido')),
    body: Loader<Json>(
      load: _load,
      every: const Duration(seconds: 8),
      builder: (context, order, reload) {
        final status = order['status'] as String;
        final delivery = order['fulfillmentType'] == 'Delivery';
        final steps = ['Pending', 'Confirmed', 'Preparing', 'Ready', if (delivery) 'OutForDelivery', 'Delivered'];
        final reached = steps.indexOf(status);
        final history = {for (final entry in (order['statusHistory'] as List).cast<Json>()) entry['toStatus']: entry['changedAt'] as String};
        final min = order['estimateMinMinutes'], max = order['estimateMaxMinutes'];
        return RefreshIndicator(
          onRefresh: reload,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(statusLabels[status] ?? status, style: Theme.of(context).textTheme.headlineMedium),
              if (isOpenOrder(status) && min != null && max != null) Text('Previsão: $min a $max minutos'),
              if (order['scheduledFor'] != null) Text('Agendado para ${hourMinute(order['scheduledFor'] as String)}'),
              if (order['courierName'] != null) Text('Entregador: ${order['courierName']}'),
              if (status == 'Cancelled') Text('${order['cancelReason'] ?? ''}'),
              const SizedBox(height: 8),
              ..._paymentArea(order),
              if (status != 'Cancelled')
                for (var index = 0; index < steps.length; index++)
                  ListTile(
                    dense: true,
                    leading: Icon(index <= reached ? Icons.check_circle : Icons.radio_button_unchecked, color: index <= reached ? Colors.green : null),
                    title: Text(statusLabels[steps[index]]!, style: TextStyle(fontWeight: index == reached ? FontWeight.bold : null)),
                    trailing: Text(hourMinute(history[steps[index]] ?? (index == 0 ? order['createdAt'] as String? : null))),
                  ),
              if (order['readyPhotoId'] != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Image.network('$apiUrl/api/public/media/${order['readyPhotoId']}', errorBuilder: (_, _, _) => const SizedBox()),
                ),
              if (order['kitchenCamera'] == true && status == 'Preparing') KitchenCameraView(code: widget.code),
              if (delivery && status == 'OutForDelivery')
                OutlinedButton.icon(
                  onPressed: () => launchUrl(Uri.parse('$apiUrl/pedido/${widget.code}'), mode: LaunchMode.externalApplication),
                  icon: const Icon(Icons.map_outlined),
                  label: const Text('Ver o entregador no mapa'),
                ),
              const Divider(height: 32),
              for (final item in (order['items'] as List).cast<Json>())
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('${item['quantity']}× ${item['name']}'),
                  trailing: Text(brl(item['totalInCents'] as int)),
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Total'),
                trailing: Text(brl(order['totalInCents'] as int), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
              ),
              if (status == 'Delivered') RatingCard(code: widget.code),
            ],
          ),
        );
      },
    ),
  );
}

/// A new frame every 3 seconds, only while the order is being prepared.
class KitchenCameraView extends StatefulWidget {
  const KitchenCameraView({super.key, required this.code});

  final String code;

  @override
  State<KitchenCameraView> createState() => _KitchenCameraViewState();
}

class _KitchenCameraViewState extends State<KitchenCameraView> {
  Uint8List? _frame;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => _next());
    _next();
  }

  Future<void> _next() async {
    try {
      final frame = await Api().bytes('/api/public/orders/${Uri.encodeComponent(widget.code)}/kitchen-camera');
      if (mounted) setState(() => _frame = frame);
    } catch (_) {
      // A missed frame is replaced by the next one.
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _frame == null
      ? const SizedBox()
      : Card(
          child: Column(
            children: [
              const ListTile(leading: Icon(Icons.videocam), title: Text('Cozinha ao vivo')),
              Image.memory(_frame!, gaplessPlayback: true),
            ],
          ),
        );
}
