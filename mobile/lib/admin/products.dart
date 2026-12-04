import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/widgets.dart';
import 'kit.dart';
import 'photos.dart';
import 'product_form.dart';

typedef _Catalog = ({Json menu, List<Json> stock, List<Json> tax, String? regime});

List<Json> _products(Json menu) => [
  for (final category in rows(menu['categories']))
    for (final item in rows(category['items'])) {...item, 'categoryName': category['name']},
];

/// Takes a picture (or picks one), shrinks it and sends it; returns its address.
Future<String?> sendPhoto(BuildContext context, Panel panel) async {
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    builder: (context) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          ListTile(leading: const Icon(Icons.photo_camera), title: const Text('Tirar foto'), onTap: () => Navigator.pop(context, ImageSource.camera)),
          ListTile(
            leading: const Icon(Icons.photo_library),
            title: const Text('Escolher da galeria'),
            onTap: () => Navigator.pop(context, ImageSource.gallery),
          ),
        ],
      ),
    ),
  );
  if (source == null) return null;
  final photo = await ImagePicker().pickImage(source: source, maxWidth: 1600, maxHeight: 1600, imageQuality: 86);
  if (photo == null || !context.mounted) return null;
  String? url;
  await attempt(context, () async {
    final result = await panel.api.upload('${panel.base}/media', await photo.readAsBytes()) as Json;
    url = result['url'] as String;
  });
  return url;
}

class ProductsPage extends StatelessWidget {
  const ProductsPage(this.panel, {super.key});

  final Panel panel;

  Future<_Catalog> _load() async {
    final menu = await panel.menu();
    final stock = panel.has('estoque') ? await panel.list('${panel.base}/stock-items') : <Json>[];
    var tax = <Json>[];
    String? regime;
    if (panel.has('fiscal_nfce')) {
      try {
        final fiscal = await panel.api.get('${panel.base}/fiscal') as Json;
        tax = rows(fiscal['products']);
        regime = (fiscal['profile'] as Json?)?['taxRegime'] as String?;
      } catch (_) {
        // The products still open when the fiscal side is not available.
      }
    }
    return (menu: menu, stock: stock, tax: tax, regime: regime);
  }

  Future<void> _edit(BuildContext context, _Catalog data, Json? product, Future<void> Function() reload) async {
    if (rows(data.menu['categories']).isEmpty) {
      toast(context, 'Crie uma categoria primeiro, em Cardápio.');
      return;
    }
    await openPage<void>(
      context,
      ProductForm(
        panel: panel,
        menu: data.menu,
        stock: data.stock,
        tax: data.tax.where((t) => t['menuItemId'] == product?['id']).firstOrNull,
        regime: data.regime,
        product: product,
      ),
    );
    await reload();
  }

  Future<void> _actions(BuildContext context, _Catalog data, Json product, Future<void> Function() reload) async {
    Future<void> patch(String what, Json body) async {
      if (await attempt(context, () => panel.api.patch('/api/admin/items/${product['id']}/$what', body))) await reload();
    }

    final active = product['isActive'] == true;
    final available = product['isAvailable'] == true;
    await chooseAction(context, '${product['name']}', [
      (Icons.edit_outlined, 'Editar', () => _edit(context, data, product, reload)),
      if (active && available) (Icons.pause_circle_outline, 'Marcar esgotado', () => patch('availability', {'isAvailable': false})),
      if (active && !available) (Icons.play_circle_outline, 'Voltar a vender', () => patch('availability', {'isAvailable': true})),
      if (!active) (Icons.power_settings_new, 'Reativar', () => patch('active', {'isActive': true})),
      if (active)
        (
          Icons.delete_outline,
          'Inativar (sai do cardápio e do PDV)',
          () async {
            if (await confirm(context, 'Inativar ${product['name']}?')) await patch('active', {'isActive': false});
          },
        ),
    ]);
  }

