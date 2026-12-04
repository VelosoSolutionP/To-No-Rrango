import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/widgets.dart';
import 'kit.dart';

const _movements = {'Purchase': 'Entrada', 'SaleDeduction': 'Baixa por pedido', 'SaleReversal': 'Estorno de pedido', 'Adjustment': 'Ajuste', 'Loss': 'Perda'};

/// What a stock action changes: a count records only the difference, a loss always takes out.
double stockChange(String kind, double typed, double onHand) => switch (kind) {
  'count' => typed - onHand,
  'Loss' => -typed.abs(),
  'entry' => typed.abs(),
  _ => typed,
};

typedef _Stock = ({List<Json> items, List<Json> movements});

class InventoryPage extends StatelessWidget {
  const InventoryPage(this.panel, {super.key});

  final Panel panel;

  Future<void> _newInput(BuildContext context, Future<void> Function() reload) async {
    final saved = await showForm(context, 'Novo insumo', const [
      Field('name', 'Nome', required: true),
      Field('unit', 'Unidade (un, kg, L, g)', required: true),
      Field('minimum', 'Estoque mínimo', kind: Kind.decimal, help: 'Avisa quando chegar nesse saldo.'),
    ], (v) => panel.api.post('${panel.base}/stock-items', {'name': v.text('name'), 'unit': v.text('unit'), 'minimumQuantity': v.decimal('minimum')}));
    if (saved) await reload();
  }

  Future<void> _adjust(BuildContext context, Json item, String kind, String title, Future<void> Function() reload) async {
    final saved = await showForm(
      context,
      title,
      [
        Field(
          'quantity',
          kind == 'count' ? 'Quantidade contada (${item['unit']})' : 'Quantidade (${item['unit']})',
          kind: Kind.decimal,
          required: true,
          help: kind == 'Adjustment' ? 'Use o sinal de menos para reduzir.' : null,
        ),
        const Field('notes', 'Observação'),
      ],
      (v) async {
        final change = stockChange(kind, v.decimal('quantity'), (item['quantityOnHand'] as num).toDouble());
        if (change == 0) return;
        await panel.api.post('/api/admin/stock-items/${item['id']}/adjustments', {
          'type': kind == 'Loss' ? 'Loss' : 'Adjustment',
          'quantity': change,
          'notes': v.text('notes') ?? (kind == 'count' ? 'Contagem: ${v.text('quantity')} ${item['unit']}' : (kind == 'entry' ? 'Entrada avulsa' : null)),
        });
      },
      save: 'Registrar',
      header: ListTile(title: Text('${item['name']}'), subtitle: Text('Saldo atual: ${qty(item['quantityOnHand'] as num)} ${item['unit']}')),
    );
    if (saved) await reload();
  }

