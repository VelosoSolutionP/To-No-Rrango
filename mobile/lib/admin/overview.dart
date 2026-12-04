import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import 'accounting.dart';
import 'kit.dart';
import 'quotations.dart';
import 'sales.dart';

const _lanes = {
  'Novos': ['Pending'],
  'Em preparo': ['Confirmed', 'Preparing'],
  'Prontos': ['Ready'],
  'Em rota': ['OutForDelivery'],
};
const _payments = {'Cash': 'Dinheiro', 'Pix': 'Pix', 'CardOnDelivery': 'Cartão na entrega', 'Online': 'Cartão online'};

/// Days without sales stay on the chart, so the bars show the real rhythm of the period.
List<({String day, int orders, int revenue})> fillPeriod(List<Json> days, int length, DateTime now) {
  final known = {for (final d in days) '${d['day']}': d};
  return [
    for (var i = length - 1; i >= 0; i--)
      () {
        final key = isoDay(DateTime(now.year, now.month, now.day - i));
        return (day: key, orders: (known[key]?['orders'] as int?) ?? 0, revenue: (known[key]?['revenueInCents'] as int?) ?? 0);
      }(),
  ];
}

typedef _Data = ({List<Json> orders, Json? report, Json? accounting, List<Json> savings});

class OverviewPage extends StatefulWidget {
  const OverviewPage(this.panel, {super.key});

  final Panel panel;

  @override
  State<OverviewPage> createState() => _OverviewPageState();
}

class _OverviewPageState extends State<OverviewPage> {
  int _days = 30;

  Panel get panel => widget.panel;

  /// Extras that fail or are not contracted just stay off the screen.
  Future<T?> _try<T>(bool wanted, Future<T> Function() load) async {
    if (!wanted) return null;
    try {
      return await load();
    } catch (_) {
      return null;
    }
  }

  Future<_Data> _load() async => (
    orders: panel.has('pedidos') ? await panel.list('${panel.base}/orders?take=100') : <Json>[],
    report: await _try(panel.canManage && panel.has('relatorios'), () async => await panel.api.get('${panel.base}/dashboard?days=$_days') as Json),
    accounting: await _try(panel.canManage, () async => await panel.api.get('${panel.base}/accounting') as Json),
    savings: await _try(panel.canManage && panel.has('estoque'), () => panel.list('${panel.base}/quotations/savings')) ?? <Json>[],
  );

  @override
  Widget build(BuildContext context) => DataPage<_Data>(
    key: ValueKey(_days),
    title: 'Visão geral',
    load: _load,
    every: const Duration(seconds: 30),
    builder: (context, data, reload) {
      final report = data.report;
      final sales = report?['sales'] as Json?;
      final valid = sales == null ? 0 : (sales['ordersCount'] as int) - (sales['cancelledCount'] as int);
      final days = sales == null ? <({String day, int orders, int revenue})>[] : fillPeriod(rows(sales['byDay']), _days, DateTime.now());
      final peak = days.fold(1, (m, d) => d.revenue > m ? d.revenue : m);
      return RefreshIndicator(
        onRefresh: reload,
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            if (data.accounting != null && data.accounting!['contact'] == null)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.info_outline),
                  title: const Text('Quem é a sua contadora?'),
                  subtitle: const Text('Cadastre uma vez e o fechamento do mês passa a ir sozinho.'),
                  onTap: () => openPage<void>(context, AccountingPage(panel)).then((_) => reload()),
                ),
              ),
            if (data.savings.isNotEmpty) SavingsCard(data.savings),
            const Heading('Pedidos agora'),
            Numbers([for (final lane in _lanes.entries) (lane.key, '${data.orders.where((o) => lane.value.contains(o['status'])).length}')]),
            if (sales != null) ...[
              const Heading('Relatório'),
              Period(days: _days, onChanged: (d) => setState(() => _days = d)),
              Numbers([
                ('Faturamento', brl(sales['revenueInCents'] as int)),
                ('Ticket médio', brl(valid > 0 ? (sales['revenueInCents'] as int) / valid : 0)),
                ('Pedidos válidos', '$valid'),
                ('Cancelados', '${sales['cancelledCount']}'),
                ('Entradas baixadas', brl(report!['receivedInCents'] as int)),
                ('Saídas baixadas', brl(report['paidOutInCents'] as int)),
                ('Contas a pagar', brl(report['openPayablesInCents'] as int)),
                ('Custo dos insumos', brl(report['costOfGoodsInCents'] as int)),
              ]),
              const Heading('Faturamento por dia'),
              SizedBox(
                height: 140,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final d in days)
                      Expanded(
                        child: Tooltip(
                          message: '${brDay(d.day)}: ${brl(d.revenue)} · ${d.orders} pedido(s)',
                          triggerMode: TooltipTriggerMode.tap,
                          child: Container(
                            height: 140,
                            alignment: Alignment.bottomCenter,
                            padding: const EdgeInsets.symmetric(horizontal: 1),
                            child: Container(height: d.revenue == 0 ? 1 : 4 + 136 * d.revenue / peak, color: Theme.of(context).colorScheme.primary),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Text('Maior dia: ${brl(peak == 1 ? 0 : peak)}. Toque numa barra para ver o dia.', style: Theme.of(context).textTheme.bodySmall),
              const Heading('Mais vendidos'),
              for (final item in rows(sales['topItems']))
                ListTile(dense: true, title: Text('${item['quantity']}× ${item['name']}'), trailing: Text(brl(item['revenueInCents'] as int))),
              const Heading('Formas de pagamento'),
              for (final p in rows(sales['byPayment']))
                ListTile(dense: true, title: Text('${_payments[p['method']] ?? p['method']} · ${p['count']}'), trailing: Text(brl(p['totalInCents'] as int))),
            ],
          ],
        ),
      );
    },
  );
}
