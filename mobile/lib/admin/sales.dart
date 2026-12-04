/// Coupons, cashback, winning customers back and the ratings they leave.
library;

import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import 'kit.dart';

const _kinds = {'Percent': 'Porcentagem (%)', 'Fixed': 'Valor em reais', 'FreeDelivery': 'Entrega grátis'};

String discountLabel(Json coupon) => switch (coupon['kind']) {
  'FreeDelivery' => 'entrega grátis',
  'Percent' => '${coupon['value']}% de desconto',
  _ => '${brl(coupon['value'] as int)} de desconto',
};

/// Percent is a whole number; a fixed discount travels in cents.
int couponValue(String kind, String? typed) => switch (kind) {
  'FreeDelivery' => 0,
  'Percent' => toDecimal(typed).round(),
  _ => toCents(typed),
};

typedef _Sales = ({List<Json> coupons, Json cashback, Json winback});

class CouponsPage extends StatelessWidget {
  const CouponsPage(this.panel, {super.key});

  final Panel panel;

  Future<void> _create(BuildContext context, Future<void> Function() reload) async {
    final saved = await showForm(
      context,
      'Novo cupom',
      const [
        Field('code', 'Código (o cliente digita)', required: true),
        Field('kind', 'Tipo', kind: Kind.choice, options: _kinds),
        Field('value', 'Desconto (% ou R\$)', kind: Kind.decimal, initial: '10', help: 'Não vale para entrega grátis.'),
        Field('first', 'Só na primeira compra', kind: Kind.toggle),
        Field('minimum', 'Pedido mínimo (opcional)', kind: Kind.money),
        Field('uses', 'Limite de usos (opcional)', kind: Kind.integer),
        Field('until', 'Vale até (opcional)', kind: Kind.date),
        Field('description', 'Observação (só você vê)'),
      ],
      (v) {
        final until = v.text('until');
        return panel.api.post('${panel.base}/coupons', {
          'code': v.text('code'),
          'description': v.text('description'),
          'kind': v.text('kind'),
          'value': couponValue(v.text('kind')!, v.text('value')),
          'firstOrderOnly': v.flag('first'),
          'minimumOrderInCents': v.cents('minimum'),
          'maxUses': v.integer('uses') > 0 ? v.integer('uses') : null,
          'validUntil': until == null ? null : DateTime.parse('${until}T23:59:59').toUtc().toIso8601String(),
          'isActive': true,
        });
      },
      save: 'Criar cupom',
    );
    if (saved) await reload();
  }

  Future<void> _actions(BuildContext context, Json coupon, Future<void> Function() reload) {
    final path = '${panel.base}/coupons/${coupon['id']}';
    final active = coupon['isActive'] == true;
    return chooseAction(context, '${coupon['code']}', [
      (
        active ? Icons.pause_circle_outline : Icons.play_circle_outline,
        active ? 'Pausar' : 'Ativar',
        () async {
          final body = {
            for (final k in ['code', 'description', 'kind', 'value', 'minimumOrderInCents', 'maxUses', 'validUntil', 'firstOrderOnly']) k: coupon[k],
            'isActive': !active,
          };
          if (await attempt(context, () => panel.api.put(path, body))) await reload();
        },
      ),
      (
        Icons.delete_outline,
        'Apagar',
        () async {
          if (await confirm(context, 'Apagar o cupom ${coupon['code']}?') && context.mounted && await attempt(context, () => panel.api.delete(path))) {
            await reload();
          }
        },
      ),
    ]);
  }

  Future<void> _cashback(BuildContext context, Json current, Future<void> Function() reload) async {
    final saved = await showForm(context, 'Cashback', [
      Field('on', 'Ligado', kind: Kind.toggle, initial: current['isEnabled'], help: 'Parte do valor dos produtos volta como saldo quando o pedido é entregue.'),
      Field('percent', 'Volta como saldo (%)', kind: Kind.integer, initial: current['percent']),
      Field('days', 'Saldo vale por (dias)', kind: Kind.integer, initial: current['validDays']),
    ], (v) => panel.api.put('${panel.base}/cashback', {'isEnabled': v.flag('on'), 'percent': v.integer('percent'), 'validDays': v.integer('days')}));
    if (saved) await reload();
  }

  Future<void> _winback(BuildContext context, _Sales data, Future<void> Function() reload) async {
    final current = data.winback;
    final saved = await showForm(context, 'Chamar quem sumiu', [
      Field(
        'on',
        'Ligado',
        kind: Kind.toggle,
        initial: current['isEnabled'],
        help: 'Manda convite com cupom pelo WhatsApp da loja. No máximo ${current['dailyLimit']} por dia, das 10h às 20h.',
      ),
      Field(
        'coupon',
        'Cupom do convite',
        kind: Kind.choice,
        initial: current['couponId'] ?? '',
        options: {
          '': 'Escolha um cupom',
          for (final c in data.coupons.where((c) => c['isActive'] == true)) c['id'] as String: '${c['code']} (${discountLabel(c)})',
        },
      ),
      Field('days', 'Sem pedir há quantos dias', kind: Kind.integer, initial: current['inactiveDays']),
    ], (v) => panel.api.put('${panel.base}/winback', {'isEnabled': v.flag('on'), 'couponId': v.text('coupon'), 'inactiveDays': v.integer('days')}));
    if (saved) await reload();
  }

