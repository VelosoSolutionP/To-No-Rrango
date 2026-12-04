import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/widgets.dart';
import 'kit.dart';
import 'share.dart';

const _bidLabels = {
  'Invited': 'Aguardando resposta',
  'Negotiating': 'Negociando',
  'Final': 'Preço final',
  'Declined': 'Não vai cotar',
  'Won': 'Compra fechada',
  'Lost': 'Não escolhido',
};
const _statusLabels = {'Open': 'Aberta', 'Closed': 'Comprada', 'Cancelled': 'Cancelada'};
const _checks = {
  'Confirmed': '✓ confere com o documento',
  'Differs': '⚠ diferente no documento',
  'NotFound': '⚠ não achei no documento',
  'Unreadable': '⚠ foto ou digitalizado: confira você',
};

/// What the negotiation saved, from purchases actually closed.
class SavingsCard extends StatelessWidget {
  const SavingsCard(this.months, {super.key});

  final List<Json> months;

  @override
  Widget build(BuildContext context) {
    final current = months.first;
    return Card(
      child: ListTile(
        leading: const Icon(Icons.savings_outlined),
        title: Text('Economia nas compras este mês: ${brl(current['savedInCents'] as int)}'),
        subtitle: Text(
          (current['purchases'] as int) == 0
              ? 'Nenhuma compra fechada por cotação neste mês ainda.'
              : '${qty(current['percent'] as num)}% abaixo das primeiras propostas, em ${current['purchases']} compra(s).',
        ),
      ),
    );
  }
}

class QuotationsPage extends StatelessWidget {
  const QuotationsPage(this.panel, {super.key});

  final Panel panel;

  @override
  Widget build(BuildContext context) => DataPage<({List<Json> list, List<Json> savings})>(
    title: 'Cotação',
    load: () async => (list: await panel.list('${panel.base}/quotations'), savings: await panel.list('${panel.base}/quotations/savings')),
    fab: (context, data, reload) => FloatingActionButton.extended(
      onPressed: () async {
        await openPage<void>(context, _NewQuotation(panel));
        await reload();
      },
      icon: const Icon(Icons.add),
      label: const Text('Nova cotação'),
    ),
    builder: (context, data, reload) => Records(
      items: data.list,
      empty: 'Nenhuma cotação ainda. Cadastre os fornecedores e crie a primeira.',
      onRefresh: reload,
      header: [if (data.savings.isNotEmpty) SavingsCard(data.savings)],
      tile: (q) => Card(
        child: ListTile(
          title: Text('${q['title']}'),
          subtitle: Text(
            '${_statusLabels[q['status']]} · ${q['answered']} de ${q['suppliers']} responderam · ${q['lines']} item(ns)\nprazo ${hourMinute(q['deadline'] as String)}',
          ),
          isThreeLine: true,
          onTap: () async {
            await openPage<void>(context, _QuotationPage(panel, q['id'] as String));
            await reload();
          },
        ),
      ),
    ),
  );
}

/// Offers to send the messages the system could not send by itself.
Future<void> _deliver(BuildContext context, List<Json> messages) async {
  final waiting = messages.where((m) => m['sentByWhatsApp'] != true).toList();
  if (waiting.isEmpty) {
    if (messages.isNotEmpty) toast(context, 'Mensagens na fila do WhatsApp da loja.');
    return;
  }
  await chooseAction(context, 'Enviar aos fornecedores', [
    for (final m in waiting)
      (Icons.chat_outlined, '${m['supplierName']}', () => m['phone'] == null ? copy(context, '${m['text']}') : openWhatsApp('${m['phone']}', '${m['text']}')),
  ]);
}

class _DraftLine {
  _DraftLine({this.stockItemId, this.name = '', this.unit = 'un', this.quantity = ''});

  String? stockItemId;
  String name;
  String unit;
  String quantity;
}

class _NewQuotation extends StatefulWidget {
  const _NewQuotation(this.panel);

  final Panel panel;

  @override
  State<_NewQuotation> createState() => _NewQuotationState();
}

