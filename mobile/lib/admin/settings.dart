import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/widgets.dart';
import 'delivery.dart';
import 'kit.dart';
import 'products.dart';

const _roles = {'Owner': 'Dono', 'Manager': 'Gerente', 'Attendant': 'Atendente', 'Kitchen': 'Cozinha'};
const _days = ['Domingo', 'Segunda', 'Terça', 'Quarta', 'Quinta', 'Sexta', 'Sábado'];

class DayHours {
  DayHours(this.day, {this.open = true, this.from1 = '11:00', this.to1 = '23:00', this.from2 = '', this.to2 = ''});

  final int day;
  bool open;
  String from1;
  String to1;
  String from2;
  String to2;
}

/// Reads "1=11:00-15:00,18:00-23:00;2=..." into one row per day, Monday first.
List<DayHours> parseHours(String? text) {
  final byDay = <int, List<String>>{};
  for (final part in (text ?? '').split(';').where((p) => p.isNotEmpty)) {
    final pieces = part.split('=');
    byDay[int.tryParse(pieces.first) ?? -1] = (pieces.length > 1 ? pieces[1] : '').split(',').where((r) => r.isNotEmpty).toList();
  }
  return [
    for (final day in [1, 2, 3, 4, 5, 6, 0])
      () {
        final ranges = byDay[day] ?? [];
        final first = ranges.isEmpty ? ['11:00', '23:00'] : ranges[0].split('-');
        final second = ranges.length < 2 ? ['', ''] : ranges[1].split('-');
        return DayHours(day, open: text == null || text.isEmpty || ranges.isNotEmpty, from1: first[0], to1: first.last, from2: second[0], to2: second.last);
      }(),
  ];
}

String? serializeHours(List<DayHours> days) {
  final parts = [
    for (final d in days)
      if (d.open && d.from1.isNotEmpty && d.to1.isNotEmpty)
        '${d.day}=${d.from1}-${d.to1}${d.from2.isNotEmpty && d.to2.isNotEmpty ? ',${d.from2}-${d.to2}' : ''}',
  ];
  return parts.isEmpty ? null : parts.join(';');
}

class SettingsPage extends StatelessWidget {
  const SettingsPage(this.panel, {super.key});

  final Panel panel;

  Future<void> _payments(BuildContext context) async {
    Json? current;
    if (!await attempt(context, () async => current = await panel.api.get('${panel.base}/payment-settings') as Json) || !context.mounted) return;
    final s = current!;
    await showForm(
      context,
      'Pagamentos online',
      [
        Field('token', s['hasAccessToken'] == true ? 'Access Token (já salvo; preencha para trocar)' : 'Access Token', kind: Kind.password),
        Field('publicKey', 'Public Key (para cartão)', initial: s['publicKey']),
        Field('secret', s['hasWebhookSecret'] == true ? 'Assinatura do webhook (já salva)' : 'Assinatura do webhook', kind: Kind.password),
        Field('pix', 'Aceitar Pix online', kind: Kind.toggle, initial: s['isPixEnabled']),
        Field('card', 'Aceitar cartão online', kind: Kind.toggle, initial: s['isCardEnabled']),
      ],
      (v) => panel.api.put('${panel.base}/payment-settings', {
        'accessToken': v.text('token'),
        'webhookSecret': v.text('secret'),
        'publicKey': v.text('publicKey'),
        'isPixEnabled': v.flag('pix'),
        'isCardEnabled': v.flag('card'),
      }),
      header: s['usesPlatformAccount'] == true
          ? const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Text('Pix e cartão já funcionam pela conta da Veloso Solution. Preencha só para receber na conta da loja.'),
            )
          : null,
    );
  }

  Future<void> _pin(BuildContext context) async {
    await showForm(
      context,
      'Senha do gerente',
      const [Field('pin', 'Nova senha (4 a 8 números; vazio remove)', kind: Kind.password), Field('again', 'Repita a senha', kind: Kind.password)],
      (v) async {
        if (v.text('pin') != v.text('again')) throw ApiException('As duas senhas não batem.');
        await panel.api.put('${panel.base}/manager-pin', {'pin': v.text('pin') ?? ''});
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget row(IconData icon, String title, String subtitle, VoidCallback tap) => Card(
      child: ListTile(leading: Icon(icon), title: Text(title), subtitle: Text(subtitle), trailing: const Icon(Icons.chevron_right), onTap: tap),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Configurações')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          row(Icons.storefront, 'Empresa', 'Nome, fotos, cores, entrega e horário', () => openPage<void>(context, CompanyPage(panel))),
          row(Icons.map_outlined, 'Bairros e taxas', 'Onde a loja entrega e quanto cobra', () => openPage<void>(context, ZonesPage(panel))),
          if (panel.has('pagamentos')) row(Icons.credit_card, 'Pagamentos online', 'Pix e cartão pelo Mercado Pago', () => _payments(context)),
          row(Icons.password, 'Senha do gerente', 'Pedida para mexer num pedido fechado', () => _pin(context)),
          if (panel.role == 'Owner')
            row(Icons.group_outlined, 'Usuários e permissões', 'Quem acessa o sistema', () => openPage<void>(context, UsersPage(panel))),
        ],
      ),
    );
  }
}

