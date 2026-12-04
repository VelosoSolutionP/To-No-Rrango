import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/storage.dart';
import '../core/widgets.dart';
import 'cart.dart';
import 'tracking_page.dart';

class CheckoutPage extends StatefulWidget {
  const CheckoutPage({super.key, required this.slug, required this.store, required this.lines});

  final String slug;
  final Json store;
  final List<CartLine> lines;

  @override
  State<CheckoutPage> createState() => _CheckoutPageState();
}

class _CheckoutPageState extends State<CheckoutPage> {
  final _api = Api();
  final _form = GlobalKey<FormState>();
  final _fields = {
    for (final name in ['name', 'phone', 'postalCode', 'street', 'number', 'complement', 'district', 'city', 'state', 'reference', 'notes', 'coupon'])
      name: TextEditingController(),
  };

  /// The same key goes in every retry, so a bad connection never creates two orders.
  final _idempotencyKey = List.generate(24, (_) => Random.secure().nextInt(36).toRadixString(36)).join();

  late String _fulfillment = widget.store['isDeliveryEnabled'] == true ? 'Delivery' : 'Pickup';
  String _payment = 'Pix';
  Json? _options;
  Json? _coupon;
  Json? _quote;
  String? _quoteError;
  bool _sending = false;

  String get _base => '/api/public/establishments/${Uri.encodeComponent(widget.slug)}';
  String _text(String name) => _fields[name]!.text.trim();
  bool get _delivery => _fulfillment == 'Delivery';
  int get _subtotal => subtotalOf(widget.lines);
  int get _fee => !_delivery || _coupon?['freeDelivery'] == true ? 0 : (_quote?['feeInCents'] as int?) ?? (widget.store['deliveryFeeInCents'] as int);
  int get _discount => (_coupon?['discountInCents'] as int?) ?? 0;

  @override
  void initState() {
    super.initState();
    _restore();
  }

  Future<void> _restore() async {
    final saved = await Memory.customer();
    for (final entry in saved.entries) {
      _fields[entry.key]?.text = '${entry.value}';
    }
    try {
      _options = await _api.get('$_base/checkout-options') as Json;
    } catch (_) {
      // Without the options only the payments made in person are offered.
    }
    if (mounted) setState(() {});
    if (_text('district').isNotEmpty) await _quoteDelivery();
  }

