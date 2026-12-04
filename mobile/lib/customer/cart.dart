import '../core/api.dart';

class CartLine {
  CartLine({required this.item, required this.options, this.quantity = 1, this.notes = ''});

  final Json item;
  final List<Json> options;
  int quantity;
  String notes;

  int get unitPrice => options.fold(item['priceInCents'] as int, (sum, option) => sum + (option['priceInCents'] as int));
  int get total => unitPrice * quantity;

  Json toRequest() => {
    'menuItemId': item['id'],
    'quantity': quantity,
    'notes': notes.trim().isEmpty ? null : notes.trim(),
    'optionIds': [for (final option in options) option['id']],
  };
}

int subtotalOf(List<CartLine> lines) => lines.fold(0, (sum, line) => sum + line.total);

/// Why the chosen options cannot go in the cart yet, or null when they can.
String? missingChoice(Json item, Set<String> chosen) {
  for (final group in (item['optionGroups'] as List? ?? []).cast<Json>()) {
    final count = (group['options'] as List).where((option) => chosen.contains((option as Json)['id'])).length;
    final minimum = group['isRequired'] == true && (group['minSelections'] as int) < 1 ? 1 : group['minSelections'] as int;
    if (count < minimum) return 'Escolha ${minimum == 1 ? 'uma opção' : '$minimum opções'} em "${group['name']}".';
  }
  return null;
}

/// Rebuilds a past order with today's menu; what left the menu is skipped.
List<CartLine> reorder(Json menu, List<Json> past) {
  final items = {
    for (final category in (menu['categories'] as List).cast<Json>())
      for (final item in (category['items'] as List).cast<Json>()) item['id']: item,
  };
  final lines = <CartLine>[];
  for (final old in past) {
    final item = items[old['menuItemId']];
    if (item == null || item['isAvailable'] != true || item['isActive'] != true) continue;
    final ids = (old['optionIds'] as List).toSet();
    final options = [
      for (final group in (item['optionGroups'] as List? ?? []).cast<Json>())
        for (final option in (group['options'] as List).cast<Json>())
          if (ids.contains(option['id']) && option['isAvailable'] == true) option,
    ];
    if (missingChoice(item, {for (final option in options) option['id'] as String}) != null) continue;
    lines.add(CartLine(item: item, options: options, quantity: old['quantity'] as int, notes: old['notes'] as String? ?? ''));
  }
  return lines;
}
