import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/storage.dart';
import '../core/theme.dart';
import '../core/widgets.dart';
import 'cart.dart';
import 'checkout_page.dart';
import 'item_sheet.dart';

class MenuPage extends StatefulWidget {
  const MenuPage({super.key, required this.slug, this.again});

  final String slug;

  /// Items of a past order, to start the cart with.
  final List<Json>? again;

  @override
  State<MenuPage> createState() => _MenuPageState();
}

class _MenuPageState extends State<MenuPage> {
  final _api = Api();
  final _lines = <CartLine>[];
  bool _restored = false;
  String _search = '';

  Future<Json> _load() async {
    final menu = await _api.get('/api/public/establishments/${Uri.encodeComponent(widget.slug)}/menu') as Json;
    final store = menu['establishment'] as Json;
    await Memory.rememberStore(widget.slug, store['name'] as String, store['logoUrl'] as String?);
    if (!_restored && widget.again != null) _lines.addAll(reorder(menu, widget.again!));
    _restored = true;
    return menu;
  }

  Future<void> _choose(Json item) async {
    final line = await showModalBottomSheet<CartLine>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => ItemSheet(item: item),
    );
    if (line != null) setState(() => _lines.add(line));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Loader<Json>(
      load: _load,
      builder: (context, menu, reload) {
        final store = menu['establishment'] as Json;
        final open = store['isOpenNow'] != false;
        final accepts = open || store['acceptsOrdersWhenClosed'] == true;
        final term = _search.toLowerCase();
        return Theme(
          data: appTheme(colorFrom(store['primaryColor'] as String?)),
          child: Builder(
            builder: (context) => Scaffold(
              appBar: AppBar(title: Text(store['name'] as String)),
              body: RefreshIndicator(
                onRefresh: reload,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                  children: [
                    if (store['coverUrl'] != null)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: Image.network(store['coverUrl'] as String, height: 150, fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox()),
                      ),
                    if (!open)
                      Card(
                        child: ListTile(
                          leading: const Icon(Icons.schedule),
                          title: Text(accepts ? 'Loja fechada: o pedido fica agendado' : 'Loja fechada agora'),
                          subtitle: Text('${store['hoursText'] ?? ''}'),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: TextField(
                        decoration: const InputDecoration(hintText: 'Buscar no cardápio', prefixIcon: Icon(Icons.search)),
                        onChanged: (value) => setState(() => _search = value),
                      ),
                    ),
                    for (final category in (menu['categories'] as List).cast<Json>()) ..._category(context, category, term, accepts),
                  ],
                ),
              ),
              bottomNavigationBar: _lines.isEmpty
                  ? null
                  : SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: FilledButton(
                          onPressed: () async {
                            await Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                builder: (_) => CheckoutPage(slug: widget.slug, store: store, lines: _lines),
                              ),
                            );
                            if (mounted) setState(() {});
                          },
                          child: Text('Ver sacola (${_lines.fold(0, (sum, line) => sum + line.quantity)}) · ${brl(subtotalOf(_lines))}'),
                        ),
                      ),
                    ),
            ),
          ),
        );
      },
    ),
  );

  List<Widget> _category(BuildContext context, Json category, String term, bool accepts) {
    final items = (category['items'] as List)
        .cast<Json>()
        .where((item) => item['isActive'] == true && (term.isEmpty || '${item['name']} ${item['description'] ?? ''}'.toLowerCase().contains(term)))
        .toList();
    if (category['isActive'] != true || items.isEmpty) return const [];
    return [
      Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 4),
        child: Text(category['name'] as String, style: Theme.of(context).textTheme.titleLarge),
      ),
      for (final item in items)
        Card(
          child: ListTile(
            enabled: accepts && item['isAvailable'] == true,
            contentPadding: const EdgeInsets.all(12),
            title: Text(item['name'] as String),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (item['description'] != null) Text(item['description'] as String, maxLines: 2, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 4),
                Row(
                  children: [
                    if (((item['compareAtPriceInCents'] as int?) ?? 0) > (item['priceInCents'] as int)) ...[
                      Text(brl(item['compareAtPriceInCents'] as int), style: const TextStyle(decoration: TextDecoration.lineThrough)),
                      const SizedBox(width: 8),
                    ],
                    Text(item['isAvailable'] == true ? brl(item['priceInCents'] as int) : 'Esgotado', style: const TextStyle(fontWeight: FontWeight.bold)),
                  ],
                ),
              ],
            ),
            trailing: item['imageUrl'] == null
                ? const Icon(Icons.add_circle_outline)
                : ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.network(
                      item['imageUrl'] as String,
                      width: 64,
                      height: 64,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const Icon(Icons.restaurant),
                    ),
                  ),
            onTap: () => _choose(item),
          ),
        ),
    ];
  }
}