class UsersPage extends StatelessWidget {
  const UsersPage(this.panel, {super.key});

  final Panel panel;

  @override
  Widget build(BuildContext context) => DataPage<List<Json>>(
    title: 'Usuários',
    load: () => panel.list('/api/admin/users'),
    fab: (context, data, reload) => FloatingActionButton.extended(
      onPressed: () async {
        final saved = await showForm(
          context,
          'Novo usuário',
          const [
            Field('name', 'Nome', required: true),
            Field('email', 'E-mail', kind: Kind.email, required: true),
            Field('password', 'Senha inicial (8 ou mais)', kind: Kind.password, required: true),
            Field('role', 'Perfil', kind: Kind.choice, options: _roles, initial: 'Attendant'),
          ],
          (v) => panel.api.post('/api/admin/users', {'name': v.text('name'), 'email': v.text('email'), 'password': v.text('password'), 'role': v.text('role')}),
        );
        if (saved) await reload();
      },
      icon: const Icon(Icons.person_add),
      label: const Text('Usuário'),
    ),
    builder: (context, data, reload) => Records(
      items: data,
      empty: 'Nenhum usuário.',
      onRefresh: reload,
      tile: (u) => SwitchListTile(
        title: Text('${u['name']} · ${_roles[u['role']]}'),
        subtitle: Text('${u['email']}'),
        value: u['isActive'] == true,
        onChanged: (on) async {
          if (!await confirm(context, '${on ? 'Ativar' : 'Desativar'} ${u['name']}?') || !context.mounted) return;
          if (await attempt(context, () => panel.api.patch('/api/admin/users/${u['id']}/active', {'isActive': on}))) await reload();
        },
      ),
    ),
  );
}

class CompanyPage extends StatefulWidget {
  const CompanyPage(this.panel, {super.key});

  final Panel panel;

  @override
  State<CompanyPage> createState() => _CompanyPageState();
}