  @override
  void dispose() {
    for (final field in _fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _lookupCep() async {
    final cep = digits(_text('postalCode'));
    if (cep.length != 8) return;
    try {
      final found = await _api.get('/api/public/lookups/cep/$cep') as Json;
      for (final name in ['street', 'district', 'city', 'state']) {
        if (found[name] != null) _fields[name]!.text = found[name] as String;
      }
      await _quoteDelivery();
    } catch (_) {
      // The address can always be typed by hand.
    }
  }

  Future<void> _quoteDelivery() async {
    if (_text('district').isEmpty) return;
    try {
      final quote = await _api.get('$_base/delivery-quote?district=${Uri.encodeQueryComponent(_text('district'))}') as Json;
      if (mounted) {
        setState(() {
          _quote = quote;
          _quoteError = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _quote = null;
          _quoteError = '$error';
        });
      }
    }
  }

  Future<void> _applyCoupon() async {
    if (_text('coupon').isEmpty) return;
    try {
      final query = Uri(queryParameters: {'code': _text('coupon'), 'subtotalInCents': '$_subtotal', if (_text('phone').isNotEmpty) 'phone': _text('phone')})
          .query;
      final coupon = await _api.get('$_base/coupon?$query') as Json;
      if (mounted) setState(() => _coupon = coupon);
    } catch (error) {
      if (mounted) {
        setState(() => _coupon = null);
        toast(context, error);
      }
    }
  }

  Future<void> _send() async {
    if (!_form.currentState!.validate()) {
      toast(context, 'Confira os campos marcados.');
      return;
    }
    setState(() => _sending = true);
    try {
      final items = [for (final line in widget.lines) line.toRequest()];
      final order = await _api.post('$_base/orders', {
        'customerName': _text('name'),
        'customerPhone': _text('phone'),
        'fulfillmentType': _fulfillment,
        'paymentMethod': _payment,
        'notes': _text('notes').isEmpty ? null : _text('notes'),
        'idempotencyKey': _idempotencyKey,
        'couponCode': _coupon == null || (_coupon!['freeDelivery'] == true && !_delivery) ? null : _coupon!['code'],
        'deliveryAddress': !_delivery
            ? null
            : {
                for (final name in ['street', 'number', 'district', 'city', 'state', 'postalCode']) name: _text(name),
                'complement': _text('complement').isEmpty ? null : _text('complement'),
                'reference': _text('reference').isEmpty ? null : _text('reference'),
              },
        'items': items,
      }) as Json;
      await Memory.saveCustomer({
        for (final entry in _fields.entries)
          if (entry.key != 'notes' && entry.key != 'coupon') entry.key: entry.value.text,
      });
      await Memory.rememberOrder(order['code'] as String, widget.slug, widget.store['name'] as String, order['totalInCents'] as int, items);
      widget.lines.clear();
      if (!mounted) return;
      await Navigator.pushReplacement(context, MaterialPageRoute<void>(builder: (_) => TrackingPage(code: order['code'] as String)));
    } catch (error) {
      if (mounted) toast(context, error);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget _field(
    String name,
    String label, {
    bool required = true,
    TextInputType? keyboard,
    void Function(String)? onChanged,
    String? Function(String)? check,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: TextFormField(
      controller: _fields[name],
      keyboardType: keyboard,
      decoration: InputDecoration(labelText: label),
      onChanged: onChanged,
      validator: (value) => required && (value ?? '').trim().isEmpty ? 'Preencha' : check?.call(value ?? ''),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final title = Theme.of(context).textTheme.titleMedium;
    final minimum = widget.store['minimumOrderInCents'] as int;
    final below = _subtotal < minimum;
    final payments = ['Pix', 'Cash', 'CardOnDelivery', if (_options?['cardOnline'] == true) 'Online'];
    return Scaffold(
      appBar: AppBar(title: const Text('Sua sacola')),
      body: Form(
        key: _form,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final line in widget.lines)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${line.quantity}× ${line.item['name']}'),
                  subtitle: Text([...line.options.map((option) => option['name']), if (line.notes.isNotEmpty) line.notes, brl(line.total)].join(' · ')),
                  trailing: IconButton(
                    tooltip: 'Tirar da sacola',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () {
                      setState(() {
                        widget.lines.remove(line);
                        _coupon = null;
                      });
                      if (widget.lines.isEmpty) Navigator.pop(context);
                    },
                  ),
                ),
              const Divider(),
              Text('Como você quer receber?', style: title),
              Wrap(
                spacing: 8,
                children: [
                  for (final option in [if (widget.store['isDeliveryEnabled'] == true) 'Delivery', if (widget.store['isPickupEnabled'] == true) 'Pickup'])
                    ChoiceChip(
                      label: Text(fulfillmentLabels[option]!),
                      selected: _fulfillment == option,
                      onSelected: (_) => setState(() => _fulfillment = option),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              _field('name', 'Seu nome'),
              _field(
                'phone',
                'WhatsApp com DDD',
                keyboard: TextInputType.phone,
                check: (value) => digits(value).length < 10 ? 'Informe o DDD e o número' : null,
              ),
              if (_delivery) ...[
                _field('postalCode', 'CEP', keyboard: TextInputType.number, onChanged: (_) => _lookupCep()),
                _field('street', 'Rua'),
                _field('number', 'Número'),
                _field('complement', 'Complemento', required: false),
                Focus(onFocusChange: (focused) => focused ? null : _quoteDelivery(), child: _field('district', 'Bairro')),
                _field('city', 'Cidade'),
                _field('state', 'UF', check: (value) => value.trim().length != 2 ? 'Duas letras' : null),
                _field('reference', 'Ponto de referência', required: false),
                if (_quoteError != null) Text(_quoteError!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ],
              const SizedBox(height: 8),
              Text('Como vai pagar?', style: title),
              Wrap(
                spacing: 8,
                children: [
                  for (final method in payments)
                    ChoiceChip(label: Text(paymentLabels[method]!), selected: _payment == method, onSelected: (_) => setState(() => _payment = method)),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: _field('coupon', 'Cupom', required: false, onChanged: (_) => setState(() => _coupon = null))),
                  TextButton(onPressed: _applyCoupon, child: const Text('Aplicar')),
                ],
              ),
              _field('notes', 'Observação do pedido', required: false),
              const Divider(),
              _total('Itens', brl(_subtotal)),
              if (_delivery) _total('Entrega', brl(_fee)),
              if (_coupon != null) _total('${_coupon!['label'] ?? 'Cupom'}', '- ${brl(_discount)}'),
              _total('Total', brl(_subtotal + _fee - _discount), bold: true),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _sending || below ? null : _send,
                child: Text(
                  below
                      ? 'Pedido mínimo: ${brl(minimum)}'
                      : _sending
                      ? 'Enviando…'
                      : 'Fazer pedido',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _total(String label, String value, {bool bold = false}) {
    final style = TextStyle(fontWeight: bold ? FontWeight.bold : FontWeight.normal, fontSize: bold ? 18 : null);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: style),
          Text(value, style: style),
        ],
      ),
    );
  }
}
