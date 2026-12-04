import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/widgets.dart';
import '../customer/cart.dart';
import '../customer/item_sheet.dart';
import 'cash.dart';
import 'kit.dart';

enum SaleMode { counter, delivery, table }

/// Active products of the active categories.
List<Json> sellable(Json menu) => [
  for (final category in rows(menu['categories']))
    if (category['isActive'] == true)
      for (final item in rows(category['items']))
        if (item['isActive'] == true) item,
];

Future<CartLine?> pickItem(BuildContext context, Json item) async {
  if (rows(item['optionGroups']).isEmpty) return CartLine(item: item, options: []);
  return showModalBottomSheet<CartLine>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => ItemSheet(item: item),
  );
}

/// Same product with the same options and note adds up in one line.
void addLine(List<CartLine> lines, CartLine line) {
  String key(CartLine l) => '${l.item['id']}:${(l.options.map((o) => '${o['id']}').toList()..sort()).join(',')}:${l.notes}';
  final same = lines.where((l) => key(l) == key(line)).firstOrNull;
  if (same == null) {
    lines.add(line);
  } else {
    same.quantity = (same.quantity + line.quantity).clamp(1, 99);
  }
}

class SalePage extends StatefulWidget {
  const SalePage({super.key, required this.panel, required this.menu, required this.mode, this.table});

  final Panel panel;
  final Json menu;
  final SaleMode mode;
  final String? table;

  @override
  State<SalePage> createState() => _SalePageState();
}

class _SalePageState extends State<SalePage> {
  final _lines = <CartLine>[];
  String? _category;
  String _query = '';

  String get _title => switch (widget.mode) {
    SaleMode.counter => 'Venda no balcão',
    SaleMode.delivery => 'Delivery',
    SaleMode.table => 'Comanda · Mesa ${widget.table}',
  };

  Future<void> _add(Json item) async {
    final line = await pickItem(context, item);
    if (line != null && mounted) setState(() => addLine(_lines, line));
  }

  /// A barcode reader types the code and presses Enter.
  void _enter(List<Json> shown) {
    final code = _query.trim();
    final exact = sellable(widget.menu)
        .where((p) => p['isAvailable'] == true && (p['barcode'] == code || '${p['sku']}'.toLowerCase() == code.toLowerCase()))
        .firstOrNull;
    final target = exact ?? (shown.length == 1 ? shown.first : null);
    if (target != null) _add(target);
  }

  @override
  Widget build(BuildContext context) {
    final categories = rows(widget.menu['categories']).where((c) => c['isActive'] == true).toList();
    final query = plain(_query.trim());
    final shown = sellable(widget.menu)
        .where(
          (p) =>
              (_category == null || p['categoryId'] == _category) &&
              (query.isEmpty || plain('${p['name']} ${p['sku'] ?? ''} ${p['barcode'] ?? ''}').contains(query)),
        )
        .toList();
    final count = _lines.fold(0, (sum, l) => sum + l.quantity);
    return Scaffold(
      appBar: AppBar(title: Text(_title)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              decoration: const InputDecoration(labelText: 'Nome ou código de barras', prefixIcon: Icon(Icons.search)),
              onChanged: (v) => setState(() => _query = v),
              onSubmitted: (_) => _enter(shown),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                for (final (id, name) in [(null, 'Tudo'), for (final c in categories) (c['id'] as String, '${c['name']}')])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(label: Text(name), selected: _category == id, onSelected: (_) => setState(() => _category = id)),
                  ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: shown.length,
              itemBuilder: (context, i) {
                final p = shown[i];
                final inCart = _lines.where((l) => l.item['id'] == p['id']).fold(0, (sum, l) => sum + l.quantity);
                return Card(
                  child: ListTile(
                    enabled: p['isAvailable'] == true,
                    leading: CircleAvatar(
                      foregroundImage: p['imageUrl'] == null ? null : NetworkImage(p['imageUrl'] as String),
                      child: const Icon(Icons.fastfood_outlined),
                    ),
                    title: Text('${p['name']}'),
                    subtitle: Text('${brl(p['priceInCents'] as int)}${p['isAvailable'] == true ? '' : ' · esgotado'}'),
                    trailing: inCart > 0 ? Badge(label: Text('$inCart'), child: const Icon(Icons.add_circle)) : const Icon(Icons.add_circle_outline),
                    onTap: () => _add(p),
                  ),
                );
              },
            ),
          ),
        ],
      ),
      bottomNavigationBar: _lines.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: FilledButton(
                  onPressed: () async {
                    final done = await openPage<bool>(context, _FinishPage(widget.panel, widget.menu, widget.mode, widget.table, _lines));
                    if (!context.mounted) return;
                    if (done == true) {
                      if (widget.mode == SaleMode.table) {
                        Navigator.pop(context);
                      } else {
                        setState(_lines.clear);
                      }
                    } else {
                      setState(() {});
                    }
                  },
                  child: Text('Ver pedido ($count) · ${brl(subtotalOf(_lines))}'),
                ),
              ),
            ),
    );
  }
}