class _NewQuotationState extends State<_NewQuotation> {
  String _title = 'Compra da semana';
  var _lines = [_DraftLine()];
  List<Json> _suppliers = [];
  final _chosen = <String>{};
  int _hours = 48;
  bool _mention = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    widget.panel
        .list('${widget.panel.base}/suppliers')
        .then((list) {
          if (mounted) setState(() => _suppliers = list.where((s) => s['isActive'] == true).toList());
        })
        .catchError((Object error) {
          if (mounted) toast(context, error);
        });
  }

  Future<void> _fill() => attempt(context, () async {
    final low = await widget.panel.list('${widget.panel.base}/quotations/suggestion');
    if (!mounted) return;
    toast(context, low.isEmpty ? 'Nada no estoque está no mínimo.' : '${low.length} item(ns) no estoque mínimo.');
    if (low.isNotEmpty) {
      setState(
        () => _lines = [
          for (final i in low)
            _DraftLine(stockItemId: i['stockItemId'] as String?, name: '${i['name']}', unit: '${i['unit']}', quantity: qty(i['quantity'] as num)),
        ],
      );
    }
  });

  Future<void> _send() async {
    final lines = _lines.where((l) => l.name.trim().isNotEmpty).toList();
    if (lines.isEmpty || _chosen.isEmpty) return toast(context, 'Informe os itens e escolha os fornecedores.');
    setState(() => _busy = true);
    Json? result;
    await attempt(context, () async {
      result = await widget.panel.api.post('${widget.panel.base}/quotations', {
        'title': _title.trim().isEmpty ? 'Compra da semana' : _title.trim(),
        'hours': _hours,
        'mayMentionCompetition': _mention,
        'supplierIds': _chosen.toList(),
        'lines': [
          for (final l in lines) {'stockItemId': l.stockItemId, 'name': l.name, 'unit': l.unit, 'quantity': toDecimal(l.quantity)},
        ],
      }) as Json;
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (result == null) return;
    await _deliver(context, rows(result!['messages']));
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Nova cotação')),
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextFormField(
            initialValue: _title,
            decoration: const InputDecoration(labelText: 'Nome da cotação'),
            onChanged: (v) => _title = v,
          ),
          const Heading('O que comprar'),
          OutlinedButton(onPressed: _fill, child: const Text('Puxar o que está acabando')),
          for (final line in _lines)
            Padding(
              key: ObjectKey(line),
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  Expanded(
                    flex: 4,
                    child: TextFormField(
                      initialValue: line.name,
                      decoration: const InputDecoration(labelText: 'Produto'),
                      onChanged: (v) {
                        line.name = v;
                        line.stockItemId = null;
                      },
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    flex: 2,
                    child: TextFormField(
                      initialValue: line.quantity,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Qtd'),
                      onChanged: (v) => line.quantity = v,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    flex: 2,
                    child: TextFormField(
                      initialValue: line.unit,
                      decoration: const InputDecoration(labelText: 'Un'),
                      onChanged: (v) => line.unit = v,
                    ),
                  ),
                  IconButton(tooltip: 'Tirar item', icon: const Icon(Icons.close), onPressed: () => setState(() => _lines.remove(line))),
                ],
              ),
            ),
          TextButton.icon(onPressed: () => setState(() => _lines.add(_DraftLine())), icon: const Icon(Icons.add), label: const Text('Item')),
          const Heading('Fornecedores'),
          if (_suppliers.isEmpty) const Text('Cadastre fornecedores, com telefone, em Fornecedores.'),
          for (final s in _suppliers)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('${s['tradeName'] ?? s['name']}'),
              subtitle: Text('${s['phone'] ?? 'sem telefone'}'),
              value: _chosen.contains(s['id']),
              onChanged: (on) => setState(() => on == true ? _chosen.add(s['id'] as String) : _chosen.remove(s['id'])),
            ),
          DropdownButtonFormField<int>(
            initialValue: _hours,
            decoration: const InputDecoration(labelText: 'Prazo para responder'),
            items: const [
              DropdownMenuItem(value: 24, child: Text('24 horas')),
              DropdownMenuItem(value: 48, child: Text('48 horas')),
              DropdownMenuItem(value: 72, child: Text('3 dias')),
              DropdownMenuItem(value: 168, child: Text('7 dias')),
            ],
            onChanged: (v) => _hours = v ?? 48,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Usar na negociação o que os outros ofereceram'),
            subtitle: const Text('Nomes nunca aparecem e só se cita o que for verdade.'),
            value: _mention,
            onChanged: (v) => setState(() => _mention = v),
          ),
          FilledButton(onPressed: _busy ? null : _send, child: const Text('Pedir cotação')),
        ],
      ),
    ),
  );
}

class _QuotationPage extends StatelessWidget {
  const _QuotationPage(this.panel, this.id);

  final Panel panel;
  final String id;

  String get _base => '${panel.base}/quotations/$id';

  Future<void> _post(BuildContext context, String path, Object? body, Future<void> Function() reload) async {
    Json? result;
    if (!await attempt(context, () async => result = await panel.api.post(path, body) as Json?) || !context.mounted) return;
    await _deliver(context, rows(result?['messages']));
    await reload();
  }

  Future<void> _buy(BuildContext context, String? bidId, String label, Future<void> Function() reload) async {
    if (!await confirm(context, 'Fechar a compra $label?', message: 'A cotação é encerrada e o pedido vai para o(s) fornecedor(es).', yes: 'Fechar compra') ||
        !context.mounted) {
      return;
    }
    await _post(context, '$_base/award', {'bidId': bidId}, reload);
  }