  Future<void> _input(BuildContext context, Json? item, Future<void> Function() reload) async {
    final saved = await showForm(
      context,
      item == null ? 'Novo insumo' : 'Insumo',
      [
        Field('name', 'Nome', initial: item?['name'], required: true),
        Field('unit', 'Unidade (un, kg, L, g)', initial: item?['unit'], required: true),
        Field('minimum', 'Estoque mínimo', kind: Kind.decimal, initial: qty(item?['minimumQuantity'] as num?)),
        if (item != null) Field('active', 'Ativo', kind: Kind.toggle, initial: item['isActive']),
      ],
      (v) {
        final body = {'name': v.text('name'), 'unit': v.text('unit'), 'minimumQuantity': v.decimal('minimum'), 'isActive': item == null || v.flag('active')};
        return item == null ? panel.api.post('${panel.base}/stock-items', body) : panel.api.put('/api/admin/stock-items/${item['id']}', body);
      },
    );
    if (saved) await reload();
  }

  Widget _sale(BuildContext context, _Catalog data, Future<void> Function() reload) {
    final products = _products(data.menu);
    bool taxed(Json p) =>
        data.tax.any((t) => t['menuItemId'] == p['id'] && t['ncm'] != null && t['cfop'] != null && t['icmsCst'] != null && t['pisCofinsCst'] != null);
    return Records(
      items: products,
      empty: 'Cadastre o primeiro produto.',
      onRefresh: reload,
      search: (p) => '${p['name']} ${p['categoryName']} ${p['sku'] ?? ''} ${p['barcode'] ?? ''}',
      filters: {
        'Esgotados': (p) => p['isActive'] == true && p['isAvailable'] != true,
        'Promoção': (p) => (p['compareAtPriceInCents'] as int? ?? 0) > (p['priceInCents'] as int),
        if (panel.has('fiscal_nfce')) 'Sem tributação': (p) => p['isActive'] == true && !taxed(p),
        'Inativos': (p) => p['isActive'] != true,
      },
      tile: (p) => Card(
        child: ListTile(
          leading: CircleAvatar(
            foregroundImage: p['imageUrl'] == null ? null : NetworkImage(p['imageUrl'] as String),
            child: const Icon(Icons.fastfood_outlined),
          ),
          title: Text('${p['name']}'),
          subtitle: Text('${p['categoryName']} · ${p['isActive'] != true ? 'Inativo' : (p['isAvailable'] != true ? 'Esgotado' : 'À venda')}'),
          trailing: amount(p['priceInCents'] as int),
          onTap: () => _actions(context, data, p, reload),
        ),
      ),
    );
  }

  Widget _inputs(BuildContext context, _Catalog data, Future<void> Function() reload) => Records(
    items: data.stock,
    empty: 'Cadastre os insumos (matéria-prima e produtos de revenda).',
    onRefresh: reload,
    search: (i) => '${i['name']}',
    filters: {'Repor': (i) => i['isActive'] == true && i['isLow'] == true, 'Inativos': (i) => i['isActive'] != true},
    tile: (i) => ListTile(
      title: Text('${i['name']}'),
      subtitle: Text('saldo ${qty(i['quantityOnHand'] as num)} ${i['unit']} · mínimo ${qty(i['minimumQuantity'] as num)}'),
      trailing: (i['averageCostInCents'] as num) > 0 ? Text(brl(i['averageCostInCents'] as num)) : null,
      onTap: () => _input(context, i, reload),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final hasStock = panel.has('estoque');
    Widget fab(BuildContext context, _Catalog data, Future<void> Function() reload) => FloatingActionButton.extended(
      onPressed: () => hasStock
          ? chooseAction(context, 'Novo', [
              (Icons.fastfood_outlined, 'Produto de venda', () => _edit(context, data, null, reload)),
              (Icons.inventory_2_outlined, 'Insumo ou revenda', () => _input(context, null, reload)),
            ])
          : _edit(context, data, null, reload),
      icon: const Icon(Icons.add),
      label: const Text('Novo'),
    );
    List<Widget> actions(BuildContext context, _Catalog data, Future<void> Function() reload) => [
      IconButton(
        tooltip: 'Produtos sem foto',
        icon: const Icon(Icons.image_search),
        onPressed: () => openPage<void>(context, MissingPhotosPage(panel)).then((_) => reload()),
      ),
      IconButton(
        tooltip: 'Importar por código de barras',
        icon: const Icon(Icons.qr_code),
        onPressed: () {
          final categories = rows(data.menu['categories']);
          if (categories.isEmpty) return toast(context, 'Crie uma categoria primeiro, em Cardápio.');
          openPage<void>(context, BarcodeImportPage(panel, categories, regime: data.regime)).then((_) => reload());
        },
      ),
    ];

    return DataPage<_Catalog>(
      actions: actions,
      title: 'Produtos',
      load: _load,
      fab: fab,
      builder: hasStock ? null : _sale,
      tabs: hasStock ? [('Venda', _sale), ('Insumos', _inputs)] : null,
    );
  }
}

const _stations = {'Kitchen': 'Cozinha', 'Grill': 'Chapa', 'Bar': 'Bar'};

/// The menu as the customer sees it: categories and what goes in each.
class MenuAdminPage extends StatelessWidget {
  const MenuAdminPage(this.panel, {super.key});

