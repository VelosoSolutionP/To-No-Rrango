/// Integrations hub and the purchases radar (where it is cheaper, what was saved).
library;

import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import 'kit.dart';
import 'sales.dart';
import 'share.dart';

const _statuses = {'ok': 'Funcionando', 'warn': 'Atenção', 'bad': 'Com falha', 'off': 'Desligada'};
const _order = {'bad': 0, 'warn': 1, 'ok': 2, 'off': 3};

class IntegrationsPage extends StatelessWidget {
  const IntegrationsPage(this.panel, {super.key});

  final Panel panel;

  @override
  Widget build(BuildContext context) => DataPage<List<Json>>(
    title: 'Integrações',
    load: () async => (await panel.list('${panel.base}/integrations'))..sort((a, b) => _order[a['status']]!.compareTo(_order[b['status']]!)),
    builder: (context, data, reload) => Records(
      items: data,
      empty: 'Nenhuma integração.',
      onRefresh: reload,
      tile: (i) {
        final contracted = i['module'] == null || panel.has(i['module'] as String);
        final colors = Theme.of(context).colorScheme;
        return Card(
          child: ListTile(
            leading: Icon(switch (i['status']) {
              'ok' => Icons.check_circle,
              'warn' => Icons.warning_amber,
              'bad' => Icons.error,
              _ => Icons.power_off,
            }, color: i['status'] == 'bad' ? colors.error : colors.primary),
            title: Text('${i['name']} · ${contracted ? _statuses[i['status']] : 'Fora do contrato'}'),
            subtitle: Text(contracted ? '${i['detail']}' : 'Fale com a Veloso Solution para liberar.'),
          ),
        );
      },
    ),
  );
}

String reais(Object? value) => value == null ? '—' : brl((value as num) * 100);

class ShoppingPage extends StatefulWidget {
  const ShoppingPage(this.panel, {super.key});

  final Panel panel;

  @override
  State<ShoppingPage> createState() => _ShoppingPageState();
}

class _ShoppingPageState extends State<ShoppingPage> {
  int _days = 30;

  String get _base => '/api/admin/radar/shop/${widget.panel.storeId}';

  Future<void> _register(BuildContext context, Json item, Future<void> Function() reload) async {
    final saved = await showForm(
      context,
      'Compra de ${item['name']}',
      [
        const Field(
          'source',
          'Onde comprou',
          kind: Kind.choice,
          options: {'BEES': 'BEES', 'Zé Delivery': 'Zé Delivery', 'Atacarejo': 'Atacarejo', 'Outro': 'Outro'},
        ),
        Field('quantity', 'Quantidade (unidades)', kind: Kind.integer, initial: item['unitsPerPack'], required: true),
        Field('unitPrice', 'Preço pago por unidade', kind: Kind.money, initial: qty((item['bestPrice'] ?? item['referencePrice']) as num), required: true),
        Field('salePrice', 'Preço de venda por unidade', kind: Kind.money, initial: qty(item['salePrice'] as num?), help: 'Vazio usa o do cardápio.'),
      ],
      (v) => widget.panel.api.post('$_base/purchases', {
        'productId': item['productId'],
        'source': v.text('source'),
        'quantity': v.integer('quantity'),
        'unitPrice': v.decimal('unitPrice'),
        'salePrice': v.text('salePrice') == null ? null : v.decimal('salePrice'),
      }),
      save: 'Registrar',
    );
    if (saved) await reload();
  }

  @override
  Widget build(BuildContext context) => DataPage<({Json shop, Json bi})>(
    key: ValueKey(_days),
    title: 'Compras',
    load: () async => (shop: await widget.panel.api.get(_base) as Json, bi: await widget.panel.api.get('$_base/bi?days=$_days') as Json),
    builder: null,
    tabs: [
      (
        'Comprar',
        (context, data, reload) => Records(
          items: rows(data.shop['items']),
          empty: 'Nenhum produto no Radar ainda.',
          search: (i) => '${i['name']} ${i['ean']}',
          onRefresh: reload,
          header: [
            for (final link in rows(data.shop['links'])) FilledButton.tonal(onPressed: () => openLink('${link['url']}'), child: Text('Abrir ${link['name']}')),
          ],
          tile: (i) => Card(
            color: i['cheaperThanReference'] == true ? Theme.of(context).colorScheme.tertiaryContainer : null,
            child: ListTile(
              title: Text('${i['name']}'),
              subtitle: Text(
                'referência ${reais(i['referencePrice'])} · melhor ${reais(i['bestPrice'])}\n${i['bestMarket'] == null ? 'Sem coleta recente' : '${i['bestMarket']} (${i['bestCity']})'}',
              ),
              isThreeLine: true,
              trailing: const Icon(Icons.add_shopping_cart),
              onTap: () => _register(context, i, reload),
            ),
          ),
        ),
      ),
      (
        'Economia e lucro',
        (context, data, reload) => ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Period(days: _days, onChanged: (d) => setState(() => _days = d)),
            Numbers([
              ('Economizou', reais(data.bi['saved'])),
              ('Lucro estimado', reais(data.bi['estimatedProfit'])),
              ('Gasto', reais(data.bi['spent'])),
              ('Compras', '${data.bi['purchases']}'),
            ]),
            for (final r in rows(data.bi['bySource']))
              ListTile(
                dense: true,
                title: Text('${r['source']} · ${r['purchases']}'),
                subtitle: Text('gastou ${reais(r['spent'])} · economizou ${reais(r['saved'])}'),
              ),
            const Heading('Últimas compras'),
            for (final r in rows(data.bi['recent']))
              ListTile(
                title: Text('${r['quantity']}× ${r['product']}'),
                subtitle: Text('${hourMinute(r['createdAt'] as String)} · ${r['source']} · economizou ${reais(r['saved'])} · lucro ${reais(r['profit'])}'),
                trailing: IconButton(
                  tooltip: 'Apagar',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    if (!await confirm(context, 'Apagar esta compra?') || !context.mounted) return;
                    if (await attempt(context, () => widget.panel.api.delete('$_base/purchases/${r['id']}'))) await reload();
                  },
                ),
              ),
          ],
        ),
      ),
    ],
  );
}
