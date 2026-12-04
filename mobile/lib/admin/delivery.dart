import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/widgets.dart';
import 'kit.dart';
import 'share.dart';

typedef _Board = ({List<Json> orders, List<Json> couriers, List<Json> live});

String _address(Json order) {
  final a = order['deliveryAddress'] as Json?;
  return a == null ? '—' : '${a['street']}, ${a['number']} — ${a['district']}';
}

/// Dispatching, who is on the road, couriers and where the store delivers.
class DeliveryPage extends StatelessWidget {
  const DeliveryPage(this.panel, {super.key});

  final Panel panel;

  bool get _tracking => panel.has('rastreio');

  Future<_Board> _load() async => (
    orders: (await panel.list('${panel.base}/orders?take=100')).where((o) => o['fulfillmentType'] == 'Delivery').toList(),
    couriers: _tracking ? await panel.list('${panel.base}/couriers') : <Json>[],
    live: _tracking ? await panel.list('${panel.base}/live-deliveries') : <Json>[],
  );

  Future<void> _dispatch(BuildContext context, _Board data, Json order, Future<void> Function() reload) => chooseAction(context, 'Quem leva?', [
    for (final c in data.couriers.where((c) => c['isActive'] == true))
      (
        Icons.delivery_dining,
        '${c['name']}',
        () async {
          Json? result;
          if (!await attempt(context, () async => result = await panel.api.post('/api/admin/orders/${order['id']}/courier', {'courierId': c['id']}) as Json) ||
              !context.mounted) {
            return;
          }
          if (result!['sentToCourier'] == true) {
            toast(context, 'Enviado para ${c['name']} pelo WhatsApp da loja.');
          } else {
            await openWhatsApp('${c['phone']}', 'Entrega do pedido ${order['code']}. Abra para iniciar: $apiUrl/entrega/${result!['token']}');
          }
          await reload();
        },
      ),
  ]);

