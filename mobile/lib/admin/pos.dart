import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/widgets.dart';
import '../customer/cart.dart';
import 'cash.dart';
import 'kit.dart';
import 'pos_sale.dart';

typedef _Pos = ({Json overview, List<Json> tables, List<Json> receive, Json menu});

/// Orders from the menu and WhatsApp still waiting for payment.
List<Json> toReceive(List<Json> orders) =>
    orders.where((o) => o['paymentStatus'] == 'Pending' && o['status'] != 'Cancelled' && o['channel'] != 'Pdv' && o['tableLabel'] == null).toList();

/// Checkout: the register, counter and delivery sales, table bills and payments to receive.
class CheckoutPage extends StatelessWidget {
  const CheckoutPage(this.panel, {super.key});

  final Panel panel;

  Future<_Pos> _load() async => (
    overview: await panel.api.get('${panel.base}/pdv') as Json,
    tables: await panel.list('${panel.base}/tables'),
    receive: toReceive(await panel.list('${panel.base}/orders?take=100')),
    menu: await panel.menu(),
  );

  @override
  Widget build(BuildContext context) => DataPage<_Pos>(
    title: 'Checkout',
    load: _load,
    every: const Duration(seconds: 8),
    builder: (context, data, reload) {
      final session = data.overview['current'] as Json?;
      if (session == null) return OpenCashView(panel, reload);
      Widget button(IconData icon, String title, String subtitle, Widget page) => Card(
        child: ListTile(
          leading: Icon(icon, size: 32),
          title: Text(title, style: Theme.of(context).textTheme.titleMedium),
          subtitle: Text(subtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            await openPage<void>(context, page);
            await reload();
          },
        ),
      );
      return ListView(
        padding: const EdgeInsets.all(12),
        children: [
          button(Icons.point_of_sale, 'Venda no balcão', 'Cliente na sua frente', SalePage(panel: panel, menu: data.menu, mode: SaleMode.counter)),
          button(Icons.delivery_dining, 'Delivery', 'Pedido por telefone', SalePage(panel: panel, menu: data.menu, mode: SaleMode.delivery)),
          button(Icons.table_restaurant, 'Fechar mesa', '${data.tables.length} com conta aberta', TablesPage(panel, closing: true)),
          button(Icons.payments_outlined, 'Receber pedidos', '${data.receive.length} aguardando pagamento', ReceivePage(panel)),
          button(Icons.inventory, 'Caixa', 'Gaveta: ${brl(session['expectedCashInCents'] as int)}', CashPage(panel)),
        ],
      );
    },
  );
}

/// The waiter's screen launches orders; the checkout closes the bill.
class TablesPage extends StatelessWidget {
  const TablesPage(this.panel, {super.key, this.closing = false});

  final Panel panel;
  final bool closing;

  Future<void> _launch(BuildContext context, Json menu, String table, Future<void> Function() reload) async {
    await openPage<void>(context, SalePage(panel: panel, menu: menu, mode: SaleMode.table, table: table));
    await reload();
  }