  Widget _position(BuildContext context, _Stock data, Future<void> Function() reload) {
    final active = data.items.where((item) => item['isActive'] == true).toList()
      ..sort((a, b) => (a['quantityOnHand'] as num).compareTo(0) < 0 ? -1 : (a['isLow'] == true ? -1 : '${a['name']}'.compareTo('${b['name']}')));
    final value = active.fold<double>(
      0,
      (total, item) => total + (item['quantityOnHand'] as num).clamp(0, double.infinity) * (item['averageCostInCents'] as num),
    );
    return Records(
      items: active,
      empty: 'Cadastre os insumos para controlar o estoque. A baixa acontece sozinha quando o pedido é confirmado.',
      search: (item) => '${item['name']}',
      filters: {'Repor': (item) => item['isLow'] == true, 'Negativo': (item) => (item['quantityOnHand'] as num) < 0},
      onRefresh: reload,
      header: [
        Numbers([('Insumos', '${active.length}'), ('Para repor', '${active.where((i) => i['isLow'] == true).length}'), ('Valor em estoque', brl(value))]),
      ],
      tile: (item) {
        final negative = (item['quantityOnHand'] as num) < 0;
        return Card(
          child: ListTile(
            title: Text('${item['name']}'),
            subtitle: Text(
              'Mínimo ${qty(item['minimumQuantity'] as num)} ${item['unit']}${(item['averageCostInCents'] as num) > 0 ? ' · custo ${brl(item['averageCostInCents'] as num)}' : ''}',
            ),
            trailing: Text(
              '${qty(item['quantityOnHand'] as num)} ${item['unit']}',
              style: TextStyle(fontWeight: FontWeight.w600, color: negative || item['isLow'] == true ? Theme.of(context).colorScheme.error : null),
            ),
            onTap: () => chooseAction(context, '${item['name']}', [
              (Icons.add_box_outlined, 'Entrada avulsa', () => _adjust(context, item, 'entry', 'Entrada avulsa', reload)),
              (Icons.fact_check_outlined, 'Contagem de inventário', () => _adjust(context, item, 'count', 'Contagem de inventário', reload)),
              (Icons.tune, 'Ajuste', () => _adjust(context, item, 'Adjustment', 'Ajuste', reload)),
              (Icons.delete_outline, 'Perda', () => _adjust(context, item, 'Loss', 'Perda', reload)),
            ]),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => DataPage<_Stock>(
    title: 'Estoque',
    load: () async => (items: await panel.list('${panel.base}/stock-items'), movements: await panel.list('${panel.base}/stock-movements')),
    builder: null,
    fab: (context, data, reload) => FloatingActionButton.extended(
      onPressed: () => chooseAction(context, 'Estoque', [
        (
          Icons.local_shipping_outlined,
          'Entrada de mercadoria (compra)',
          () async {
            await openPage<void>(context, PurchasePage(panel, data.items.where((i) => i['isActive'] == true).toList()));
            await reload();
          },
        ),
        (Icons.add, 'Novo insumo', () => _newInput(context, reload)),
      ]),
      icon: const Icon(Icons.add),
      label: const Text('Lançar'),
    ),
    tabs: [
      ('Posição', _position),
      (
        'Movimentações',
        (context, data, reload) {
          final names = {for (final item in data.items) item['id']: item};
          return Records(
            items: data.movements,
            empty: 'Nenhuma movimentação ainda.',
            search: (m) => '${names[m['stockItemId']]?['name']} ${m['notes'] ?? ''}',
            onRefresh: reload,
            tile: (m) => ListTile(
              title: Text('${names[m['stockItemId']]?['name'] ?? '—'}'),
              subtitle: Text('${_movements[m['type']]} · ${hourMinute(m['createdAt'] as String)}${m['notes'] == null ? '' : '\n${m['notes']}'}'),
              trailing: Text('${qty(m['quantity'] as num)} ${names[m['stockItemId']]?['unit'] ?? ''}'),
            ),
          );
        },
      ),
    ],
  );
}

class _Line {
  _Line({this.stockItemId, this.description = '', this.quantity = '', this.cost = '', this.invoiceUnit});

  String? stockItemId;
  final String description;
  String quantity;
  String cost;
  final String? invoiceUnit;
}

/// Goods coming in: typed by hand or read from the supplier's NF-e XML.
class PurchasePage extends StatefulWidget {
  const PurchasePage(this.panel, this.items, {super.key, this.xml});

  /// A note already downloaded, to open filled in.
  final String? xml;

  final Panel panel;
  final List<Json> items;

  @override
  State<PurchasePage> createState() => _PurchasePageState();
}

class _PurchasePageState extends State<PurchasePage> {
  List<_Line> _lines = [_Line()];
  List<Json> _suppliers = [];
  Json? _preview;
  String? _xml;
  String? _supplierId;
  String _invoice = '';
  String _issuedOn = isoDay();
  String _dueOn = '';
  int _version = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    widget.panel
        .list('${widget.panel.base}/suppliers')
        .then((list) {
          if (mounted) setState(() => _suppliers = list);
        })
        .catchError((Object _) {});
    final xml = widget.xml;
    if (xml != null) WidgetsBinding.instance.addPostFrameCallback((_) => attempt(context, () => _read(xml)));
  }

  Future<void> _import() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'XML', extensions: ['xml'], mimeTypes: ['text/xml', 'application/xml']),
      ],
    );
    if (file == null || !mounted) return;
    await attempt(context, () async => _read(utf8.decode(await file.readAsBytes())));
  }

  Future<void> _read(String xml) async {
    final preview = await widget.panel.api.post('${widget.panel.base}/nfe/preview', {'xml': xml}) as Json;
    if (!mounted) return;
    setState(() {
      _xml = xml;
      _preview = preview;
      _supplierId = preview['supplierId'] as String?;
      _invoice = '${preview['number']}';
      _issuedOn = '${preview['issuedOn']}'.substring(0, 10);
      _lines = [
        for (final item in rows(preview['items']))
          _Line(
            stockItemId: item['suggestedStockItemId'] as String?,
            description: '${item['description']}',
            quantity: qty(item['quantity'] as num),
            cost: (item['unitPrice'] as num).toStringAsFixed(2).replaceAll('.', ','),
            invoiceUnit: item['unit'] as String?,
          ),
      ];
      _version++;
    });
  }