  Widget _board(BuildContext context, _Board data, Future<void> Function() reload) {
    final waiting = data.orders.where((o) => const {'Confirmed', 'Preparing', 'Ready'}.contains(o['status'])).toList();
    final route = data.orders.where((o) => o['status'] == 'OutForDelivery').toList();
    return RefreshIndicator(
      onRefresh: reload,
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Numbers([('Prontos para sair', '${waiting.where((o) => o['status'] == 'Ready').length}'), ('Em rota', '${route.length}')]),
          const Heading('Para sair'),
          if (waiting.isEmpty) const Text('Nenhuma entrega esperando.'),
          for (final o in waiting)
            Card(
              child: ListTile(
                title: Text('${o['customerName']} · ${o['status'] == 'Ready' ? 'Pronto' : 'Na cozinha'}'),
                subtitle: Text(
                  '${_address(o)}\n${brl(o['totalInCents'] as int)} · ${o['paymentStatus'] == 'Paid' ? 'pago' : 'cobrar na entrega'}${o['courierName'] == null ? '' : ' · ${o['courierName']}'}',
                ),
                isThreeLine: true,
                trailing: _tracking ? const Icon(Icons.send) : null,
                onTap: _tracking ? () => _dispatch(context, data, o, reload) : null,
              ),
            ),
          const Heading('Em rota'),
          if (route.isEmpty) const Text('Ninguém na rua agora.'),
          for (final o in route)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('${o['customerName']} · ${o['courierName'] ?? 'sem entregador'}', style: Theme.of(context).textTheme.titleMedium),
                    Text(_address(o)),
                    for (final d in data.live.where((d) => d['orderId'] == o['id'])) ...[
                      Text(d['etaMinutes'] == null ? 'Aguardando posição' : 'Cerca de ${d['etaMinutes']} min · ${qty(d['distanceKm'] as num?)} km'),
                      if (d['courier'] != null)
                        TextButton.icon(
                          onPressed: () => openLink(
                            'https://www.google.com/maps/search/?api=1&query=${(d['courier'] as Json)['latitude']},${(d['courier'] as Json)['longitude']}',
                          ),
                          icon: const Icon(Icons.location_on),
                          label: const Text('Ver o entregador no mapa'),
                        ),
                    ],
                    if (o['deliveryIssue'] != null) ...[
                      Text('Problema: ${o['deliveryIssue']}', style: TextStyle(color: Theme.of(context).colorScheme.error)),
                      TextButton(
                        onPressed: () async {
                          if (await attempt(context, () => panel.api.post('/api/admin/orders/${o['id']}/delivery-issue/resolve'))) await reload();
                        },
                        child: const Text('Marcar resolvido'),
                      ),
                    ],
                    FilledButton.tonal(
                      onPressed: () async {
                        if (!await confirm(context, 'Marcar como entregue?') || !context.mounted) return;
                        if (await attempt(
                          context,
                          () => panel.api.patch('/api/admin/orders/${o['id']}/status', {'status': 'Delivered', 'reason': null, 'changedBy': null}),
                        )) {
                          await reload();
                        }
                      },
                      child: const Text('Marcar entregue'),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _courier(BuildContext context, Json? c, Future<void> Function() reload) async {
    final saved = await showForm(
      context,
      c == null ? 'Novo entregador' : 'Entregador',
      [
        Field('name', 'Nome', initial: c?['name'], required: true),
        Field('phone', 'WhatsApp', kind: Kind.phone, initial: c?['phone'], required: true, help: 'O link de cada entrega chega neste número.'),
        if (c != null) Field('active', 'Ativo', kind: Kind.toggle, initial: c['isActive']),
      ],
      (v) {
        final body = {'name': v.text('name'), 'phone': v.text('phone'), 'isActive': c == null || v.flag('active')};
        return c == null ? panel.api.post('${panel.base}/couriers', body) : panel.api.put('/api/admin/couriers/${c['id']}', body);
      },
    );
    if (saved) await reload();
  }

  @override
  Widget build(BuildContext context) => DataPage<_Board>(
    title: 'Distribuição',
    load: _load,
    every: const Duration(seconds: 10),
    builder: _tracking ? null : _board,
    actions: (context, data, reload) => [
      IconButton(tooltip: 'Bairros e taxas', icon: const Icon(Icons.map_outlined), onPressed: () => openPage<void>(context, ZonesPage(panel))),
    ],
    tabs: _tracking
        ? [
            ('Despacho', _board),
            (
              'Entregadores',
              (context, data, reload) => Records(
                items: data.couriers,
                empty: 'Cadastre os entregadores para despachar com um toque.',
                header: [FilledButton.tonal(onPressed: () => _courier(context, null, reload), child: const Text('Novo entregador'))],
                tile: (c) => ListTile(
                  title: Text('${c['name']}${c['isActive'] == true ? '' : ' (inativo)'}'),
                  subtitle: Text('${c['phone']}'),
                  trailing: IconButton(tooltip: 'WhatsApp', icon: const Icon(Icons.chat_outlined), onPressed: () => openWhatsApp('${c['phone']}')),
                  onTap: () => _courier(context, c, reload),
                ),
              ),
            ),
          ]
        : null,
  );
}

class ZonesPage extends StatelessWidget {
  const ZonesPage(this.panel, {super.key});

  final Panel panel;

  Future<void> _edit(BuildContext context, Json? zone, Future<void> Function() reload) async {
    var data = zone ?? <String, dynamic>{};
    if (zone == null) {
      final typed = await askText(context, title: 'Novo bairro', label: 'CEP (preenche o resto) ou 0 para digitar', confirm: 'Continuar', minLength: 1);
      if (typed == null || !context.mounted) return;
      if (digits(typed).length == 8) {
        try {
          data = await panel.api.get('/api/public/lookups/cep/${digits(typed)}') as Json;
        } catch (_) {
          if (context.mounted) toast(context, 'CEP não encontrado. Preencha à mão.');
        }
      }
    }
    if (!context.mounted) return;
    final saved = await showForm(
      context,
      zone == null ? 'Novo bairro' : 'Bairro',
      [
        Field('district', 'Bairro', initial: data['district'], required: true),
        Field('fee', 'Taxa de entrega', kind: Kind.money, initial: money(zone?['feeInCents'] as int?)),
        Field('minutes', 'Tempo estimado (min)', kind: Kind.integer, initial: zone?['estimatedMinutes']),
        Field('postalCode', 'CEP', initial: data['postalCode']),
        Field('street', 'Rua', initial: data['street']),
        Field('city', 'Cidade', initial: data['city']),
        Field('state', 'UF', initial: data['state']),
        if (zone != null) Field('active', 'Atende este bairro', kind: Kind.toggle, initial: zone['isActive']),
      ],
      (v) {
        final body = {
          'district': v.text('district'),
          'feeInCents': v.cents('fee'),
          'estimatedMinutes': v.integer('minutes') > 0 ? v.integer('minutes') : null,
          'postalCode': v.text('postalCode'),
          'street': v.text('street'),
          'city': v.text('city'),
          'state': v.text('state')?.toUpperCase(),
          'isActive': zone == null || v.flag('active'),
        };
        return zone == null ? panel.api.post('${panel.base}/delivery-zones', body) : panel.api.put('/api/admin/delivery-zones/${zone['id']}', body);
      },
    );
    if (saved) await reload();
  }

  @override
  Widget build(BuildContext context) => DataPage<List<Json>>(
    title: 'Bairros e taxas',
    load: () => panel.list('${panel.base}/delivery-zones'),
    fab: (context, data, reload) =>
        FloatingActionButton.extended(onPressed: () => _edit(context, null, reload), icon: const Icon(Icons.add), label: const Text('Bairro')),
    builder: (context, data, reload) => Records(
      items: data,
      empty: 'Sem bairros cadastrados: vale a taxa fixa da loja para qualquer endereço.',
      onRefresh: reload,
      search: (z) => '${z['district']}',
      tile: (z) => ListTile(
        title: Text('${z['district']}${z['isActive'] == true ? '' : ' (não atende)'}'),
        subtitle: z['estimatedMinutes'] == null ? null : Text('${z['estimatedMinutes']} min'),
        trailing: amount(z['feeInCents'] as int),
        onTap: () => _edit(context, z, reload),
      ),
    ),
  );
}