  Future<void> _table(BuildContext context, ({List<Json> tables, Json menu}) data, String label, Future<void> Function() reload) async {
    final info = data.tables.where((t) => t['table'] == label).firstOrNull;
    if (!closing && info == null) return _launch(context, data.menu, label, reload);
    final grouped = <String, ({int quantity, int total})>{};
    for (final order in rows(info?['items'])) {
      for (final item in rows(order['items'])) {
        final old = grouped['${item['name']}'] ?? (quantity: 0, total: 0);
        grouped['${item['name']}'] = (quantity: old.quantity + (item['quantity'] as int), total: old.total + (item['totalInCents'] as int));
      }
    }
    final total = info!['totalInCents'] as int;
    final slug = (data.menu['establishment'] as Json)['slug'];
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(16),
        children: [
          Text('Mesa $label · aberta há ${minutesSince(info['openedAt'] as String)} min', style: Theme.of(context).textTheme.titleLarge),
          for (final e in grouped.entries) ListTile(dense: true, title: Text('${e.value.quantity}× ${e.key}'), trailing: Text(brl(e.value.total))),
          Text('Conta ${brl(total)}', style: Theme.of(context).textTheme.headlineSmall),
          Text('Com 10% de serviço: ${brl((total * 1.1).round())} (informativo)'),
          const SizedBox(height: 12),
          if (closing)
            for (final method in posMethods.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: FilledButton(onPressed: () => Navigator.pop(context, method.key), child: Text('Fechar em ${method.value}')),
              )
          else ...[
            FilledButton(onPressed: () => Navigator.pop(context, 'launch'), child: const Text('Lançar mais itens')),
            TextButton(
              onPressed: () => Clipboard.setData(ClipboardData(text: '$apiUrl/menu/$slug?mesa=${Uri.encodeQueryComponent(label)}')).then((_) {
                if (context.mounted) Navigator.pop(context);
              }),
              child: const Text('Copiar link da mesa (para o QR Code)'),
            ),
          ],
        ],
      ),
    );
    if (choice == null || !context.mounted) return;
    if (choice == 'launch') return _launch(context, data.menu, label, reload);
    if (!await confirm(context, 'Fechar a conta da mesa $label?', message: '${brl(total)} em ${posMethods[choice]}.', yes: 'Fechar conta') ||
        !context.mounted) {
      return;
    }
    if (await attempt(context, () => panel.api.post('${panel.base}/tables/${Uri.encodeComponent(label)}/close', {'paymentMethod': choice}), 'Conta fechada.')) {
      await reload();
    }
  }

  @override
  Widget build(BuildContext context) => DataPage<({List<Json> tables, Json menu})>(
    title: closing ? 'Fechar mesa' : 'Mesas',
    load: () async => (tables: await panel.list('${panel.base}/tables'), menu: await panel.menu()),
    every: const Duration(seconds: 8),
    fab: closing
        ? null
        : (context, data, reload) => FloatingActionButton.extended(
            onPressed: () async {
              final name = await askText(context, title: 'Outra mesa', label: 'Nome (ex.: Varanda 2)', confirm: 'Abrir', minLength: 1);
              if (name != null && context.mounted) await _table(context, data, name, reload);
            },
            icon: const Icon(Icons.add),
            label: const Text('Outra mesa'),
          ),
    builder: (context, data, reload) {
      final open = {for (final t in data.tables) '${t['table']}': t};
      final highest = open.keys.map((k) => int.tryParse(k) ?? 0).fold(20, (a, b) => a > b ? a : b);
      final labels = closing ? open.keys.toList() : [for (var i = 1; i <= highest; i++) '$i', ...open.keys.where((k) => int.tryParse(k) == null)];
      if (labels.isEmpty) return const Center(child: Text('Nenhuma mesa com conta aberta.'));
      final colors = Theme.of(context).colorScheme;
      return GridView.extent(
        maxCrossAxisExtent: 130,
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        children: [
          for (final label in labels)
            Card(
              margin: EdgeInsets.zero,
              color: open[label] == null ? null : (open[label]!['allServed'] == true ? colors.tertiaryContainer : colors.primaryContainer),
              child: InkWell(
                onTap: () => _table(context, data, label, reload),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(label, style: Theme.of(context).textTheme.titleLarge, textAlign: TextAlign.center),
                    Text(open[label] == null ? 'livre' : brl(open[label]!['totalInCents'] as int)),
                    if (open[label] != null) Text('${minutesSince(open[label]!['openedAt'] as String)} min', style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );
}

/// Orders closed with the customer: only receive. Adding something asks for the manager's PIN.
class ReceivePage extends StatelessWidget {
  const ReceivePage(this.panel, {super.key});

  final Panel panel;

  @override
  Widget build(BuildContext context) => DataPage<({List<Json> orders, Json menu})>(
    title: 'Receber pedidos',
    load: () async => (orders: toReceive(await panel.list('${panel.base}/orders?take=100')), menu: await panel.menu()),
    every: const Duration(seconds: 8),
    builder: (context, data, reload) => Records(
      items: data.orders,
      empty: 'Nenhum pedido aguardando pagamento.',
      onRefresh: reload,
      tile: (order) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('${order['customerName']} · ${brl(order['totalInCents'] as int)}', style: Theme.of(context).textTheme.titleMedium),
              Text(
                '${order['channel'] == 'WhatsApp' ? 'WhatsApp' : 'Cardápio'} · ${fulfillmentLabels[order['fulfillmentType']]} · ${hourMinute(order['createdAt'] as String)}',
              ),
              for (final item in rows(order['items'])) Text('${item['quantity']}× ${item['name']}'),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final method in posMethods.entries)
                    FilledButton.tonal(
                      style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                      onPressed: () async {
                        if (!await confirm(context, 'Receber ${brl(order['totalInCents'] as int)} em ${method.value}?') || !context.mounted) return;
                        if (await attempt(
                          context,
                          () => panel.api.post('${panel.base}/pdv/orders/${order['id']}/receive', {'paymentMethod': method.key}),
                          'Recebido.',
                        )) {
                          await reload();
                        }
                      },
                      child: Text(method.value),
                    ),
                ],
              ),
              if (const {'Pending', 'Confirmed', 'Preparing'}.contains(order['status']))
                TextButton(
                  onPressed: () async {
                    await openPage<void>(context, _ExtraItems(panel, data.menu, order));
                    await reload();
                  },
                  child: const Text('Adicionar item (senha do gerente)'),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _ExtraItems extends StatefulWidget {
  const _ExtraItems(this.panel, this.menu, this.order);

  final Panel panel;
  final Json menu;
  final Json order;

  @override
  State<_ExtraItems> createState() => _ExtraItemsState();
}

class _ExtraItemsState extends State<_ExtraItems> {
  final _lines = <CartLine>[];
  String _query = '';
  String _pin = '';

  @override
  Widget build(BuildContext context) {
    final found = sellable(widget.menu).where((p) => p['isAvailable'] == true && plain('${p['name']}').contains(plain(_query))).take(8);
    final total = (widget.order['totalInCents'] as int) + subtotalOf(_lines);
    return Scaffold(
      appBar: AppBar(title: const Text('Adicionar ao pedido')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            decoration: const InputDecoration(labelText: 'Buscar produto'),
            onChanged: (v) => setState(() => _query = v),
          ),
          for (final product in found)
            ListTile(
              title: Text('${product['name']}'),
              trailing: Text(brl(product['priceInCents'] as int)),
              onTap: () async {
                final line = await pickItem(context, product);
                if (line != null && mounted) setState(() => addLine(_lines, line));
              },
            ),
          const Divider(),
          for (final line in _lines)
            ListTile(
              title: Text('${line.quantity}× ${line.item['name']}'),
              trailing: IconButton(tooltip: 'Remover', icon: const Icon(Icons.close), onPressed: () => setState(() => _lines.remove(line))),
            ),
          Text('Novo total ${brl(total)} (era ${brl(widget.order['totalInCents'] as int)})'),
          const SizedBox(height: 12),
          TextField(
            obscureText: true,
            keyboardType: TextInputType.number,
            maxLength: 8,
            decoration: const InputDecoration(labelText: 'Senha do gerente'),
            onChanged: (v) => _pin = v,
          ),
          FilledButton(
            onPressed: _lines.isEmpty
                ? null
                : () async {
                    if (digits(_pin).length < 4) return toast(context, 'Digite a senha do gerente.');
                    final saved = await attempt(
                      context,
                      () => widget.panel.api.post('${widget.panel.base}/pdv/orders/${widget.order['id']}/items', {
                        'managerPin': digits(_pin),
                        'items': [for (final l in _lines) l.toRequest()],
                      }),
                    );
                    if (saved && context.mounted) Navigator.pop(context);
                  },
            child: const Text('Autorizar e adicionar'),
          ),
        ],
      ),
    );
  }
}