class _FinishPage extends StatefulWidget {
  const _FinishPage(this.panel, this.menu, this.mode, this.table, this.lines);

  final Panel panel;
  final Json menu;
  final SaleMode mode;
  final String? table;
  final List<CartLine> lines;

  @override
  State<_FinishPage> createState() => _FinishPageState();
}

class _FinishPageState extends State<_FinishPage> {
  final _form = <String, String>{};
  final _phone = TextEditingController();
  String _method = 'Cash';
  bool _machine = false;
  bool _busy = false;
  Json? _online;
  List<Json> _customers = [];
  final _key = newKey();

  Json get _store => widget.menu['establishment'] as Json;

  @override
  void initState() {
    super.initState();
    _form.addAll({'city': '${_store['city'] ?? ''}', 'state': '${_store['state'] ?? ''}', 'postalCode': '${_store['postalCode'] ?? ''}'});
    widget.panel.api
        .get('/api/public/establishments/${_store['slug']}/checkout-options')
        .then((v) {
          if (mounted) setState(() => _online = v as Json);
        })
        .catchError((Object _) {});
    if (widget.mode != SaleMode.table) {
      widget.panel
          .list('${widget.panel.base}/customers')
          .then((v) {
            if (mounted) setState(() => _customers = v);
          })
          .catchError((Object _) {});
    }
  }

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  String? _value(String key) {
    final v = _form[key]?.trim() ?? '';
    return v.isEmpty ? null : v;
  }

  int get _subtotal => subtotalOf(widget.lines);
  int get _discount => toCents(_form['discount']).clamp(0, _subtotal);
  int get _total => _subtotal - _discount;

  bool get _mercadoPago => switch (_method) {
    'Pix' => _online?['pixOnline'] == true || _online?['checkoutLink'] == true,
    'CardOnDelivery' => _online?['checkoutLink'] == true || _online?['cardOnline'] == true,
    _ => false,
  };

  bool get _chargesOnline => _mercadoPago && !_machine;

