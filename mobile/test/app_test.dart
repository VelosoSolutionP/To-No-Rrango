import 'package:flutter_test/flutter_test.dart';
import 'package:tonorango/core/api.dart';
import 'package:tonorango/core/format.dart';
import 'package:tonorango/customer/cart.dart';

Json item({bool available = true}) => {
  'id': 'burger',
  'priceInCents': 2000,
  'isActive': true,
  'isAvailable': available,
  'optionGroups': [
    {
      'name': 'Ponto',
      'isRequired': true,
      'minSelections': 0,
      'maxSelections': 1,
      'options': [
        {'id': 'done', 'name': 'Bem passado', 'priceInCents': 150, 'isAvailable': true},
      ],
    },
  ],
};

void main() {
  test('money is written the Brazilian way', () {
    expect(brl(5), 'R\$ 0,05');
    expect(brl(123456789), 'R\$ 1.234.567,89');
    expect(brl(-250), '- R\$ 2,50');
  });

  test('the store can be opened by link or short name', () {
    expect(storeSlug('https://to-no-rango.velososolution.com.br/menu/acai-do-veloso?x=1'), 'acai-do-veloso');
    expect(storeSlug(' Acai do Veloso '), 'acai-do-veloso');
    expect(storeSlug('Açaí do  Veloso'), 'acai-do-veloso');
    expect(storeSlug('http://outro.com/qualquer'), isNull);
    expect(storeSlug(''), isNull);
  });

  test('each order has one next step', () {
    expect(nextStep('Ready', 'Delivery')!.status, 'OutForDelivery');
    expect(nextStep('Ready', 'Pickup')!.status, 'Delivered');
    expect(nextStep('Delivered', 'Pickup'), isNull);
    expect(canCancel('OutForDelivery'), isFalse);
  });

  test('required choices are asked and priced', () {
    expect(missingChoice(item(), {}), contains('Ponto'));
    expect(missingChoice(item(), {'done'}), isNull);
    final line = CartLine(item: item(), options: [(item()['optionGroups'] as List).first['options'][0] as Json], quantity: 2);
    expect(line.total, 4300);
  });

  test('ordering again skips what left the menu', () {
    final past = <Json>[
      {
        'menuItemId': 'burger',
        'quantity': 3,
        'notes': null,
        'optionIds': ['done'],
      },
      {'menuItemId': 'gone', 'quantity': 1, 'notes': null, 'optionIds': <String>[]},
    ];
    Json menu(Json only) => {
      'categories': [
        {
          'items': [only],
        },
      ],
    };
    expect(reorder(menu(item()), past).single.total, 6450);
    expect(reorder(menu(item(available: false)), past), isEmpty);
  });

  test('server errors become a plain sentence', () {
    expect(problemMessage({'detail': "Informe o nome. (Parameter 'name')"}), 'Informe o nome.');
    expect(
      problemMessage({
        'errors': {
          'a': ['Campo obrigatório'],
        },
      }),
      'Campo obrigatório',
    );
    expect(problemMessage(null), isNull);
  });
}
