import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import 'kit.dart';

const _sources = {'Manual': 'Manual', 'Order': 'Pedido', 'Purchase': 'Compra'};
const _natures = {
  'Receivable': ['Vendas', 'Vendas a prazo', 'Serviços', 'Aportes', 'Outras receitas'],
  'Payable': ['Fornecedores', 'Aluguel', 'Folha de pagamento', 'Energia e água', 'Impostos', 'Marketing', 'Manutenção', 'Taxas e tarifas', 'Outras despesas'],
};
const _methods = ['Dinheiro', 'Pix', 'Cartão', 'Boleto', 'Transferência', 'Débito em conta'];

int _sum(Iterable<Json> entries) => entries.fold(0, (total, entry) => total + (entry['amountInCents'] as int));

/// The date a settled title moved the money.
String _settledOn(Json entry) => '${entry['settledOn'] ?? entry['settledAt'] ?? ''}'.padRight(10).substring(0, 10).trim();

DateTime _addMonths(DateTime date, int months) => DateTime(date.year, date.month + months, date.day);

/// Splits a total in monthly installments; the last one takes the rounding.
List<int> installments(int total, int count) => [for (var i = 0; i < count; i++) i == count - 1 ? total - (total ~/ count) * (count - 1) : total ~/ count];

/// Realized balance plus everything still open, day by day for 30 days. Overdue titles count today.
({int realized, List<({String date, int inflow, int outflow, int balance})> days}) cashFlow(List<Json> entries, DateTime now) {
  int signed(Json e) => e['type'] == 'Receivable' ? e['amountInCents'] as int : -(e['amountInCents'] as int);
  final today = isoDay(now);
  final realized = entries.where((e) => e['status'] == 'Settled').fold(0, (total, e) => total + signed(e));
  final open = entries.where((e) => e['status'] == 'Open').toList();
  var balance = realized;
  final days = <({String date, int inflow, int outflow, int balance})>[];
  for (var i = 0; i < 30; i++) {
    final date = isoDay(DateTime(now.year, now.month, now.day + i));
    final due = open.where((e) => '${e['dueOn']}' == date || (i == 0 && '${e['dueOn']}'.compareTo(today) < 0));
    final inflow = _sum(due.where((e) => e['type'] == 'Receivable'));
    final outflow = _sum(due.where((e) => e['type'] == 'Payable'));
    balance += inflow - outflow;
    days.add((date: date, inflow: inflow, outflow: outflow, balance: balance));
  }
  return (realized: realized, days: days);
}

class FinancePage extends StatelessWidget {
  const FinancePage(this.panel, {super.key});

  final Panel panel;

  Future<void> _create(BuildContext context, String type, Future<void> Function() reload) async {
    final saved = await showForm(
      context,
      type == 'Receivable' ? 'Conta a receber' : 'Conta a pagar',
      [
        const Field('description', 'Histórico', required: true),
        Field('category', 'Natureza', kind: Kind.choice, options: {for (final nature in _natures[type]!) nature: nature}),
        Field('counterparty', type == 'Receivable' ? 'Cliente' : 'Fornecedor / favorecido'),
        const Field('document', 'Nº do documento'),
        const Field('amount', 'Valor total', kind: Kind.money, required: true),
        Field('dueOn', '1º vencimento', kind: Kind.date, initial: isoDay(), required: true),
        const Field('installments', 'Parcelas (mensais)', kind: Kind.integer, initial: 1),
      ],
      (v) async {
        final count = v.integer('installments').clamp(1, 36);
        final first = DateTime.parse(v.text('dueOn')!);
        final parts = installments(v.cents('amount'), count);
        for (var i = 0; i < count; i++) {
          final document = v.text('document');
          await panel.api.post('${panel.base}/financial-entries', {
            'type': type,
            'category': v.text('category'),
            'description': count > 1 ? '${v.text('description')} (${i + 1}/$count)' : v.text('description'),
            'amountInCents': parts[i],
            'dueOn': isoDay(_addMonths(first, i)),
            'counterparty': v.text('counterparty'),
            'documentNumber': count > 1 && document != null ? '$document/${i + 1}' : document,
          });
        }
      },
      save: 'Lançar',
    );
    if (saved) await reload();
  }

  Future<void> _settle(BuildContext context, Json entry, Future<void> Function() reload) async {
    final saved = await showForm(
      context,
      entry['type'] == 'Receivable' ? 'Baixa de recebimento' : 'Baixa de pagamento',
      [
        Field('on', 'Data da baixa', kind: Kind.date, initial: isoDay(), required: true),
        Field('method', 'Forma', kind: Kind.choice, options: {for (final method in _methods) method: method}),
      ],
      (v) => panel.api.post('/api/admin/financial-entries/${entry['id']}/settle', {'method': v.text('method'), 'on': v.text('on')}),
      save: 'Confirmar baixa',
      header: ListTile(
        title: Text('${entry['description']}'),
        subtitle: Text('vence ${brDay(entry['dueOn'] as String)}'),
        trailing: amount(entry['amountInCents'] as int),
      ),
    );
    if (saved) await reload();
  }