  Future<void> _send() async {
    final delivery = widget.mode == SaleMode.delivery;
    if (delivery && ['name', 'street', 'number', 'district', 'city', 'state', 'postalCode'].any((k) => _value(k) == null)) {
      return toast(context, 'Preencha o cliente e o endereço.');
    }
    if (delivery && _phone.text.trim().isEmpty) return toast(context, 'Informe o telefone.');
    if (_discount > 0 && _value('reason') == null) return toast(context, 'Informe o motivo do desconto.');
    final received = toCents(_form['received']);
    if (widget.mode != SaleMode.table && _method == 'Cash' && received > 0 && received < _total) return toast(context, 'Faltam ${brl(_total - received)}.');
    setState(() => _busy = true);
    final items = [for (final line in widget.lines) line.toRequest()];
    Json? order;
    final saved = await attempt(context, () async {
      if (widget.mode == SaleMode.table) {
        await widget.panel.api.post('${widget.panel.base}/tables/${Uri.encodeComponent(widget.table!)}/orders', {
          'notes': _value('notes'),
          'items': items,
          'idempotencyKey': _key,
        });
        return;
      }
      final result = await widget.panel.api.post('${widget.panel.base}/pdv/sales', {
        'customerName': _value('name'),
        'customerPhone': _phone.text.trim().isEmpty ? null : _phone.text.trim(),
        'fulfillmentType': delivery ? 'Delivery' : (_value('table') != null ? 'DineIn' : 'Pickup'),
        'paymentMethod': _method,
        'tableLabel': _value('table'),
        'notes': _value('notes'),
        'discountInCents': _discount,
        'discountReason': _discount > 0 ? _value('reason') : null,
        'deliveryAddress': delivery
            ? {
                for (final k in ['street', 'number', 'complement', 'district', 'city', 'state', 'postalCode', 'reference']) k: _value(k),
              }
            : null,
        'items': items,
        'idempotencyKey': _key,
        'chargeOnline': _chargesOnline,
      }) as Json;
      order = result['order'] as Json;
    }, widget.mode == SaleMode.table ? 'Comanda enviada para a cozinha.' : null);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!saved) return;
    if (order != null) {
      if (order!['paymentStatus'] == 'Pending') {
        order = await openPage<Json>(context, ChargePage(widget.panel, order!));
      }
      if (order != null && mounted) await openPage<void>(context, ReceiptPage(widget.panel, '${_store['name']}', order!));
    }
    if (mounted) Navigator.pop(context, true);
  }

  Widget _text(String key, String label, {TextInputType? type, String? prefix, int? max}) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: TextFormField(
      initialValue: _form[key],
      keyboardType: type,
      maxLength: max,
      decoration: InputDecoration(labelText: label, prefixText: prefix, counterText: ''),
      onChanged: (v) => setState(() => _form[key] = v),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final table = widget.mode == SaleMode.table;
    final delivery = widget.mode == SaleMode.delivery;
    final received = toCents(_form['received']);
    const number = TextInputType.numberWithOptions(decimal: true);
    return Scaffold(
      appBar: AppBar(title: const Text('Conferir pedido')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final line in widget.lines)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${line.item['name']}'),
                subtitle: Text([...line.options.map((o) => o['name']), if (line.notes.isNotEmpty) line.notes, brl(line.total)].join(' · ')),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Menos um',
                      icon: const Icon(Icons.remove_circle_outline),
                      onPressed: () {
                        setState(() => line.quantity > 1 ? line.quantity-- : widget.lines.remove(line));
                        if (widget.lines.isEmpty) Navigator.pop(context, false);
                      },
                    ),
                    Text('${line.quantity}'),
                    IconButton(
                      tooltip: 'Mais um',
                      icon: const Icon(Icons.add_circle_outline),
                      onPressed: () => setState(() => line.quantity = (line.quantity + 1).clamp(1, 99)),
                    ),
                  ],
                ),
              ),
            const Divider(),
            if (!table) ...[
              if (_customers.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: DropdownButtonFormField<Json>(
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Cliente cadastrado (opcional)'),
                    items: [
                      for (final c in _customers.where((c) => c['isActive'] != false).take(300))
                        DropdownMenuItem(value: c, child: Text('${c['name']} · ${c['phone']}')),
                    ],
                    onChanged: (c) => setState(() {
                      _form['name'] = '${c?['name'] ?? ''}';
                      _phone.text = '${c?['phone'] ?? ''}';
                    }),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: TextFormField(
                  key: ValueKey('name${_phone.text}'),
                  initialValue: _form['name'],
                  decoration: InputDecoration(labelText: delivery ? 'Cliente *' : 'Cliente (opcional)'),
                  onChanged: (v) => _form['name'] = v,
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: TextField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  decoration: InputDecoration(labelText: delivery ? 'Telefone *' : 'Telefone (opcional)'),
                ),
              ),
            ],
            if (widget.mode == SaleMode.counter) _text('table', 'Mesa (opcional)', max: 20),
            if (delivery) ...[
              _text('street', 'Rua *'),
              _text('number', 'Número *'),
              _text('district', 'Bairro *'),
              _text('complement', 'Complemento'),
              _text('reference', 'Referência'),
              _text('city', 'Cidade *'),
              _text('state', 'UF *', max: 2),
              _text('postalCode', 'CEP *', type: TextInputType.number),
            ],
            _text('notes', table ? 'Observação para a cozinha' : 'Observação'),
            if (!table && widget.panel.canManage) ...[
              _text('discount', 'Desconto', type: number, prefix: 'R\$ '),
              if (_discount > 0) _text('reason', 'Motivo do desconto *'),
            ],
            if (!table) ...[
              SegmentedButton<String>(
                segments: [for (final m in posMethods.entries) ButtonSegment(value: m.key, label: Text(m.value))],
                selected: {_method},
                onSelectionChanged: (v) => setState(() => _method = v.first),
              ),
              if (_method != 'Cash')
                _mercadoPago
                    ? SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Receber na maquininha'),
                        subtitle: const Text('Desligado: cobra pelo Mercado Pago'),
                        value: _machine,
                        onChanged: (v) => setState(() => _machine = v),
                      )
                    : const Padding(padding: EdgeInsets.all(8), child: Text('Mercado Pago não configurado: recebido na maquininha.')),
              const SizedBox(height: 10),
              if (_method == 'Cash') ...[
                _text('received', 'Valor recebido (para o troco)', type: number, prefix: 'R\$ '),
                if (received >= _total && received > 0) Text('Troco ${brl(received - _total)}', style: Theme.of(context).textTheme.titleLarge),
              ],
            ],
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text('Total ${brl(table ? _subtotal : _total)}', style: Theme.of(context).textTheme.headlineSmall, textAlign: TextAlign.end),
            ),
            FilledButton(
              onPressed: _busy ? null : _send,
              child: Text(_busy ? 'Registrando…' : (table ? 'Enviar para a cozinha' : (_chargesOnline ? 'Cobrar no Mercado Pago' : 'Receber ${brl(_total)}'))),
            ),
          ],
        ),
      ),
    );
  }
}