  @override
  Widget build(BuildContext context) => DataPage<Json>(
    title: 'Cotação',
    load: () async => await panel.api.get(_base) as Json,
    every: const Duration(seconds: 30),
    builder: (context, data, reload) {
      final open = data['status'] == 'Open';
      final lines = {for (final l in rows(data['lines'])) l['id']: l};
      final plan = data['plan'] as Json?;
      return ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Text('${data['title']} · ${_statusLabels[data['status']]}', style: Theme.of(context).textTheme.titleLarge),
          Text('Prazo: ${hourMinute(data['deadline'] as String)}'),
          if (plan != null)
            Card(
              color: Theme.of(context).colorScheme.primaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Melhor compra agora: ${brl(plan['totalInCents'] as int)}', style: Theme.of(context).textTheme.titleMedium),
                    if ((plan['savedInCents'] as int) > 0) Text('Já negociado para baixo: ${brl(plan['savedInCents'] as int)}'),
                    for (final s in rows(plan['suppliers']))
                      Text(
                        '${s['supplierName']}: ${rows(s['items']).map((i) => lines[i['lineId']]?['name']).join(', ')} · ${brl(s['itemsInCents'] as int)}${(s['freightInCents'] as int) > 0 ? ' + frete ${brl(s['freightInCents'] as int)}' : ' · frete grátis'}${s['meetsMinimum'] == true ? '' : ' (abaixo do mínimo de ${brl(s['minimumOrderInCents'] as int)})'}',
                      ),
                    if ((plan['missingLines'] as List).isNotEmpty)
                      Text('Ninguém cotou: ${(plan['missingLines'] as List).map((i) => lines[i]?['name']).join(', ')}.'),
                    const SizedBox(height: 8),
                    if (open) FilledButton(onPressed: () => _buy(context, null, 'pela melhor combinação', reload), child: const Text('Comprar assim')),
                  ],
                ),
              ),
            ),
          for (final bid in rows(data['bids']))
            Card(
              child: ExpansionTile(
                title: Text('${bid['supplierName']}'),
                subtitle: Text(
                  '${_bidLabels[bid['status']]}${rows(bid['offers']).isEmpty ? '' : ' · ${brl(bid['currentTotalInCents'] as int)}'}${(bid['firstTotalInCents'] as int) > (bid['currentTotalInCents'] as int) ? ' · baixou ${((1 - (bid['currentTotalInCents'] as int) / (bid['firstTotalInCents'] as int)) * 100).toStringAsFixed(1).replaceAll('.', ',')}%' : ''}',
                ),
                childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final offer in rows(bid['offers']))
                    Text(
                      '${qty(lines[offer['lineId']]?['quantity'] as num?)} ${lines[offer['lineId']]?['unit']} ${lines[offer['lineId']]?['name']}: ${brl(offer['unitPriceInCents'] as int)}${(offer['firstUnitPriceInCents'] as int) > (offer['unitPriceInCents'] as int) ? ' (era ${brl(offer['firstUnitPriceInCents'] as int)})' : ''}${rows(bid['documentChecks']).where((c) => c['lineId'] == offer['lineId']).map((c) => '\n${_checks[c['verdict']]}').join()}',
                    ),
                  if ((bid['terms'] as Json?)?['notes'] != null) Text('“${(bid['terms'] as Json)['notes']}”'),
                  if (bid['orderText'] != null) Padding(padding: const EdgeInsets.only(top: 8), child: SelectableText('${bid['orderText']}')),
                  Wrap(
                    spacing: 4,
                    children: [
                      if (bid['documentName'] != null)
                        TextButton(
                          onPressed: () => shareFile(
                            context,
                            panel,
                            '${panel.base}/quotation-bids/${bid['id']}/document',
                            '${bid['documentName']}',
                            'application/octet-stream',
                          ),
                          child: const Text('Documento'),
                        ),
                      if (open) TextButton(onPressed: () => copy(context, '${bid['link']}'), child: const Text('Copiar link')),
                      if (open && bid['phone'] != null)
                        TextButton(onPressed: () => openWhatsApp('${bid['phone']}', '${bid['inviteText']}'), child: const Text('WhatsApp')),
                      if (open && bid['status'] == 'Final')
                        TextButton(
                          onPressed: () => _post(context, '${panel.base}/quotation-bids/${bid['id']}/reopen', null, reload),
                          child: const Text('Mais uma rodada'),
                        ),
                      if (open && rows(bid['offers']).isNotEmpty && bid['status'] != 'Declined')
                        TextButton(
                          onPressed: () => _buy(context, bid['id'] as String, 'só com ${bid['supplierName']}', reload),
                          child: const Text('Comprar tudo deste'),
                        ),
                      if (bid['status'] == 'Won' && bid['phone'] != null && bid['orderText'] != null)
                        TextButton(onPressed: () => openWhatsApp('${bid['phone']}', '${bid['orderText']}'), child: const Text('Enviar pedido')),
                    ],
                  ),
                ],
              ),
            ),
          if (open)
            TextButton(
              onPressed: () async {
                if (!await confirm(context, 'Cancelar esta cotação?', yes: 'Cancelar cotação') || !context.mounted) return;
                if (await attempt(context, () => panel.api.post('$_base/cancel'))) await reload();
              },
              child: const Text('Cancelar cotação'),
            ),
        ],
      );
    },
  );
}