  final Panel panel;

  Future<void> _category(BuildContext context, Json? category, Future<void> Function() reload) async {
    final saved = await showForm(
      context,
      category == null ? 'Nova categoria' : 'Categoria',
      [
        Field('name', 'Nome', initial: category?['name'], required: true),
        Field('description', 'Descrição', initial: category?['description']),
        Field('station', 'Preparado em', kind: Kind.choice, options: _stations, initial: category?['station'] ?? 'Kitchen'),
        Field('order', 'Posição no cardápio', kind: Kind.integer, initial: category?['sortOrder'] ?? 0),
      ],
      (v) {
        final body = {'name': v.text('name'), 'description': v.text('description'), 'sortOrder': v.integer('order'), 'station': v.text('station')};
        return category == null ? panel.api.post('${panel.base}/categories', body) : panel.api.put('/api/admin/categories/${category['id']}', body);
      },
    );
    if (saved) await reload();
  }

  @override
  Widget build(BuildContext context) => DataPage<Json>(
    title: 'Cardápio',
    load: panel.menu,
    fab: (context, menu, reload) =>
        FloatingActionButton.extended(onPressed: () => _category(context, null, reload), icon: const Icon(Icons.add), label: const Text('Categoria')),
    builder: (context, menu, reload) => Records(
      items: rows(menu['categories']),
      empty: 'Crie a primeira categoria: Lanches, Bebidas, Sobremesas…',
      onRefresh: reload,
      tile: (category) {
        final active = category['isActive'] == true;
        return Card(
          child: ExpansionTile(
            title: Text('${category['name']}${active ? '' : ' (desativada)'}'),
            subtitle: Text('${rows(category['items']).length} itens · ${_stations[category['station'] ?? 'Kitchen']}'),
            children: [
              for (final item in rows(category['items']))
                ListTile(
                  dense: true,
                  title: Text('${item['name']}'),
                  subtitle: item['isActive'] != true ? const Text('Inativo') : (item['isAvailable'] != true ? const Text('Esgotado') : null),
                  trailing: Text(brl(item['priceInCents'] as int)),
                  onTap: () async {
                    await openPage<void>(context, ProductForm(panel: panel, menu: menu, stock: const [], product: item, menuOnly: true));
                    await reload();
                  },
                ),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                children: [
                  TextButton.icon(onPressed: () => _category(context, category, reload), icon: const Icon(Icons.edit_outlined), label: const Text('Editar')),
                  TextButton.icon(
                    onPressed: () async {
                      if (await attempt(context, () => panel.api.patch('/api/admin/categories/${category['id']}/active', {'isActive': !active}))) {
                        await reload();
                      }
                    },
                    icon: Icon(active ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                    label: Text(active ? 'Desativar' : 'Ativar'),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      await openPage<void>(
                        context,
                        ProductForm(panel: panel, menu: menu, stock: const [], menuOnly: true, categoryId: category['id'] as String),
                      );
                      await reload();
                    },
                    icon: const Icon(Icons.add),
                    label: const Text('Item'),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    ),
  );
}
