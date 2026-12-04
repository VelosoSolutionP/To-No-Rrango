import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/widgets.dart';
import 'kit.dart';
import 'share.dart';

int? daysSince(String? iso) => iso == null ? null : minutesSince(iso) ~/ (60 * 24);

class CustomersPage extends StatelessWidget {
  const CustomersPage(this.panel, {super.key});

  final Panel panel;

  Future<void> _edit(BuildContext context, Json? customer, Future<void> Function() reload) async {
    final saved = await showForm(
      context,
      customer == null ? 'Novo cliente' : 'Cliente',
      [
        Field('name', 'Nome', initial: customer?['name'], required: true),
        if (customer == null) const Field('phone', 'Telefone / WhatsApp', kind: Kind.phone, required: true),
        Field('document', 'CPF ou CNPJ', initial: customer?['document']),
        Field('email', 'E-mail', kind: Kind.email, initial: customer?['email']),
        Field('notes', 'Observações', kind: Kind.multiline, initial: customer?['notes']),
      ],
      (v) {
        final body = {
          'name': v.text('name'),
          'phone': customer?['phone'] ?? v.text('phone'),
          'document': v.text('document'),
          'email': v.text('email'),
          'notes': v.text('notes'),
        };
        return customer == null ? panel.api.post('${panel.base}/customers', body) : panel.api.put('/api/admin/customers/${customer['id']}', body);
      },
    );
    if (saved) await reload();
  }

  Future<void> _actions(BuildContext context, Json c, Future<void> Function() reload) => chooseAction(context, '${c['name']}', [
    (Icons.edit_outlined, 'Editar', () => _edit(context, c, reload)),
    (Icons.chat_outlined, 'Chamar no WhatsApp', () => openWhatsApp('${c['phone']}')),
    if (c['isActive'] == false)
      (
        Icons.power_settings_new,
        'Reativar',
        () async {
          if (await attempt(context, () => panel.api.patch('/api/admin/customers/${c['id']}/active', {'isActive': true}))) await reload();
        },
      )
    else
      (
        Icons.delete_outline,
        (c['ordersCount'] as int) > 0 ? 'Inativar' : 'Excluir',
        () async {
          if (await confirm(context, '${(c['ordersCount'] as int) > 0 ? 'Inativar' : 'Excluir'} ${c['name']}?') && context.mounted) {
            if (await attempt(context, () => panel.api.delete('/api/admin/customers/${c['id']}'))) await reload();
          }
        },
      ),
  ]);

  @override
  Widget build(BuildContext context) => DataPage<List<Json>>(
    title: 'Clientes',
    load: () => panel.list('${panel.base}/customers'),
    fab: (context, data, reload) =>
        FloatingActionButton.extended(onPressed: () => _edit(context, null, reload), icon: const Icon(Icons.add), label: const Text('Cliente')),
    builder: (context, data, reload) {
      final active = data.where((c) => c['isActive'] != false).toList();
      final revenue = active.fold(0, (sum, c) => sum + (c['totalOrderedInCents'] as int));
      return Records(
        items: data,
        empty: 'Os clientes aparecem aqui a cada pedido.',
        onRefresh: reload,
        search: (c) => '${c['name']} ${c['phone']} ${c['document'] ?? ''} ${c['email'] ?? ''}',
        filters: {
          'Recorrentes': (c) => c['isActive'] != false && (c['ordersCount'] as int) > 1,
          'Sumidos (30+ dias)': (c) => c['isActive'] != false && (daysSince(c['lastOrderAt'] as String?) ?? 0) > 30,
          'Inativos': (c) => c['isActive'] == false,
        },
        header: [
          Numbers([
            ('Ativos', '${active.length}'),
            ('Compram de novo', '${active.where((c) => (c['ordersCount'] as int) > 1).length}'),
            ('Total comprado', brl(revenue)),
          ]),
        ],
        tile: (c) => Card(
          child: ListTile(
            title: Text('${c['name']}'),
            subtitle: Text(
              '${c['phone']} · ${c['ordersCount']} pedido(s)${c['lastOrderAt'] == null ? '' : ' · há ${daysSince(c['lastOrderAt'] as String)} dia(s)'}',
            ),
            trailing: amount(c['totalOrderedInCents'] as int),
            onTap: () => _actions(context, c, reload),
          ),
        ),
      );
    },
  );
}

