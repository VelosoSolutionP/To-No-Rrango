import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/widgets.dart';
import 'cart.dart';

class ItemSheet extends StatefulWidget {
  const ItemSheet({super.key, required this.item});

  final Json item;

  @override
  State<ItemSheet> createState() => _ItemSheetState();
}

class _ItemSheetState extends State<ItemSheet> {
  final _chosen = <String>{};
  String _notes = '';
  String? _warning;
  int _quantity = 1;

  List<Json> get _groups => (widget.item['optionGroups'] as List? ?? []).cast<Json>();

  CartLine get _line => CartLine(
    item: widget.item,
    quantity: _quantity,
    notes: _notes,
    options: [
      for (final group in _groups)
        for (final option in (group['options'] as List).cast<Json>())
          if (_chosen.contains(option['id'])) option,
    ],
  );

  void _toggle(Json group, String id, bool on) {
    final ids = {for (final option in (group['options'] as List).cast<Json>()) option['id'] as String};
    final maximum = group['maxSelections'] as int;
    setState(() {
      _warning = null;
      if (!on) {
        _chosen.remove(id);
      } else if (maximum == 1) {
        _chosen
          ..removeAll(ids)
          ..add(id);
      } else if (maximum > 0 && _chosen.intersection(ids).length >= maximum) {
        _warning = 'Em "${group['name']}" dá para escolher até $maximum.';
      } else {
        _chosen.add(id);
      }
    });
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.all(16),
      children: [
        Text(widget.item['name'] as String, style: Theme.of(context).textTheme.headlineSmall),
        if (widget.item['description'] != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(widget.item['description'] as String)),
        for (final group in _groups) ...[
          const SizedBox(height: 16),
          Text('${group['name']}${group['isRequired'] == true ? ' (obrigatório)' : ''}', style: Theme.of(context).textTheme.titleMedium),
          for (final option in (group['options'] as List).cast<Json>())
            CheckboxListTile(
              value: _chosen.contains(option['id']),
              title: Text(option['name'] as String),
              secondary: (option['priceInCents'] as int) > 0 ? Text('+ ${brl(option['priceInCents'] as int)}') : null,
              onChanged: option['isAvailable'] == true ? (on) => _toggle(group, option['id'] as String, on ?? false) : null,
            ),
        ],
        const SizedBox(height: 12),
        TextField(
          maxLength: 200,
          decoration: const InputDecoration(labelText: 'Alguma observação?'),
          onChanged: (value) => _notes = value,
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton.filledTonal(onPressed: _quantity > 1 ? () => setState(() => _quantity--) : null, icon: const Icon(Icons.remove)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text('$_quantity', style: Theme.of(context).textTheme.titleLarge),
            ),
            IconButton.filledTonal(onPressed: _quantity < 99 ? () => setState(() => _quantity++) : null, icon: const Icon(Icons.add)),
          ],
        ),
        if (_warning != null)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(_warning!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: () {
            final missing = missingChoice(widget.item, _chosen);
            if (missing != null) {
              setState(() => _warning = missing);
              toast(context, missing);
              return;
            }
            Navigator.pop(context, _line);
          },
          child: Text('Adicionar · ${brl(_line.total)}'),
        ),
      ],
    ),
  );
}
