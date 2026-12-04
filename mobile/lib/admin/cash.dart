import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/widgets.dart';
import 'kit.dart';

const posMethods = {'Cash': 'Dinheiro', 'CardOnDelivery': 'Cartão', 'Pix': 'Pix'};
const _moves = {'Supply': 'Suprimento', 'Withdrawal': 'Sangria', 'Sale': 'Venda', 'SaleReversal': 'Estorno'};
const _notes = [20000, 10000, 5000, 2000, 1000, 500, 200, 100, 50, 25, 10, 5];

/// Counting the drawer the way the operator does it: tap each note or coin, or just type the total.
class CashCounter extends StatefulWidget {
  const CashCounter({super.key, required this.onChanged});

  final ValueChanged<int> onChanged;

  @override
  State<CashCounter> createState() => _CashCounterState();
}

class _CashCounterState extends State<CashCounter> {
  bool _typing = false;
  final _counts = <int, int>{};
  String _typed = '';

  int get _total => _typing ? toCents(_typed) : _counts.entries.fold(0, (sum, e) => sum + e.key * e.value);

  void _bump(int cents, int delta) {
    setState(() => _counts[cents] = ((_counts[cents] ?? 0) + delta).clamp(0, 999));
    widget.onChanged(_total);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Center(child: Text(brl(_total), style: Theme.of(context).textTheme.headlineMedium)),
      SegmentedButton<bool>(
        segments: const [
          ButtonSegment(value: false, label: Text('Contar cédulas')),
          ButtonSegment(value: true, label: Text('Digitar valor')),
        ],
        selected: {_typing},
        onSelectionChanged: (choice) {
          setState(() {
            _typing = choice.first;
            _counts.clear();
            _typed = '';
          });
          widget.onChanged(0);
        },
      ),
      const SizedBox(height: 8),
      if (_typing)
        TextField(
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Valor', prefixText: 'R\$ '),
          onChanged: (v) {
            setState(() => _typed = v);
            widget.onChanged(_total);
          },
        )
      else
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            for (final cents in _notes)
              InputChip(
                label: Text('${brl(cents)}${(_counts[cents] ?? 0) > 0 ? '  ${_counts[cents]}×' : ''}'),
                selected: (_counts[cents] ?? 0) > 0,
                onPressed: () => _bump(cents, 1),
                onDeleted: (_counts[cents] ?? 0) > 0 ? () => _bump(cents, -1) : null,
                deleteIcon: const Icon(Icons.remove_circle_outline),
                deleteButtonTooltipMessage: 'Tirar uma',
              ),
          ],
        ),
    ],
  );
}

class OpenCashView extends StatefulWidget {
  const OpenCashView(this.panel, this.opened, {super.key});

  final Panel panel;
  final Future<void> Function() opened;

  @override
  State<OpenCashView> createState() => _OpenCashViewState();
}

class _OpenCashViewState extends State<OpenCashView> {
  int _cents = 0;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      Text('Quanto tem de troco na gaveta?', style: Theme.of(context).textTheme.titleLarge, textAlign: TextAlign.center),
      const SizedBox(height: 12),
      CashCounter(onChanged: (v) => _cents = v),
      const SizedBox(height: 16),
      FilledButton(
        onPressed: () async {
          if (await attempt(context, () => widget.panel.api.post('${widget.panel.base}/pdv/open', {'openingAmountInCents': _cents}))) await widget.opened();
        },
        child: const Text('Abrir caixa'),
      ),
    ],
  );
}

/// The open drawer: totals, withdrawals, supplies, closing and what moved.
class CashPage extends StatelessWidget {
  const CashPage(this.panel, {super.key});

  final Panel panel;

  Future<void> _move(BuildContext context, Json session, String kind, Future<void> Function() reload) async {
    if (await openPage<bool>(context, _CashForm(panel, session, kind)) == true) await reload();
  }

  Future<void> _cancelSale(BuildContext context, String orderId, Future<void> Function() reload) async {
    final reason = await askText(context, title: 'Cancelar esta venda?', label: 'Motivo', confirm: 'Cancelar venda');
    if (reason == null || !context.mounted) return;
    if (await attempt(context, () => panel.api.post('${panel.base}/pdv/sales/$orderId/cancel', {'reason': reason}))) await reload();
  }