  Future<void> _open(BuildContext context, Json entry, Future<void> Function() reload) async {
    Future<void> post(String action, String question) async {
      if (!await confirm(context, question)) return;
      if (context.mounted && await attempt(context, () => panel.api.post('/api/admin/financial-entries/${entry['id']}/$action'))) await reload();
    }

    await chooseAction(context, '${entry['description']}', [
      if (entry['status'] == 'Open') (Icons.check_circle_outline, 'Dar baixa', () => _settle(context, entry, reload)),
      if (entry['status'] == 'Settled' && entry['source'] == 'Manual') (Icons.undo, 'Estornar a baixa', () => post('reopen', 'Estornar a baixa deste título?')),
      if (entry['status'] == 'Open' && entry['source'] == 'Manual') (Icons.delete_outline, 'Cancelar título', () => post('cancel', 'Cancelar este título?')),
    ]);
  }

  String _situation(Json entry) {
    if (entry['status'] == 'Cancelled') return 'Cancelado';
    if (entry['status'] == 'Settled') return 'Baixado em ${brDay(_settledOn(entry))}';
    final difference = '${entry['dueOn']}'.compareTo(isoDay());
    return difference < 0 ? 'Vencido' : (difference == 0 ? 'Vence hoje' : 'Em aberto');
  }

  Widget _titles(BuildContext context, List<Json> entries, String type, Future<void> Function() reload) {
    final today = isoDay();
    final week = isoDay(DateTime.now().add(const Duration(days: 7)));
    final open = entries.where((e) => e['status'] == 'Open');
    final mine = open.where((e) => e['type'] == type);
    return Records(
      items: entries.where((e) => e['type'] == type).toList()..sort((a, b) => '${a['dueOn']}'.compareTo('${b['dueOn']}')),
      empty: type == 'Receivable'
          ? 'Nenhum título a receber. Os pedidos pagos entram aqui sozinhos.'
          : 'Nenhuma conta a pagar. As compras lançadas entram aqui sozinhas.',
      onRefresh: reload,
      search: (e) => '${e['description']} ${e['counterparty'] ?? ''} ${e['documentNumber'] ?? ''} ${e['category']}',
      filters: {
        'Em aberto': (e) => e['status'] == 'Open',
        'Vencidos': (e) => e['status'] == 'Open' && '${e['dueOn']}'.compareTo(today) < 0,
        '7 dias': (e) => e['status'] == 'Open' && '${e['dueOn']}'.compareTo(today) >= 0 && '${e['dueOn']}'.compareTo(week) <= 0,
        'Baixados': (e) => e['status'] == 'Settled',
      },
      header: [
        Numbers([
          (type == 'Receivable' ? 'A receber' : 'A pagar', brl(_sum(mine))),
          ('Vencido', brl(_sum(mine.where((e) => '${e['dueOn']}'.compareTo(today) < 0)))),
        ]),
      ],
      tile: (e) => Card(
        child: ListTile(
          title: Text('${e['description']}'),
          subtitle: Text('${brDay(e['dueOn'] as String)} · ${_situation(e)}\n${e['counterparty'] ?? e['category']} · ${_sources[e['source']]}'),
          isThreeLine: true,
          trailing: amount(e['amountInCents'] as int),
          onTap: () => _open(context, e, reload),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => DataPage<List<Json>>(
    title: 'Financeiro',
    load: () => panel.list('${panel.base}/financial-entries'),
    fab: (context, data, reload) => FloatingActionButton.extended(
      onPressed: () => chooseAction(context, 'Novo título', [
        (Icons.call_received, 'A receber', () => _create(context, 'Receivable', reload)),
        (Icons.call_made, 'A pagar', () => _create(context, 'Payable', reload)),
      ]),
      icon: const Icon(Icons.add),
      label: const Text('Lançar'),
    ),
    builder: null,
    tabs: [
      ('A receber', (context, data, reload) => _titles(context, data, 'Receivable', reload)),
      ('A pagar', (context, data, reload) => _titles(context, data, 'Payable', reload)),
      (
        'Fluxo de caixa',
        (context, data, reload) {
          final flow = cashFlow(data, DateTime.now());
          final month = '${isoDay().substring(0, 8)}01';
          final settled = data.where((e) => e['status'] == 'Settled' && _settledOn(e).compareTo(month) >= 0);
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Numbers([
                ('Saldo realizado', brl(flow.realized)),
                ('Resultado do mês', brl(_sum(settled.where((e) => e['type'] == 'Receivable')) - _sum(settled.where((e) => e['type'] == 'Payable')))),
              ]),
              const Heading('Próximos 30 dias (vencidos entram hoje)'),
              for (final (index, day) in flow.days.indexed)
                if (index == 0 || day.inflow != 0 || day.outflow != 0)
                  Card(
                    child: ListTile(
                      title: Text(index == 0 ? 'Hoje' : brDay(day.date)),
                      subtitle: Text('entra ${brl(day.inflow)} · sai ${brl(day.outflow)}'),
                      trailing: amount(day.balance),
                    ),
                  ),
            ],
          );
        },
      ),
      (
        'Extrato',
        (context, data, reload) => Records(
          items: data.where((e) => e['status'] == 'Settled').toList()..sort((a, b) => _settledOn(b).compareTo(_settledOn(a))),
          empty: 'Nenhuma baixa ainda.',
          search: (e) => '${e['description']} ${e['counterparty'] ?? ''}',
          onRefresh: reload,
          tile: (e) => ListTile(
            title: Text('${e['description']}'),
            subtitle: Text('${brDay(_settledOn(e))} · ${e['settlementMethod'] ?? e['category']}'),
            trailing: amount(e['type'] == 'Receivable' ? e['amountInCents'] as int : -(e['amountInCents'] as int)),
            onTap: () => _open(context, e, reload),
          ),
        ),
      ),
    ],
  );
}
