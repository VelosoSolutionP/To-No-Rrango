import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/widgets.dart';
import 'kit.dart';
import 'photos.dart';
import 'products.dart';
import 'tax_codes.dart';

class _Option {
  _Option({this.name = '', this.price = '', this.available = true});

  String name;
  String price;
  bool available;
}

class _Group {
  _Group({this.name = '', this.min = '0', this.max = '1', this.required = false, List<_Option>? options}) : options = options ?? [_Option()];

  String name;
  String min;
  String max;
  bool required;
  final List<_Option> options;
}

/// The option groups in the shape the server expects; nameless ones are dropped.
List<Json> _groupPayload(List<_Group> groups) => [
  for (final (index, group) in groups.where((g) => g.name.trim().isNotEmpty).indexed)
    () {
      var minimum = int.tryParse(group.min) ?? 0;
      var maximum = int.tryParse(group.max) ?? 0;
      if (group.required && minimum < 1) minimum = 1;
      if (maximum < minimum) maximum = minimum;
      return {
        'name': group.name.trim(),
        'minSelections': minimum,
        'maxSelections': maximum,
        'isRequired': group.required,
        'sortOrder': index,
        'options': [
          for (final (position, option) in group.options.where((o) => o.name.trim().isNotEmpty).indexed)
            {'name': option.name.trim(), 'priceInCents': toCents(option.price), 'isAvailable': option.available, 'sortOrder': position},
        ],
      };
    }(),
];

class ProductForm extends StatefulWidget {
  const ProductForm({
    super.key,
    required this.panel,
    required this.menu,
    required this.stock,
    this.product,
    this.tax,
    this.regime,
    this.menuOnly = false,
    this.categoryId,
  });

  final Panel panel;
  final Json menu;
  final List<Json> stock;
  final Json? product;
  final Json? tax;
  final String? regime;

  /// Opened from the menu screen: no tax and recipe, which stay as they are.
  final bool menuOnly;
  final String? categoryId;

  @override
  State<ProductForm> createState() => _ProductFormState();
}

class _ProductFormState extends State<ProductForm> {
  late final Json? _p = widget.product;
  late String _category = (_p?['categoryId'] ?? widget.categoryId ?? rows(widget.menu['categories']).first['id']) as String;
  late final _name = TextEditingController(text: _p?['name'] as String? ?? '');
  late final _description = TextEditingController(text: _p?['description'] as String? ?? '');
  late final _price = TextEditingController(text: money(_p?['priceInCents'] as int?));
  late final _compare = TextEditingController(text: money(_p?['compareAtPriceInCents'] as int?));
  late final _unit = TextEditingController(text: _p?['unit'] as String? ?? 'UN');
  late final _sku = TextEditingController(text: _p?['sku'] as String? ?? '');
  late final _barcode = TextEditingController(text: _p?['barcode'] as String? ?? '');
  late String? _image = _p?['imageUrl'] as String?;
  late bool _available = _p?['isAvailable'] as bool? ?? true;

  late final _groups = [
    for (final g in rows(_p?['optionGroups']))
      _Group(
        name: g['name'] as String,
        min: '${g['minSelections']}',
        max: '${g['maxSelections']}',
        required: g['isRequired'] == true,
        options: [
          for (final o in rows(g['options'])) _Option(name: o['name'] as String, price: money(o['priceInCents'] as int), available: o['isAvailable'] == true),
        ],
      ),
  ];
  bool _groupsChanged = false;

  late final _combo = <String, int>{for (final part in rows(_p?['comboParts'])) part['menuItemId'] as String: part['quantity'] as int};
  bool _comboChanged = false;

  late final _recipe = <String, String>{};
  bool _recipeLoaded = false;

  late final _tax = <String, String>{
    'ncm': '${widget.tax?['ncm'] ?? ''}',
    'cfop': '${widget.tax?['cfop'] ?? '5102'}',
    'cest': '${widget.tax?['cest'] ?? ''}',
    'icmsCst': '${widget.tax?['icmsCst'] ?? taxDefaults(widget.regime).icms}',
    'icmsRate': qty(widget.tax?['icmsRate'] as num?),
    'pisCofinsCst': '${widget.tax?['pisCofinsCst'] ?? taxDefaults(widget.regime).pisCofins}',
    'pisRate': widget.tax?['pisRate'] == null ? taxDefaults(widget.regime).pis : qty(widget.tax!['pisRate'] as num),
    'cofinsRate': widget.tax?['cofinsRate'] == null ? taxDefaults(widget.regime).cofins : qty(widget.tax!['cofinsRate'] as num),
  };

  bool _busy = false;