  @override
  Widget build(BuildContext context) => DataPage<Json>(
    title: 'Caixa',
    load: () async => await panel.api.get('${panel.base}/pdv') as Json,
    tabs: [
      (
        'Aberto',
        (context, data, reload) {
          final session = data['current'] as Json?;
          if (session == null) return OpenCashView(panel, reload);
          final movements = rows(session['movements']);
          final reversed = {
            for (final m in movements)
              if (m['type'] == 'SaleReversal') m['orderId'],
          };
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Numbers([
                ('Esperado na gaveta', brl(session['expectedCashInCents'] as int)),
                ('Fundo de troco', brl(session['openingAmountInCents'] as int)),
                for (final t in rows(session['totals'])) ('${posMethods[t['method']] ?? t['method']} · ${t['sales']}', brl(t['amountInCents'] as int)),
                ('Suprimentos', brl(session['suppliesInCents'] as int)),
                ('Sangrias', brl(session['withdrawalsInCents'] as int)),
              ]),
              const SizedBox(height: 12),
              FilledButton(onPressed: () => _move(context, session, 'close', reload), child: const Text('Fechar caixa')),
              Row(
                children: [
                  Expanded(
                    child: TextButton(onPressed: () => _move(context, session, 'supply', reload), child: const Text('Suprimento')),
                  ),
                  Expanded(
                    child: TextButton(onPressed: () => _move(context, session, 'withdraw', reload), child: const Text('Sangria')),
                  ),
                ],
              ),
              const Heading('Movimentações'),
              if (movements.isEmpty) const Text('Nenhuma movimentação ainda.'),
              for (final m in movements)
                ListTile(
                  dense: true,
                  title: Text('${_moves[m['type']]} · ${m['reason']}'),
                  subtitle: Text(
                    '${hourMinute(m['createdAt'] as String)} · ${posMethods[m['method']] ?? m['method']} · ${'${m['operatorName']}'.split('@').first}',
                  ),
                  trailing: Text(brl(m['amountInCents'] as int)),
                  onTap: panel.canManage && m['type'] == 'Sale' && m['orderId'] != null && !reversed.contains(m['orderId'])
                      ? () => _cancelSale(context, m['orderId'] as String, reload)
                      : null,
                ),
            ],
          );
        },
      ),
      (
        'Fechamentos',
        (context, data, reload) => Records(
          items: rows(data['history']),
          empty: 'Nenhum caixa fechado ainda.',
          tile: (s) => ListTile(
            title: Text('${hourMinute(s['openedAt'] as String)} → ${hourMinute(s['closedAt'] as String?)}'),
            subtitle: Text(
              'esperado ${brl(s['expectedCashInCents'] as int)} · contado ${brl(s['countedCashInCents'] as int? ?? 0)}${s['closingNotes'] == null ? '' : '\n${s['closingNotes']}'}',
            ),
            trailing: Text((s['differenceInCents'] as int? ?? 0) == 0 ? 'OK' : brl(s['differenceInCents'] as int)),
          ),
        ),
      ),
    ],
    builder: null,
  );
}

class _CashForm extends StatefulWidget {
  const _CashForm(this.panel, this.session, this.kind);

  final Panel panel;
  final Json session;
  final String kind;

  @override
  State<_CashForm> createState() => _CashFormState();
}

class _CashFormState extends State<_CashForm> {
  int _cents = 0;
  String _text = '';
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final closing = widget.kind == 'close';
    final difference = _cents - (widget.session['expectedCashInCents'] as int);
    final title = closing ? 'Fechar caixa' : (widget.kind == 'supply' ? 'Suprimento' : 'Sangria');
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(closing ? 'Dinheiro contado na gaveta' : 'Valor'),
          CashCounter(onChanged: (v) => setState(() => _cents = v)),
          if (closing)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                difference == 0 ? 'Confere com o esperado.' : (difference > 0 ? 'Sobra de ${brl(difference)}' : 'Falta de ${brl(-difference)}'),
                textAlign: TextAlign.center,
              ),
            ),
          const SizedBox(height: 8),
          TextField(
            maxLength: closing ? 300 : 120,
            decoration: InputDecoration(labelText: closing ? (difference == 0 ? 'Observação (opcional)' : 'Explique a diferença *') : 'Motivo *'),
            onChanged: (v) => _text = v,
          ),
          FilledButton(
            onPressed: _busy
                ? null
                : () async {
                    final note = _text.trim();
                    if (!closing && (_cents == 0 || note.isEmpty)) return toast(context, 'Informe o valor e o motivo.');
                    if (closing && difference != 0 && note.isEmpty) return toast(context, 'Explique a diferença.');
                    setState(() => _busy = true);
                    final saved = await attempt(
                      context,
                      () => widget.panel.api.post(
                        '${widget.panel.base}/pdv/${widget.kind}',
                        closing ? {'countedCashInCents': _cents, 'notes': note.isEmpty ? null : note} : {'amountInCents': _cents, 'reason': note},
                      ),
                    );
                    if (!context.mounted) return;
                    setState(() => _busy = false);
                    if (saved) Navigator.pop(context, true);
                  },
            child: Text(title),
          ),
        ],
      ),
    );
  }
}
