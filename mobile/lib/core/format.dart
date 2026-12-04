/// 123456 -> "R$ 1.234,56".
String brl(num cents) {
  final value = cents.round().abs();
  final whole = (value ~/ 100).toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '.');
  return '${cents < 0 ? '- ' : ''}R\$ $whole,${(value % 100).toString().padLeft(2, '0')}';
}

String digits(String value) => value.replaceAll(RegExp(r'\D'), '');

String hourMinute(String? iso) {
  final date = iso == null ? null : DateTime.tryParse(iso)?.toLocal();
  if (date == null) return '';
  String two(int number) => number.toString().padLeft(2, '0');
  return '${two(date.day)}/${two(date.month)} ${two(date.hour)}:${two(date.minute)}';
}

int minutesSince(String? iso) {
  final date = iso == null ? null : DateTime.tryParse(iso);
  return date == null ? 0 : DateTime.now().toUtc().difference(date.toUtc()).inMinutes;
}

/// Accepts the store link pasted from WhatsApp or just its short name.
String? storeSlug(String input) {
  var text = input.trim().toLowerCase();
  if (text.isEmpty) return null;
  final fromLink = RegExp(r'/menu/([a-z0-9-]+)').firstMatch(text);
  if (fromLink != null) return fromLink.group(1);
  const accented = 'áàâãäéèêëíìîïóòôõöúùûüçñ';
  const plain = 'aaaaaeeeeiiiiooooouuuucn';
  text = text.split('').map((c) => accented.contains(c) ? plain[accented.indexOf(c)] : c).join();
  text = text.replaceAll(RegExp(r'\s+'), '-');
  return RegExp(r'^[a-z0-9][a-z0-9-]*$').hasMatch(text) ? text : null;
}

const statusLabels = {
  'Pending': 'Recebido',
  'Confirmed': 'Confirmado',
  'Preparing': 'Em preparo',
  'Ready': 'Pronto',
  'OutForDelivery': 'Saiu para entrega',
  'Delivered': 'Entregue',
  'Cancelled': 'Cancelado',
};

const paymentLabels = {'Cash': 'Dinheiro', 'Pix': 'Pix', 'CardOnDelivery': 'Cartão na entrega', 'Online': 'Cartão ou Pix online'};

const fulfillmentLabels = {'Pickup': 'Retirada', 'Delivery': 'Entrega', 'DineIn': 'No local'};

/// The only next step each order can take, with the words of the button. Null when it is over.
({String status, String label})? nextStep(String status, String fulfillment) => switch (status) {
  'Pending' => (status: 'Confirmed', label: 'Aceitar pedido'),
  'Confirmed' => (status: 'Preparing', label: 'Começar o preparo'),
  'Preparing' => (status: 'Ready', label: 'Marcar como pronto'),
  'Ready' => fulfillment == 'Delivery' ? (status: 'OutForDelivery', label: 'Saiu para entrega') : (status: 'Delivered', label: 'Entregue'),
  'OutForDelivery' => (status: 'Delivered', label: 'Entregue'),
  _ => null,
};

bool canCancel(String status) => const {'Pending', 'Confirmed', 'Preparing', 'Ready'}.contains(status);

bool isOpenOrder(String status) => status != 'Delivered' && status != 'Cancelled';