  Future<void> _save() async {
    if (_lines.isEmpty || _lines.any((l) => l.stockItemId == null || toDecimal(l.quantity) <= 0)) {
      toast(context, 'Ligue cada linha a um insumo e informe a quantidade.');
      return;
    }
    setState(() => _busy = true);
    final preview = _preview;
    final saved = await attempt(
      context,
      () => widget.panel.api.post('${widget.panel.base}/purchases', {
        'supplierId': _supplierId,
        'newSupplier': preview != null && _supplierId == null
            ? {'name': preview['supplierName'], 'tradeName': preview['supplierTradeName'], 'document': preview['supplierCnpj']}
            : null,
        'invoiceNumber': _invoice.trim().isEmpty ? null : _invoice.trim(),
        'accessKey': preview?['accessKey'],
        'nfeXml': preview == null ? null : _xml,
        'issuedOn': _issuedOn,
        'dueOn': _dueOn.isEmpty ? null : _dueOn,
        'notes': null,
        'lines': [
          for (final line in _lines)
            {
              'stockItemId': line.stockItemId,
              'description': line.description.isEmpty ? widget.items.firstWhere((i) => i['id'] == line.stockItemId)['name'] : line.description,
              'quantity': toDecimal(line.quantity),
              'unitCostInCents': toCents(line.cost),
            },
        ],
      }),
      'Entrada lançada no estoque e no contas a pagar.',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (saved) Navigator.pop(context, true);
  }

  Widget _date(String label, String value, ValueChanged<String> set) => InkWell(
    onTap: () async {
      final picked = await showDatePicker(
        context: context,
        initialDate: DateTime.tryParse(value) ?? DateTime.now(),
        firstDate: DateTime(2020),
        lastDate: DateTime(2100),
      );
      if (picked != null) setState(() => set(isoDay(picked)));
    },
    child: InputDecorator(
      decoration: InputDecoration(labelText: label),
      child: Text(value.isEmpty ? 'Escolher' : brDay(value)),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    final imported = preview?['alreadyImported'] == true;
    return Scaffold(
      appBar: AppBar(title: const Text('Entrada de mercadoria')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          key: ValueKey(_version),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.panel.has('fiscal'))
              OutlinedButton.icon(onPressed: _import, icon: const Icon(Icons.upload_file), label: const Text('Importar XML da NF-e')),
            if (preview != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'NF ${preview['number']} · ${preview['supplierTradeName'] ?? preview['supplierName']}. Confira os insumos e a quantidade na sua unidade.',
                ),
              ),
            if (imported) Text('Esta nota já foi lançada.', style: TextStyle(color: Theme.of(context).colorScheme.error)),
            if (preview?['isInterstate'] == true) const Text('Compra de outro estado: confira com o contador o DIFAL e o crédito de ICMS.'),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _suppliers.any((s) => s['id'] == _supplierId) ? _supplierId : null,
              isExpanded: true,
              decoration: InputDecoration(labelText: 'Fornecedor', hintText: preview != null ? 'Cadastrar o da nota' : 'Sem fornecedor'),
              items: [for (final s in _suppliers) DropdownMenuItem(value: s['id'] as String, child: Text('${s['tradeName'] ?? s['name']}'))],
              onChanged: (value) => _supplierId = value,
            ),
            const SizedBox(height: 12),
            TextFormField(
              initialValue: _invoice,
              decoration: const InputDecoration(labelText: 'Nº da nota'),
              onChanged: (v) => _invoice = v,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: _date('Emissão', _issuedOn, (v) => _issuedOn = v)),
                const SizedBox(width: 12),
                Expanded(child: _date('Vencimento', _dueOn, (v) => _dueOn = v)),
              ],
            ),
            for (final line in _lines)
              Card(
                key: ObjectKey(line),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      DropdownButtonFormField<String>(
                        initialValue: line.stockItemId,
                        isExpanded: true,
                        decoration: InputDecoration(labelText: line.description.isEmpty ? 'Insumo' : 'Vincular: ${line.description}'),
                        items: [for (final i in widget.items) DropdownMenuItem(value: i['id'] as String, child: Text('${i['name']} (${i['unit']})'))],
                        onChanged: (value) => line.stockItemId = value,
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              initialValue: line.quantity,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(labelText: line.invoiceUnit == null ? 'Quantidade' : 'Qtd (${line.invoiceUnit})'),
                              onChanged: (v) => line.quantity = v,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextFormField(
                              initialValue: line.cost,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: 'Custo unitário', prefixText: 'R\$ '),
                              onChanged: (v) => line.cost = v,
                            ),
                          ),
                          IconButton(tooltip: 'Remover', icon: const Icon(Icons.close), onPressed: () => setState(() => _lines.remove(line))),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            TextButton.icon(onPressed: () => setState(() => _lines.add(_Line())), icon: const Icon(Icons.add), label: const Text('Adicionar linha')),
            FilledButton(onPressed: _busy || imported ? null : _save, child: const Text('Lançar entrada')),
          ],
        ),
      ),
    );
  }
}