class _CompanyPageState extends State<CompanyPage> {
  Json? _data;
  Object? _error;
  late final Map<String, String> _text;
  late List<DayHours> _hours;
  bool _alwaysOpen = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    widget.panel
        .list('/api/admin/establishments')
        .then((list) {
          if (!mounted) return;
          final store = list.firstWhere((s) => s['id'] == widget.panel.storeId);
          setState(() {
            _data = Map.of(store);
            _text = {
              for (final k in ['name', 'description', 'phone', 'whatsApp', 'addressLine', 'city', 'state', 'postalCode', 'primaryColor', 'secondaryColor'])
                k: '${store[k] ?? ''}',
              'deliveryFee': money(store['deliveryFeeInCents'] as int),
              'minimum': money(store['minimumOrderInCents'] as int),
            };
            _hours = parseHours(store['openingHours'] as String?);
            _alwaysOpen = store['openingHours'] == null;
          });
        })
        .catchError((Object error) {
          if (mounted) setState(() => _error = error);
        });
  }

  String? _value(String key) => _text[key]!.trim().isEmpty ? null : _text[key]!.trim();

  Future<void> _save() async {
    final d = _data!;
    setState(() => _busy = true);
    await attempt(
      context,
      () => widget.panel.api.put('/api/admin/establishments/${widget.panel.storeId}', {
        for (final k in ['name', 'description', 'phone', 'whatsApp', 'addressLine', 'city', 'state', 'postalCode', 'primaryColor', 'secondaryColor'])
          k: _value(k),
        'logoUrl': d['logoUrl'],
        'coverUrl': d['coverUrl'],
        'timeZone': d['timeZone'],
        'isActive': d['isActive'],
        'isPickupEnabled': d['isPickupEnabled'],
        'isDeliveryEnabled': d['isDeliveryEnabled'],
        'isDineInEnabled': d['isDineInEnabled'],
        'deliveryFeeInCents': toCents(_text['deliveryFee']),
        'minimumOrderInCents': toCents(_text['minimum']),
        'openingHours': _alwaysOpen ? null : serializeHours(_hours),
        'acceptsOrdersWhenClosed': d['acceptsOrdersWhenClosed'],
      }),
      'Salvo.',
    );
    if (mounted) setState(() => _busy = false);
  }

  Widget _input(String key, String label, {TextInputType? type, String? help}) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      initialValue: _text[key],
      keyboardType: type,
      decoration: InputDecoration(labelText: label, helperText: help),
      onChanged: (v) => _text[key] = v,
    ),
  );

  Widget _switch(String key, String label) =>
      SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(label), value: _data![key] == true, onChanged: (v) => setState(() => _data![key] = v));

  Widget _photo(String key, String label) => OutlinedButton.icon(
    onPressed: () async {
      final url = await sendPhoto(context, widget.panel);
      if (url != null && mounted) {
        setState(() => _data![key] = url);
        toast(context, 'Foto enviada. Toque em Salvar.');
      }
    },
    icon: const Icon(Icons.add_a_photo_outlined),
    label: Text('${_data![key] == null ? 'Colocar' : 'Trocar'} $label'),
  );

  Widget _time(String label, String value, ValueChanged<String> set) => Expanded(
    child: Padding(
      padding: const EdgeInsets.all(2),
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40), padding: EdgeInsets.zero),
        onPressed: () async {
          final parts = value.split(':');
          final picked = await showTimePicker(
            context: context,
            initialTime: TimeOfDay(hour: int.tryParse(parts.first) ?? 11, minute: int.tryParse(parts.last) ?? 0),
          );
          if (picked != null) setState(() => set('${'${picked.hour}'.padLeft(2, '0')}:${'${picked.minute}'.padLeft(2, '0')}'));
        },
        child: Text(value.isEmpty ? label : value),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Empresa')),
    body: _data == null
        ? Center(child: _error == null ? const CircularProgressIndicator() : Text('$_error'))
        : SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _input('name', 'Nome da loja'),
                _input('description', 'Descrição'),
                _photo('logoUrl', 'logo'),
                _photo('coverUrl', 'foto de capa'),
                const SizedBox(height: 12),
                _input('phone', 'Telefone', type: TextInputType.phone),
                _input('whatsApp', 'WhatsApp', type: TextInputType.phone),
                _input('addressLine', 'Endereço'),
                _input('city', 'Cidade'),
                _input('state', 'UF'),
                _input('postalCode', 'CEP', type: TextInputType.number),
                _input('primaryColor', 'Cor principal', help: 'Formato #RRGGBB'),
                _input('secondaryColor', 'Cor de destaque', help: 'Formato #RRGGBB'),
                const Heading('Atendimento'),
                _switch('isActive', 'Loja ativa'),
                _switch('isPickupEnabled', 'Retirada'),
                _switch('isDeliveryEnabled', 'Entrega'),
                _switch('isDineInEnabled', 'No local'),
                _input('deliveryFee', 'Taxa de entrega (R\$)', type: const TextInputType.numberWithOptions(decimal: true)),
                _input('minimum', 'Pedido mínimo (R\$)', type: const TextInputType.numberWithOptions(decimal: true)),
                const Heading('Horário de funcionamento'),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Aberto o tempo todo'),
                  value: _alwaysOpen,
                  onChanged: (v) => setState(() => _alwaysOpen = v),
                ),
                if (!_alwaysOpen)
                  for (final d in _hours) ...[
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(_days[d.day]),
                      value: d.open,
                      onChanged: (v) => setState(() => d.open = v ?? false),
                    ),
                    if (d.open)
                      Row(
                        children: [
                          _time('abre', d.from1, (v) => d.from1 = v),
                          _time('fecha', d.to1, (v) => d.to1 = v),
                          _time('reabre', d.from2, (v) => d.from2 = v),
                          _time('fecha', d.to2, (v) => d.to2 = v),
                        ],
                      ),
                  ],
                _switch('acceptsOrdersWhenClosed', 'Aceitar pedidos com a loja fechada (ficam agendados)'),
                const SizedBox(height: 12),
                FilledButton(onPressed: _busy ? null : _save, child: const Text('Salvar')),
              ],
            ),
          ),
  );
}
