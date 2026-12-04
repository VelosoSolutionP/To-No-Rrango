import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tonorango/admin/kit.dart';
import 'package:tonorango/admin/pos_sale.dart';
import 'package:tonorango/core/api.dart';
import 'package:tonorango/core/theme.dart';

final _menu = <String, dynamic>{
  'establishment': {'id': 's1', 'name': 'Loja', 'slug': 'loja', 'city': 'BH', 'state': 'MG', 'postalCode': '30000000'},
  'categories': [
    {
      'id': 'c1',
      'name': 'Lanches',
      'isActive': true,
      'items': [
        {'id': 'i1', 'categoryId': 'c1', 'name': 'X Salada', 'priceInCents': 1500, 'isActive': true, 'isAvailable': true, 'optionGroups': <dynamic>[]},
      ],
    },
  ],
};

Panel _panel() {
  final api = Api(
    token: 't',
    client: MockClient((request) async {
      final path = request.url.path;
      final body = path.endsWith('checkout-options')
          ? {'pixOnline': false}
          : path.endsWith('customers')
          ? [
              {'id': 'u1', 'name': 'Ana', 'phone': '11900000001', 'isActive': true},
            ]
          : <dynamic>[];
      return http.Response(jsonEncode(body), 200);
    }),
  );
  return Panel(api: api, store: {'id': 's1'}, role: 'Owner', modules: ['pedidos']);
}

void main() {
  testWidgets('the sale can be reviewed and paid', (tester) async {
    tester.view.physicalSize = const Size(400, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: SalePage(panel: _panel(), menu: _menu, mode: SaleMode.counter),
      ),
    );
    await tester.tap(find.text('X Salada'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Ver pedido'));
    await tester.pumpAndSettle();
    expect(find.text('Conferir pedido'), findsOneWidget);
    await tester.scrollUntilVisible(find.textContaining('Receber R\$'), 200, scrollable: find.byType(Scrollable).first);
  });
}