/// Waits for Mercado Pago at the counter: Pix QR on screen or the card page. Returns the paid order.
class ChargePage extends StatefulWidget {
  const ChargePage(this.panel, this.order, {super.key});

  final Panel panel;
  final Json order;

  @override
  State<ChargePage> createState() => _ChargePageState();
}

class _ChargePageState extends State<ChargePage> {
  Json? _pix;
  String? _link;
  String? _error;
  Timer? _timer;
  bool _done = false;

  String get _code => widget.order['code'] as String;
  bool get _isPix => widget.order['paymentMethod'] == 'Pix';

  @override
  void initState() {
    super.initState();
    _create();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => _check());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _create() async {
    setState(() => _error = null);
    try {
      if (_isPix) {
        try {
          final pix = await widget.panel.api.post('/api/public/orders/$_code/payments/pix') as Json;
          if (mounted) setState(() => _pix = pix);
          return;
        } on ApiException {
          // Without direct Pix the payment link still takes Pix.
        }
      }
      final checkout = await widget.panel.api.post('/api/public/orders/$_code/payments/checkout') as Json;
      if (mounted) setState(() => _link = checkout['url'] as String);
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
  }

  void _finish(Json? order) {
    if (_done || !mounted) return;
    _done = true;
    Navigator.pop(context, order);
  }

  Future<bool> _check() async {
    if (_done) return false;
    try {
      final result = await widget.panel.api.post('${widget.panel.base}/pdv/sales/${widget.order['id']}/settle') as Json;
      final order = result['order'] as Json;
      if (order['paymentStatus'] == 'Paid') {
        _finish(order);
        return true;
      }
    } catch (_) {
      // Keeps waiting.
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final qr = _pix?['pixQrCodeBase64'] as String?;
    final copy = _pix?['pixQrCode'] as String?;
    return PopScope(
      canPop: _done,
      child: Scaffold(
        appBar: AppBar(automaticallyImplyLeading: false, title: Text('${_isPix ? 'Pix' : 'Cartão'} · ${brl(widget.order['totalInCents'] as int)}')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text('Aguardando o Mercado Pago. Confirma sozinho quando o pagamento for aprovado.', textAlign: TextAlign.center),
            if (qr != null)
              Center(
                child: Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(8),
                  margin: const EdgeInsets.all(12),
                  child: Image.memory(base64Decode(qr), width: 240, height: 240, gaplessPlayback: true),
                ),
              ),
            if (copy != null)
              OutlinedButton(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: copy));
                  if (context.mounted) toast(context, 'Copiado.');
                },
                child: const Text('Copiar Pix copia e cola'),
              ),
            if (_pix != null) TextButton(onPressed: _create, child: const Text('Gerar outro Pix')),
            if (_link != null)
              FilledButton(
                onPressed: () => launchUrl(Uri.parse(_link!), mode: LaunchMode.externalApplication),
                child: const Text('Abrir tela de pagamento'),
              ),
            if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            const SizedBox(height: 24),
            OutlinedButton(
              onPressed: () async {
                if (!await _check() && context.mounted) toast(context, 'O Mercado Pago ainda não confirmou.');
              },
              child: const Text('Conferir agora'),
            ),
            TextButton(
              onPressed: () async {
                if (!await confirm(
                  context,
                  'Confirmar que o pagamento caiu?',
                  message: 'Use só se você viu o dinheiro no app do Mercado Pago ou no comprovante.',
                  yes: 'Já recebi',
                )) {
                  return;
                }
                if (!context.mounted) return;
                Json? paid;
                if (await attempt(context, () async {
                  final result = await widget.panel.api.post('${widget.panel.base}/pdv/orders/${widget.order['id']}/receive', {
                    'paymentMethod': widget.order['paymentMethod'],
                  }) as Json;
                  paid = result['order'] as Json;
                })) {
                  _finish(paid);
                }
              },
              child: const Text('Já recebi'),
            ),
            TextButton(
              onPressed: () async {
                if (!await confirm(context, 'Cancelar esta cobrança?', message: 'A venda é cancelada e não entra no caixa.', yes: 'Cancelar cobrança')) return;
                if (context.mounted && await attempt(context, () => widget.panel.api.post('${widget.panel.base}/pdv/sales/${widget.order['id']}/abandon'))) {
                  _finish(null);
                }
              },
              child: const Text('Cancelar cobrança'),
            ),
          ],
        ),
      ),
    );
  }
}