  @override
  Widget build(BuildContext context) => DataPage<_Sales>(
    title: 'Cupons e fidelidade',
    load: () async => (
      coupons: await panel.list('${panel.base}/coupons'),
      cashback: await panel.api.get('${panel.base}/cashback') as Json,
      winback: await panel.api.get('${panel.base}/winback') as Json,
    ),
    fab: (context, data, reload) =>
        FloatingActionButton.extended(onPressed: () => _create(context, reload), icon: const Icon(Icons.add), label: const Text('Cupom')),
    builder: (context, data, reload) => Records(
      items: data.coupons,
      empty: 'Nenhum cupom ainda. Crie o primeiro e divulgue o código.',
      onRefresh: reload,
      header: [
        Card(
          child: ListTile(
            leading: const Icon(Icons.savings_outlined),
            title: Text('Cashback ${data.cashback['isEnabled'] == true ? '(ligado)' : '(desligado)'}'),
            subtitle: Text('${data.cashback['customersWithBalance']} cliente(s) com saldo · ${brl(data.cashback['outstandingInCents'] as int)}'),
            onTap: () => _cashback(context, data.cashback, reload),
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.waving_hand_outlined),
            title: Text('Chamar quem sumiu ${data.winback['isEnabled'] == true ? '(ligado)' : '(desligado)'}'),
            subtitle: Text('${data.winback['waitingCount']} cliente(s) se encaixam hoje'),
            onTap: () => _winback(context, data, reload),
          ),
        ),
        const Heading('Seus cupons'),
      ],
      tile: (c) => Card(
        child: ListTile(
          title: Text('${c['code']}${c['isActive'] == true ? '' : ' (pausado)'}'),
          subtitle: Text(
            '${discountLabel(c)}${c['firstOrderOnly'] == true ? ' · só 1ª compra' : ''}\n${c['usedCount']}${c['maxUses'] == null ? '' : ' de ${c['maxUses']}'} uso(s)${c['validUntil'] == null ? '' : ' · até ${brDay(c['validUntil'] as String)}'}',
          ),
          isThreeLine: true,
          onTap: () => _actions(context, c, reload),
        ),
      ),
    ),
  );
}

String _score(Object? value) => value == null ? '—' : '${(value as num).toStringAsFixed(1).replaceAll('.', ',')} ★';

/// Chips to choose the period of a report.
class Period extends StatelessWidget {
  const Period({super.key, required this.days, required this.onChanged});

  final int days;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    children: [
      for (final d in [7, 30, 90]) ChoiceChip(label: Text('$d dias'), selected: days == d, onSelected: (_) => onChanged(d)),
    ],
  );
}

class RatingsPage extends StatefulWidget {
  const RatingsPage(this.panel, {super.key});

  final Panel panel;

  @override
  State<RatingsPage> createState() => _RatingsPageState();
}

class _RatingsPageState extends State<RatingsPage> {
  int _days = 30;

  @override
  Widget build(BuildContext context) => DataPage<Json>(
    key: ValueKey(_days),
    title: 'Avaliações',
    load: () async => await widget.panel.api.get('${widget.panel.base}/ratings?days=$_days') as Json,
    builder: (context, data, reload) {
      final store = data['store'] as Json;
      return ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Period(days: _days, onChanged: (d) => setState(() => _days = d)),
          Numbers([
            ('Avaliações', '${data['count']}'),
            ('Atendimento', _score(store['service'])),
            ('Produtos', _score(store['product'])),
            ('Geral', _score(store['overall'])),
          ]),
          if (rows(data['problems']).isNotEmpty) const Heading('Pontos de atenção'),
          for (final p in rows(data['problems']))
            ListTile(dense: true, title: Text('${p['dimension']}'), trailing: Text('${p['lowScores']} nota(s) baixa(s) em ${p['total']}')),
          if (rows(data['couriers']).isNotEmpty) const Heading('Entregadores'),
          for (final c in rows(data['couriers']))
            ListTile(
              title: Text('${c['courierName']} · ${c['count']}'),
              subtitle: Text('atendimento ${_score(c['service'])} · pontualidade ${_score(c['punctuality'])} · cuidado ${_score(c['care'])}'),
            ),
          const Heading('Últimas avaliações'),
          if (rows(data['recent']).isEmpty) const Text('Ainda não há avaliações no período.'),
          for (final r in rows(data['recent']))
            Card(
              child: ListTile(
                title: Text('Atendimento ${r['serviceScore']} · produtos ${r['productScore']} · geral ${r['overallScore']}'),
                subtitle: Text(
                  [
                    hourMinute(r['createdAt'] as String),
                    if (r['storeComment'] != null) '“${r['storeComment']}”',
                    if (r['courierName'] != null) 'Entregador ${r['courierName']}',
                    if (r['courierComment'] != null) '“${r['courierComment']}”',
                  ].join('\n'),
                ),
              ),
            ),
        ],
      );
    },
  );
}
