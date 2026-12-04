import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/widgets.dart';

/// The store's own rating, shown once the order arrives.
class RatingCard extends StatefulWidget {
  const RatingCard({super.key, required this.code});

  final String code;

  @override
  State<RatingCard> createState() => _RatingCardState();
}

class _RatingCardState extends State<RatingCard> {
  final _api = Api();
  final _scores = <String, int>{};
  String _comment = '';
  Json? _state;
  bool _sending = false;

  String get _path => '/api/public/orders/${Uri.encodeComponent(widget.code)}/rating';

  @override
  void initState() {
    super.initState();
    _api
        .get(_path)
        .then((value) {
          if (mounted) setState(() => _state = value as Json);
        })
        .catchError((Object _) {});
  }

  Future<void> _send() async {
    setState(() => _sending = true);
    try {
      final courier = _state!['courierName'] != null;
      final answer = await _api.post(_path, {
        'serviceScore': _scores['service'],
        'productScore': _scores['product'],
        'overallScore': _scores['overall'],
        'storeComment': _comment.trim().isEmpty ? null : _comment.trim(),
        'courierServiceScore': courier ? _scores['courier'] : null,
        'courierPunctualityScore': courier ? _scores['courier'] : null,
        'courierCareScore': courier ? _scores['courier'] : null,
        'courierComment': null,
      }) as Json;
      if (mounted) setState(() => _state = answer);
    } catch (error) {
      if (mounted) toast(context, error);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget _stars(String key, String label) => Row(
    children: [
      Expanded(child: Text(label)),
      for (var score = 1; score <= 5; score++)
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: '$score de 5',
          icon: Icon((_scores[key] ?? 0) >= score ? Icons.star : Icons.star_border, color: Colors.amber),
          onPressed: () => setState(() => _scores[key] = score),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final state = _state;
    if (state == null || (state['canRate'] != true && state['isRated'] != true)) return const SizedBox();
    if (state['isRated'] == true) {
      return const Card(
        child: ListTile(leading: Icon(Icons.favorite), title: Text('Obrigado pela avaliação!')),
      );
    }
    final courier = state['courierName'];
    final needed = ['service', 'product', 'overall', if (courier != null) 'courier'];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            const Text('Como foi?'),
            _stars('service', 'Atendimento'),
            _stars('product', 'Produto'),
            _stars('overall', 'No geral'),
            if (courier != null) _stars('courier', 'Entrega de $courier'),
            TextField(
              maxLength: 500,
              decoration: const InputDecoration(labelText: 'Quer contar mais?'),
              onChanged: (value) => _comment = value,
            ),
            FilledButton(onPressed: _sending || !needed.every(_scores.containsKey) ? null : _send, child: const Text('Enviar avaliação')),
          ],
        ),
      ),
    );
  }
}