class SuppliersPage extends StatelessWidget {
  const SuppliersPage(this.panel, {super.key});

  final Panel panel;

  Future<void> _edit(BuildContext context, Json? supplier, Future<void> Function() reload) async {
    var data = supplier ?? <String, dynamic>{};
    if (supplier == null) {
      final typed = await askText(context, title: 'Novo fornecedor', label: 'CNPJ (preenche o resto) ou 0 para digitar', confirm: 'Continuar', minLength: 1);
      if (typed == null || !context.mounted) return;
      final cnpj = digits(typed);
      if (cnpj.length == 14) {
        data = {'document': cnpj};
        try {
          final found = await panel.api.get('/api/admin/lookups/cnpj/$cnpj') as Json;
          data = {
            'document': cnpj,
            'name': found['legalName'],
            'tradeName': found['tradeName'],
            'phone': found['phone'],
            'email': found['email'],
            'address': found['address'],
          };
        } catch (_) {
          if (context.mounted) toast(context, 'Não consegui consultar o CNPJ. Preencha à mão.');
        }
      }
    }
    if (!context.mounted) return;
    final saved = await showForm(
      context,
      supplier == null ? 'Novo fornecedor' : 'Fornecedor',
      [
        Field('document', 'CNPJ ou CPF', initial: data['document']),
        Field('name', 'Razão social', initial: data['name'], required: true),
        Field('tradeName', 'Nome fantasia', initial: data['tradeName']),
        Field('phone', 'Telefone', kind: Kind.phone, initial: data['phone']),
        Field('email', 'E-mail', kind: Kind.email, initial: data['email']),
        Field('address', 'Endereço', initial: data['address']),
        if (supplier != null) Field('active', 'Ativo', kind: Kind.toggle, initial: supplier['isActive']),
      ],
      (v) {
        final body = {
          'name': v.text('name'),
          'tradeName': v.text('tradeName'),
          'document': v.text('document'),
          'phone': v.text('phone'),
          'email': v.text('email'),
          'address': v.text('address'),
          'isActive': supplier == null || v.flag('active'),
        };
        return supplier == null ? panel.api.post('${panel.base}/suppliers', body) : panel.api.put('/api/admin/suppliers/${supplier['id']}', body);
      },
    );
    if (saved) await reload();
  }

  @override
  Widget build(BuildContext context) => DataPage<List<Json>>(
    title: 'Fornecedores',
    load: () => panel.list('${panel.base}/suppliers'),
    fab: (context, data, reload) =>
        FloatingActionButton.extended(onPressed: () => _edit(context, null, reload), icon: const Icon(Icons.add), label: const Text('Fornecedor')),
    builder: (context, data, reload) => Records(
      items: data,
      empty: 'Nenhum fornecedor cadastrado.',
      onRefresh: reload,
      search: (s) => '${s['name']} ${s['tradeName'] ?? ''} ${s['document'] ?? ''}',
      filters: {'Inativos': (s) => s['isActive'] != true},
      tile: (s) => Card(
        child: ListTile(
          title: Text('${s['tradeName'] ?? s['name']}'),
          subtitle: Text('${s['phone'] ?? 'sem telefone'}${s['isActive'] == true ? '' : ' · inativo'}'),
          trailing: s['phone'] == null
              ? null
              : IconButton(tooltip: 'WhatsApp', icon: const Icon(Icons.chat_outlined), onPressed: () => openWhatsApp('${s['phone']}')),
          onTap: () => _edit(context, s, reload),
        ),
      ),
    ),
  );
}