  /// Redraws the tax fields after a barcode lookup fills them.
  int _lookups = 0;

  bool get _hasStock => !widget.menuOnly && widget.panel.has('estoque');
  bool get _hasTax => !widget.menuOnly && widget.panel.has('fiscal_nfce');

  @override
  void initState() {
    super.initState();
    if (_p == null) {
      _recipeLoaded = true;
    } else if (_hasStock) {
      widget.panel
          .list('/api/admin/items/${_p['id']}/recipe')
          .then((lines) {
            if (!mounted) return;
            setState(() {
              for (final line in lines) {
                _recipe[line['stockItemId'] as String] = qty(line['quantity'] as num);
              }
              _recipeLoaded = true;
            });
          })
          .catchError((Object _) {});
    }
  }

  @override
  void dispose() {
    for (final controller in [_name, _description, _price, _compare, _unit, _sku, _barcode]) {
      controller.dispose();
    }
    super.dispose();
  }

  String? _clean(TextEditingController controller) => controller.text.trim().isEmpty ? null : controller.text.trim();

  /// Fills only what is empty from the barcode base.
  Future<void> _lookup() async {
    final code = digits(_barcode.text);
    if (code.isEmpty) return toast(context, 'Digite o código de barras primeiro.');
    toast(context, 'Consultando a base de produtos… pode levar até 1 minuto.');
    await attempt(context, () async {
      final found = await widget.panel.api.get('${widget.panel.base}/gtin/$code') as Json;
      if (!mounted) return;
      setState(() {
        if (_name.text.trim().isEmpty) _name.text = '${found['name'] ?? ''}';
        if (_description.text.trim().isEmpty) _description.text = '${found['brand'] ?? ''}';
        if (_tax['ncm']!.isEmpty) _tax['ncm'] = '${found['ncm'] ?? ''}';
        if (_tax['cest']!.isEmpty) _tax['cest'] = '${found['cest'] ?? ''}';
        _image ??= found['imageUrl'] as String?;
        _lookups++;
      });
      final other = found['existingItemId'] != null && found['existingItemId'] != _p?['id'];
      toast(
        context,
        other ? 'Atenção: este código já está no produto "${found['existingItemName']}".' : 'Encontrado: ${found['name']}. Confira e defina o preço.',
      );
    });
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty || toCents(_price.text) <= 0) return toast(context, 'Preencha o nome e o preço.');
    setState(() => _busy = true);
    final body = {
      'categoryId': _category,
      'name': _name.text.trim(),
      'description': _clean(_description),
      'imageUrl': _image,
      'priceInCents': toCents(_price.text),
      'sortOrder': _p?['sortOrder'] ?? 0,
      'isAvailable': _available,
      'optionGroups': _p == null || _groupsChanged ? _groupPayload(_groups) : null,
      'comboLines': _p == null || _comboChanged
          ? [
              for (final e in _combo.entries) {'menuItemId': e.key, 'quantity': e.value},
            ]
          : null,
      'compareAtPriceInCents': toCents(_compare.text) > 0 ? toCents(_compare.text) : null,
      'sku': _clean(_sku),
      'barcode': _clean(_barcode),
      'unit': _clean(_unit),
    };
    final saved = await attempt(context, () async {
      final item =
          (_p == null ? await widget.panel.api.post('${widget.panel.base}/items', body) : await widget.panel.api.put('/api/admin/items/${_p['id']}', body))
              as Json;
      if (_hasStock && _recipeLoaded) {
        await widget.panel.api.put('/api/admin/items/${item['id']}/recipe', [
          for (final e in _recipe.entries)
            if (toDecimal(e.value) > 0) {'stockItemId': e.key, 'quantity': toDecimal(e.value)},
        ]);
      }
      if (_hasTax && _tax['ncm']!.trim().isNotEmpty) {
        await widget.panel.api.put('${widget.panel.base}/fiscal/products/${item['id']}', {
          'ncm': _tax['ncm']!.trim(),
          'cfop': _tax['cfop']!.trim(),
          'cest': _tax['cest']!.trim().isEmpty ? null : _tax['cest']!.trim(),
          'icmsCst': _tax['icmsCst'],
          'icmsRate': toDecimal(_tax['icmsRate']),
          'pisCofinsCst': _tax['pisCofinsCst'],
          'pisRate': toDecimal(_tax['pisRate']),
          'cofinsRate': toDecimal(_tax['cofinsRate']),
        });
      }
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (saved) Navigator.pop(context);
  }

  Widget _field(TextEditingController controller, String label, {bool money = false, int lines = 1, int? max, String? help}) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: controller,
      maxLines: lines,
      maxLength: max,
      keyboardType: money ? const TextInputType.numberWithOptions(decimal: true) : null,
      decoration: InputDecoration(labelText: label, prefixText: money ? 'R\$ ' : null, helperText: help, helperMaxLines: 2),
      onChanged: money ? (_) => setState(() {}) : null,
    ),
  );

  Widget _taxField(String key, String label) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      key: ValueKey('$key$_lookups'),
      initialValue: _tax[key],
      decoration: InputDecoration(labelText: label),
      onChanged: (v) => _tax[key] = v,
    ),
  );

  Widget _taxChoice(String key, String label, Map<String, String> options) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: DropdownButtonFormField<String>(
      initialValue: options.containsKey(_tax[key]) ? _tax[key] : null,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final o in options.entries)
          DropdownMenuItem(
            value: o.key,
            child: Text(o.value, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (v) => _tax[key] = v ?? '',
    ),
  );

  List<Widget> _optionsSection() => [
    for (final group in _groups)
      Card(
        key: ObjectKey(group),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              TextFormField(
                initialValue: group.name,
                decoration: InputDecoration(
                  labelText: 'Nome do grupo (ex.: Tamanho)',
                  suffixIcon: IconButton(
                    tooltip: 'Remover grupo',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => setState(() {
                      _groups.remove(group);
                      _groupsChanged = true;
                    }),
                  ),
                ),
                onChanged: (v) {
                  group.name = v;
                  _groupsChanged = true;
                },
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (final (label, value, set) in [
                    ('Mínimo', group.min, (String v) => group.min = v),
                    ('Máximo', group.max, (String v) => group.max = v),
                  ]) ...[
                    Expanded(
                      child: TextFormField(
                        initialValue: value,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(labelText: label),
                        onChanged: (v) {
                          set(v);
                          _groupsChanged = true;
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Escolha obrigatória'),
                value: group.required,
                onChanged: (on) => setState(() {
                  group.required = on;
                  _groupsChanged = true;
                }),
              ),
              for (final option in group.options)
                Padding(
                  key: ObjectKey(option),
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextFormField(
                          initialValue: option.name,
                          decoration: const InputDecoration(labelText: 'Opção'),
                          onChanged: (v) {
                            option.name = v;
                            _groupsChanged = true;
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: TextFormField(
                          initialValue: option.price,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: '+ R\$'),
                          onChanged: (v) {
                            option.price = v;
                            _groupsChanged = true;
                          },
                        ),
                      ),
                      Checkbox(
                        value: option.available,
                        onChanged: (on) => setState(() {
                          option.available = on ?? true;
                          _groupsChanged = true;
                        }),
                      ),
                      IconButton(
                        tooltip: 'Remover opção',
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(() {
                          group.options.remove(option);
                          _groupsChanged = true;
                        }),
                      ),
                    ],
                  ),
                ),
              TextButton.icon(onPressed: () => setState(() => group.options.add(_Option())), icon: const Icon(Icons.add), label: const Text('Opção')),
            ],
          ),
        ),
      ),
    OutlinedButton.icon(onPressed: () => setState(() => _groups.add(_Group())), icon: const Icon(Icons.add), label: const Text('Grupo de opções')),
  ];

  /// Items with a quantity each, picked from a list: combo parts and recipe lines.
  List<Widget> _picked<T>(
    Map<String, T> chosen,
    List<Json> source,
    String Function(Json) label,
    String add,
    T first,
    T Function(String) parse,
    VoidCallback changed,
  ) => [
    for (final id in chosen.keys.toList())
      Padding(
        key: ValueKey('$add$id'),
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: [
            Expanded(child: Text(source.where((s) => s['id'] == id).map(label).firstOrNull ?? 'Item removido')),
            SizedBox(
              width: 90,
              child: TextFormField(
                initialValue: '${chosen[id]}',
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Qtd'),
                onChanged: (v) {
                  chosen[id] = parse(v);
                  changed();
                },
              ),
            ),
            IconButton(
              tooltip: 'Tirar',
              icon: const Icon(Icons.close),
              onPressed: () => setState(() {
                chosen.remove(id);
                changed();
              }),
            ),
          ],
        ),
      ),
    DropdownButtonFormField<String>(
      key: ValueKey('$add${chosen.length}'),
      isExpanded: true,
      decoration: InputDecoration(labelText: add),
      items: [for (final s in source.where((s) => !chosen.containsKey(s['id']))) DropdownMenuItem(value: s['id'] as String, child: Text(label(s)))],
      onChanged: (id) {
        if (id == null) return;
        setState(() {
          chosen[id] = first;
          changed();
        });
      },
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final categories = rows(widget.menu['categories']);
    final others = [
      for (final c in categories)
        for (final i in rows(c['items']))
          if (i['id'] != _p?['id'] && rows(i['comboParts']).isEmpty) i,
    ];
    final cost = _recipe.entries.fold<double>(
      0,
      (total, e) => total + toDecimal(e.value) * ((widget.stock.where((s) => s['id'] == e.key).firstOrNull?['averageCostInCents'] as num?) ?? 0),
    );
    final price = toCents(_price.text);
    Widget section(String title, List<Widget> children, {bool open = false}) => Card(
      child: ExpansionTile(
        title: Text(title),
        initiallyExpanded: open,
        maintainState: true,
        childrenPadding: const EdgeInsets.all(12),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );

    return Scaffold(
      appBar: AppBar(title: Text(_p == null ? 'Novo produto' : 'Editar produto')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _field(_name, 'Nome *', max: 120),
            _field(_price, 'Preço de venda *', money: true),
            DropdownButtonFormField<String>(
              initialValue: _category,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Categoria'),
              items: [for (final c in categories) DropdownMenuItem(value: c['id'] as String, child: Text('${c['name']}'))],
              onChanged: (v) => _category = v ?? _category,
            ),
            const SizedBox(height: 12),
            _field(_description, 'Descrição', lines: 3, max: 500),
            if (_image != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Image.network(_image!, height: 160, fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox()),
              ),
            OutlinedButton.icon(
              onPressed: () async {
                final url = await sendPhoto(context, widget.panel);
                if (url != null && mounted) setState(() => _image = url);
              },
              icon: const Icon(Icons.add_a_photo_outlined),
              label: Text(_image == null ? 'Colocar foto' : 'Trocar foto'),
            ),
            TextButton.icon(
              onPressed: () async {
                final url = await openPage<String>(context, PhotoSearchPage(widget.panel, _name.text));
                if (url != null && mounted) setState(() => _image = url);
              },
              icon: const Icon(Icons.image_search),
              label: const Text('Buscar foto real'),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Disponível para venda'),
              value: _available,
              onChanged: (on) => setState(() => _available = on),
            ),
            section('Promoção e códigos', [
              _field(_compare, 'Promoção: preço "de"', money: true, help: 'Vazio = sem promoção.'),
              _field(_unit, 'Unidade', max: 6),
              _field(_sku, 'Código interno (SKU)', max: 30),
              _field(_barcode, 'Código de barras (EAN)', max: 14),
              OutlinedButton.icon(onPressed: _lookup, icon: const Icon(Icons.search), label: const Text('Buscar pelo código de barras')),
            ]),
            section('Opções e adicionais', _optionsSection()),
            section('Combo', [
              const Text('Itens que este produto leva. Deixe vazio se não for combo.'),
              const SizedBox(height: 8),
              ..._picked<int>(
                _combo,
                others,
                (i) => '${i['name']}',
                'Adicionar ao combo',
                1,
                (v) => (int.tryParse(v) ?? 1).clamp(1, 20),
                () => _comboChanged = true,
              ),
            ]),
            if (_hasStock)
              section('Ficha técnica (baixa de estoque)', [
                ..._picked<String>(_recipe, widget.stock, (s) => '${s['name']} (${s['unit']})', 'Adicionar insumo', '1', (v) => v, () => setState(() {})),
                if (cost > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Numbers([
                      ('Custo', brl(cost)),
                      ('Margem', price <= 0 ? '—' : '${((price - cost) / price * 100).toStringAsFixed(1).replaceAll('.', ',')}%'),
                    ]),
                  ),
              ]),
            if (_hasTax)
              section('Fiscal (preencha com o contador)', [
                _taxField('ncm', 'NCM'),
                _taxField('cfop', 'CFOP'),
                _taxField('cest', 'CEST'),
                _taxChoice('icmsCst', isSimples(widget.regime) ? 'CSOSN' : 'CST ICMS', icmsOptions(widget.regime)),
                _taxField('icmsRate', 'Alíquota ICMS (%)'),
                _taxChoice('pisCofinsCst', 'CST PIS/COFINS', pisCofinsOptions(widget.regime)),
                _taxField('pisRate', 'Alíquota PIS (%)'),
                _taxField('cofinsRate', 'Alíquota COFINS (%)'),
              ]),
            const SizedBox(height: 16),
            FilledButton(onPressed: _busy ? null : _save, child: Text(_busy ? 'Salvando…' : 'Salvar produto')),
          ],
        ),
      ),
    );
  }
}