class ReceiptPage extends StatefulWidget {
  const ReceiptPage(this.panel, this.storeName, this.order, {super.key});

  final Panel panel;
  final String storeName;
  final Json order;

  @override
  State<ReceiptPage> createState() => _ReceiptPageState();
}

class _ReceiptPageState extends State<ReceiptPage> {
  late String _phone = '${widget.order['customerPhone'] ?? ''}';
  String? _note;
  bool _busy = false;

  Future<void> _whatsapp() async {
    var phone = digits(_phone);
    if (phone.length < 10) return toast(context, 'Digite o WhatsApp do cliente.');
    if (phone.length <= 11) phone = '55$phone';
    final order = widget.order;
    final text = [
      '*${widget.storeName}* · pedido #${order['code']}',
      for (final item in rows(order['items'])) '${item['quantity']}× ${item['name']} — ${brl(item['totalInCents'] as int)}',
      '*Total: ${brl(order['totalInCents'] as int)}*',
      'Obrigado pela preferência!',
    ].join('\n');
    await launchUrl(Uri.https('wa.me', '/$phone', {'text': text}), mode: LaunchMode.externalApplication);
  }

  Future<void> _nfce() async {
    setState(() => _busy = true);
    await attempt(context, () async {
      final note = await widget.panel.api.post('${widget.panel.base}/fiscal/orders/${widget.order['id']}/nfce') as Json;
      if (mounted) {
        setState(
          () => _note = note['status'] == 'Authorized'
              ? 'NFC-e autorizada. A impressão fica em Fiscal.'
              : 'NFC-e: ${note['message'] ?? note['status']}. Acompanhe em Fiscal.',
        );
      }
    });
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final order = widget.order;
    return Scaffold(
      appBar: AppBar(title: const Text('Venda registrada')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Icon(Icons.check_circle, size: 64, color: Theme.of(context).colorScheme.primary),
          Center(child: Text(brl(order['totalInCents'] as int), style: Theme.of(context).textTheme.headlineMedium)),
          Center(child: Text('#${order['code']} · sem valor fiscal')),
          for (final item in rows(order['items']))
            ListTile(dense: true, title: Text('${item['quantity']}× ${item['name']}'), trailing: Text(brl(item['totalInCents'] as int))),
          TextFormField(
            initialValue: _phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'WhatsApp do cliente'),
            onChanged: (v) => _phone = v,
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(onPressed: _whatsapp, icon: const Icon(Icons.chat_outlined), label: const Text('Comprovante no WhatsApp')),
          if (widget.panel.has('fiscal_nfce') || widget.panel.has('fiscal'))
            OutlinedButton.icon(onPressed: _busy ? null : _nfce, icon: const Icon(Icons.receipt_long), label: Text(_busy ? 'Emitindo…' : 'Emitir NFC-e')),
          if (_note != null) Padding(padding: const EdgeInsets.all(8), child: Text(_note!)),
          const SizedBox(height: 12),
          FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Concluir')),
        ],
      ),
    );
  }
}
