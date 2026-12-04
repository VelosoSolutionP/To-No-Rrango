/// Notes going out and coming in: NFC-e and NF-e of orders, received, avulsa and service notes.
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/widgets.dart';
import 'danfe.dart';
import 'fiscal.dart';
import 'inventory.dart';
import 'kit.dart';
import 'share.dart';
import 'tax_codes.dart';

const _status = {
  'Processing': 'Sem resposta',
  'Authorized': 'Autorizada',
  'Rejected': 'Rejeitada',
  'Cancelled': 'Cancelada',
  'Contingency': 'Contingência (enviar em 24 h)',
};

Future<void> _danfe(BuildContext context, Panel panel, String path, String name, {bool cancelled = false, bool test = false}) => attempt(context, () async {
  final file = await panel.api.get(path) as Json;
  await shareBytes(await danfePdf(file['xml'] as String, cancelled: cancelled, homologation: test), '$name.pdf', 'application/pdf');
});

Future<void> _xml(BuildContext context, Panel panel, String path) => attempt(context, () async {
  final file = await panel.api.get(path) as Json;
  await shareText(file['xml'] as String, file['fileName'] as String, 'application/xml');
});

List<Field> _address(Json? from, {bool required = true}) => [
  Field('street', 'Rua', required: required, initial: from?['street']),
  Field('number', 'Número', required: required, initial: from?['number']),
  Field('district', 'Bairro', required: required, initial: from?['district']),
  Field('city', 'Cidade', required: required, initial: from?['city']),
  Field('state', 'UF', required: required, initial: from?['state']),
  Field('cityIbgeCode', 'Código IBGE do município', kind: Kind.integer, required: required, initial: from?['cityIbgeCode']),
  Field('postalCode', 'CEP', kind: Kind.integer, required: required, initial: from?['postalCode']),
];

typedef _Issue = ({Json overview, Json dfe});

class IssuePage extends StatelessWidget {
  const IssuePage(this.panel, {super.key});

  final Panel panel;

  String get _base => '${panel.base}/fiscal';

  Future<void> _nfe(BuildContext context, Json order, Json? profile, Future<void> Function() reload) async {
    final saved = await showForm(
      context,
      'NF-e do pedido ${order['code']}',
      [
        const Field('document', 'CPF ou CNPJ', kind: Kind.integer, required: true),
        Field('name', 'Nome / razão social', required: true, initial: order['customerName']),
        const Field('stateRegistration', 'Inscrição estadual (se contribuinte)'),
        ..._address({'city': profile?['city'], 'state': profile?['state'], 'cityIbgeCode': profile?['cityIbgeCode']}),
        const Field('email', 'E-mail', kind: Kind.email),
      ],
      (v) => panel.api.post('$_base/orders/${order['orderId']}/nfe', {
        for (final k in ['document', 'name', 'stateRegistration', 'street', 'number', 'district', 'cityIbgeCode', 'city', 'state', 'postalCode', 'email'])
          k: v.text(k),
      }),
      save: 'Emitir NF-e',
    );
    if (saved) await reload();
  }

  Future<void> _note(BuildContext context, Json note, bool direct, Future<void> Function() reload) {
    final path = '$_base/documents/${note['id']}';
    final printable = note['hasXml'] == true && const {'Authorized', 'Cancelled', 'Contingency'}.contains(note['status']);
    Future<void> ask(String title, String label, int max, String route, String key) async {
      final text = await askText(context, title: title, label: label, confirm: 'Enviar', minLength: 15);
      if (text == null || !context.mounted) return;
      if (await attempt(context, () => panel.api.post('$path/$route', {key: text.length > max ? text.substring(0, max) : text}))) await reload();
    }

    return chooseAction(context, 'Nota ${note['series']}/${note['number']}', [
      if (printable)
        (
          Icons.picture_as_pdf,
          'DANFE (PDF)',
          () => _danfe(context, panel, '$path/xml', 'danfe-${note['number']}', cancelled: note['status'] == 'Cancelled', test: note['environment'] == 2),
        ),
      if (note['hasXml'] == true) (Icons.code, 'Enviar XML', () => _xml(context, panel, '$path/xml')),
      if (direct && note['status'] == 'Authorized' && note['model'] == 55)
        (Icons.edit_note, 'Carta de correção', () => ask('Carta de correção', 'Não corrige valores, impostos nem destinatário', 1000, 'correction', 'text')),
      if (direct && note['status'] == 'Authorized')
        (
          Icons.cancel_outlined,
          'Cancelar a nota',
          () => ask('Cancelar na SEFAZ (não tem volta)', 'Justificativa (15 letras ou mais)', 255, 'cancel', 'reason'),
        ),
      if (note['message'] != null) (Icons.info_outline, '${note['message']}', () async {}),
    ]);
  }

  @override
  Widget build(BuildContext context) => DataPage<_Issue>(
    title: 'Emitir notas',
    load: () async => (overview: await panel.api.get(_base) as Json, dfe: await panel.api.get('$_base/dfe') as Json),
    builder: (context, data, reload) {
      final overview = data.overview;
      final profile = overview['profile'] as Json?;
      final direct = data.dfe['hasCertificate'] == true;
      final canIssue = (overview['isMonitorConfigured'] == true || direct) && profile != null;
      final pending = rows(overview['pendingOrders']);
      final documents = rows(overview['documents']);
      return RefreshIndicator(
        onRefresh: reload,
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Numbers([
              ('Autorizadas', '${documents.where((d) => d['status'] == 'Authorized').length}'),
              ('Pagos sem nota', '${pending.length}'),
              ('Rejeitadas', '${documents.where((d) => d['status'] == 'Rejected').length}'),
              ('Ambiente', (data.dfe['environment'] ?? overview['environment']) == 1 ? 'Produção' : 'Homologação'),
            ]),
            if (!canIssue)
              const Card(
                child: ListTile(
                  leading: Icon(Icons.warning_amber),
                  title: Text('Para emitir, preencha o emitente e envie o certificado A1 em "Emitente e certificado".'),
                ),
              ),
            const Heading('Pedidos pagos sem nota'),
            if (pending.isEmpty) const Text('Nenhum pedido esperando.'),
            for (final order in pending)
              Card(
                child: ListTile(
                  title: Text('${order['customerName']}'),
                  subtitle: Text('${order['code']}'),
                  trailing: Text(brl(order['totalInCents'] as int)),
                  onTap: !canIssue
                      ? null
                      : () => chooseAction(context, 'Emitir nota', [
                          (
                            Icons.receipt,
                            'NFC-e',
                            () async {
                              if (await attempt(context, () => panel.api.post('$_base/orders/${order['orderId']}/nfce'))) await reload();
                            },
                          ),
                          if (direct) (Icons.description_outlined, 'NF-e (com destinatário)', () => _nfe(context, order, profile, reload)),
                        ]),
                ),
              ),
            const Heading('Notas emitidas'),
            if (documents.isEmpty) const Text('Nenhuma nota emitida.'),
            for (final note in documents)
              Card(
                child: ListTile(
                  title: Text('${note['model'] == 55 ? 'NF-e' : 'NFC-e'} ${note['series']}/${note['number']} · ${_status[note['status']]}'),
                  subtitle: Text('${note['orderCode'] ?? ''}${note['environment'] == 2 ? ' · homologação' : ''}\n${note['message'] ?? ''}'),
                  trailing: Text(brl(note['totalInCents'] as int)),
                  onTap: () => _note(context, note, direct, reload),
                ),
              ),
          ],
        ),
      );
    },
  );
}

class ReceivedPage extends StatelessWidget {
  const ReceivedPage(this.panel, {super.key});

  final Panel panel;

  String get _base => '${panel.base}/fiscal/received';

  @override
  Widget build(BuildContext context) => DataPage<List<Json>>(
    title: 'Notas recebidas',
    load: () => panel.list(_base),
    fab: (context, data, reload) => FloatingActionButton.extended(
      onPressed: () async {
        Json? result;
        if (!await attempt(context, () async => result = await panel.api.post('$_base/sync', {}) as Json) || !context.mounted) return;
        toast(context, '${result!['downloaded']} baixada(s). ${result!['message']}');
        await reload();
      },
      icon: const Icon(Icons.cloud_download),
      label: const Text('Baixar da SEFAZ'),
    ),
    builder: (context, data, reload) => Records(
      items: data,
      empty: 'Nenhuma nota. Precisa do certificado A1; a primeira busca traz os últimos 90 dias.',
      onRefresh: reload,
      search: (n) => '${n['issuerName']} ${n['accessKey']}',
      filters: {'A lançar': (n) => n['status'] != 'Imported'},
      tile: (n) => Card(
        child: ListTile(
          title: Text('${n['issuerName'] ?? n['issuerDocument']}'),
          subtitle: Text(
            '${brDay(n['issuedAt'] as String?)} · ${n['situation'] == 3 ? 'Cancelada pelo emissor' : (n['situation'] == 2 ? 'Denegada' : 'Autorizada')} · ${n['status'] == 'Summary' ? 'só resumo' : (n['status'] == 'Imported' ? 'lançada em Compras' : 'XML completo')}',
          ),
          trailing: Text(brl(n['totalInCents'] as int)),
          onTap: n['hasXml'] != true
              ? () => copy(context, '${n['accessKey']}')
              : () => chooseAction(context, '${n['issuerName']}', [
                  (Icons.picture_as_pdf, 'DANFE (PDF)', () => _danfe(context, panel, '$_base/${n['id']}/xml', 'danfe', cancelled: n['situation'] == 3)),
                  (Icons.code, 'Enviar XML', () => _xml(context, panel, '$_base/${n['id']}/xml')),
                  if (n['status'] != 'Imported' && n['situation'] == 1)
                    (
                      Icons.add_shopping_cart,
                      'Lançar no estoque',
                      () async {
                        await attempt(context, () async {
                          final file = await panel.api.get('$_base/${n['id']}/xml') as Json;
                          final items = await panel.list('${panel.base}/stock-items');
                          if (!context.mounted) return;
                          final saved = await openPage<bool>(context, PurchasePage(panel, items, xml: file['xml'] as String));
                          if (saved == true) await panel.api.post('$_base/${n['id']}/imported', {});
                        });
                        await reload();
                      },
                    ),
                ]),
        ),
      ),
    ),
  );
}

class ManualNotePage extends StatefulWidget {
  const ManualNotePage(this.panel, {super.key});

  final Panel panel;

  @override
  State<ManualNotePage> createState() => _ManualNotePageState();
}

const _purposes = {
  4: ('Devolução', 'DEVOLUCAO DE COMPRA PARA COMERCIALIZACAO', false),
  3: ('Ajuste', 'AJUSTE DE ICMS', true),
  2: ('Complementar', 'COMPLEMENTO DE VALOR', false),
};

class _ManualNotePageState extends State<ManualNotePage> {
  int _purpose = 4;
  bool _entry = false;
  String? _regime;
  Json _recipient = {};
  final List<Json> _lines = [];

  @override
  void initState() {
    super.initState();
    widget.panel.api
        .get('${widget.panel.base}/fiscal')
        .then((overview) {
          if (mounted) setState(() => _regime = ((overview as Json)['profile'] as Json?)?['taxRegime'] as String?);
        })
        .catchError((Object _) {});
  }

  Future<void> _findRecipient() async {
    final typed = await askText(context, title: 'Destinatário', label: 'CNPJ ou CPF', confirm: 'Continuar', minLength: 11);
    if (typed == null || !mounted) return;
    var found = <String, dynamic>{..._recipient, 'document': digits(typed)};
    if (digits(typed).length == 14) {
      try {
        final data = await widget.panel.api.get('/api/admin/lookups/cnpj/${digits(typed)}') as Json;
        found = {...found, ...data, 'name': data['legalName'], 'postalCode': digits('${data['postalCode'] ?? ''}'), 'document': digits(typed)};
      } catch (_) {
        if (mounted) toast(context, 'Não consegui consultar o CNPJ. Preencha à mão.');
      }
    }
    if (!mounted) return;
    await showForm(
      context,
      'Destinatário',
      [
        Field('document', 'CNPJ ou CPF', initial: found['document'], required: true),
        Field('name', 'Razão social', initial: found['name'], required: true),
        Field('stateRegistration', 'Inscrição estadual', initial: found['stateRegistration']),
        ..._address(found),
      ],
      (v) async {
        _recipient = {
          for (final k in ['name', 'stateRegistration', 'street', 'number', 'district', 'cityIbgeCode', 'city', 'state']) k: v.text(k),
          'document': digits(v.text('document') ?? ''),
          'postalCode': digits(v.text('postalCode') ?? ''),
          'email': null,
        };
      },
      save: 'Usar',
    );
    if (mounted) setState(() {});
  }

  Future<void> _line([int? index]) async {
    final old = index == null ? null : _lines[index];
    final defaults = taxDefaults(_regime);
    await showForm(
      context,
      'Item',
      [
        Field('description', 'Descrição', initial: old?['description'], required: true),
        Field('quantity', 'Quantidade', kind: Kind.decimal, initial: old == null ? '1' : qty(old['quantity'] as num)),
        Field('total', 'Valor total', kind: Kind.money, initial: money(old?['totalInCents'] as int?), required: true),
        Field('ncm', 'NCM', kind: Kind.integer, initial: old?['ncm'], required: true),
        Field('cfop', 'CFOP', kind: Kind.integer, initial: old?['cfop'], required: true),
        Field(
          'icmsCst',
          isSimples(_regime) ? 'CSOSN' : 'CST ICMS',
          kind: Kind.choice,
          options: icmsOptions(_regime),
          initial: old?['icmsCst'] ?? defaults.icms,
        ),
        Field('icmsRate', 'Alíquota ICMS (%)', kind: Kind.decimal, initial: qty(old?['icmsRate'] as num?)),
        Field('pisCofinsCst', 'CST PIS/COFINS', kind: Kind.choice, options: pisCofinsOptions(_regime), initial: old?['pisCofinsCst'] ?? defaults.pisCofins),
        Field('pisRate', 'Alíquota PIS (%)', kind: Kind.decimal, initial: old == null ? (isSimples(_regime) ? '0' : '1,65') : qty(old['pisRate'] as num)),
        Field(
          'cofinsRate',
          'Alíquota COFINS (%)',
          kind: Kind.decimal,
          initial: old == null ? (isSimples(_regime) ? '0' : '7,6') : qty(old['cofinsRate'] as num),
        ),
      ],
      (v) async {
        final line = <String, dynamic>{
          'code': old?['code'] ?? 'AVULSO',
          'description': v.text('description'),
          'quantity': v.decimal('quantity'),
          'totalInCents': v.cents('total'),
          'ncm': digits(v.text('ncm') ?? ''),
          'cfop': digits(v.text('cfop') ?? ''),
          'icmsCst': v.text('icmsCst'),
          'icmsRate': v.decimal('icmsRate'),
          'pisCofinsCst': v.text('pisCofinsCst'),
          'pisRate': v.decimal('pisRate'),
          'cofinsRate': v.decimal('cofinsRate'),
        };
        index == null ? _lines.add(line) : _lines[index] = line;
      },
      save: 'Usar',
    );
    if (mounted) setState(() {});
  }

  Future<void> _issue() async {
    if (_recipient.isEmpty || _lines.isEmpty) return toast(context, 'Informe o destinatário e ao menos um item.');
    final preset = _purposes[_purpose]!;
    final saved = await showForm(
      context,
      'Emitir ${preset.$1.toLowerCase()}',
      [
        Field('nature', 'Natureza da operação', initial: preset.$2, required: true),
        Field(
          'key',
          _purpose == 3 ? 'Chave da nota de origem (opcional)' : 'Chave da nota de origem (44 números)',
          kind: Kind.integer,
          required: _purpose != 3,
        ),
        const Field('info', 'Informações complementares', kind: Kind.multiline),
      ],
      (v) async {
        final note = await widget.panel.api.post('${widget.panel.base}/fiscal/manual-notes', {
          'purpose': _purpose,
          'nature': v.text('nature'),
          'isEntry': _entry,
          'referencedKey': v.text('key') == null ? null : digits(v.text('key')!),
          'recipient': _recipient,
          'lines': _lines,
          'additionalInfo': v.text('info'),
        }) as Json;
        if (note['status'] != 'Authorized') throw ApiException('NF-e ${note['number']}: ${note['message'] ?? note['status']}');
      },
      save: 'Emitir NF-e',
    );
    if (saved && mounted) {
      toast(context, 'NF-e autorizada.');
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Devolução e ajuste')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 8,
          children: [
            for (final p in _purposes.entries)
              ChoiceChip(
                label: Text(p.value.$1),
                selected: _purpose == p.key,
                onSelected: (_) => setState(() {
                  _purpose = p.key;
                  _entry = p.value.$3;
                }),
              ),
          ],
        ),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Nota de entrada'), value: _entry, onChanged: (v) => setState(() => _entry = v)),
        Card(
          child: ListTile(
            leading: const Icon(Icons.business),
            title: Text(_recipient.isEmpty ? 'Escolher destinatário' : '${_recipient['name']}'),
            subtitle: _recipient.isEmpty ? null : Text('${_recipient['document']}'),
            onTap: _findRecipient,
          ),
        ),
        const Heading('Itens'),
        for (var i = 0; i < _lines.length; i++)
          ListTile(
            title: Text('${_lines[i]['description']}'),
            subtitle: Text('${qty(_lines[i]['quantity'] as num)} · CFOP ${_lines[i]['cfop']}'),
            trailing: IconButton(tooltip: 'Remover', icon: const Icon(Icons.close), onPressed: () => setState(() => _lines.removeAt(i))),
            onTap: () => _line(i),
          ),
        OutlinedButton.icon(onPressed: _line, icon: const Icon(Icons.add), label: const Text('Item')),
        const SizedBox(height: 16),
        FilledButton(onPressed: _issue, child: const Text('Revisar e emitir')),
      ],
    ),
  );
}

const _serviceStatus = {
  'authorized': 'Autorizada',
  'rejected': 'Rejeitada',
  'cancelled': 'Cancelada',
  'contingency': 'Contingência',
  'processing': 'Sem resposta',
};

class ServiceNotesPage extends StatelessWidget {
  const ServiceNotesPage(this.panel, {super.key});

  final Panel panel;

  String get _base => '${panel.base}/fiscal/nfse';

  Future<void> _issue(BuildContext context, Json settings, Future<void> Function() reload) async {
    final regime = settings['taxRegime'] as String?;
    final key = 'nfse-${newKey()}';
    final saved = await showForm(
      context,
      'Emitir NFS-e',
      [
        const Field('document', 'CPF ou CNPJ do tomador', kind: Kind.integer, required: true),
        const Field('name', 'Nome do tomador', required: true),
        const Field('email', 'E-mail', kind: Kind.email),
        const Field('street', 'Rua'),
        const Field('number', 'Número'),
        const Field('district', 'Bairro'),
        const Field('city', 'Cidade (código IBGE)', kind: Kind.integer),
        const Field('cep', 'CEP', kind: Kind.integer),
        const Field('serviceCode', 'Código de tributação nacional (6 números)', kind: Kind.integer, required: true),
        const Field('municipalCode', 'Código municipal (opcional)'),
        const Field('description', 'Descrição do serviço', kind: Kind.multiline, required: true),
        const Field('amount', 'Valor', kind: Kind.money, required: true),
        const Field('rate', 'Alíquota ISS % (vazio = a da cidade)', kind: Kind.decimal),
        if (regime == 'SimplesNacional') const Field('simplesRate', 'Total de tributos do Simples % (a contadora informa)', kind: Kind.decimal),
        const Field('externalId', 'Seu código para esta nota (opcional)'),
        const Field('withheld', 'ISS retido pelo tomador', kind: Kind.toggle),
      ],
      (v) async {
        final note = await panel.api.post(_base, {
          'externalId': v.text('externalId') ?? key.substring(0, key.length > 40 ? 40 : key.length),
          'taker': {
            'document': v.text('document'),
            'name': v.text('name'),
            'email': v.text('email'),
            'street': v.text('street'),
            'number': v.text('number'),
            'district': v.text('district'),
            'cityIbgeCode': v.text('city'),
            'postalCode': v.text('cep'),
          },
          'serviceCode': v.text('serviceCode'),
          'municipalServiceCode': v.text('municipalCode'),
          'description': v.text('description'),
          'amountInCents': v.cents('amount'),
          'issRate': v.text('rate') == null ? null : v.decimal('rate'),
          'issWithheld': v.flag('withheld'),
          'simplesTotalTaxRate': v.text('simplesRate') == null ? null : v.decimal('simplesRate'),
        }) as Json;
        if (note['status'] != 'authorized') throw ApiException('DPS ${note['series']}/${note['number']}: ${note['message'] ?? note['status']}');
      },
      save: 'Emitir',
    );
    if (saved) await reload();
  }

  Future<void> _settings(BuildContext context, Json s, Future<void> Function() reload) async {
    final saved = await showForm(context, 'Configurar NFS-e', [
      Field('im', 'Inscrição municipal', initial: s['municipalRegistration']),
      Field('series', 'Série da DPS', kind: Kind.integer, initial: s['series'], required: true),
      Field('next', 'Próximo número', kind: Kind.integer, initial: s['nextNumber'], required: true),
    ], (v) => panel.api.put('$_base/settings', {'municipalRegistration': v.text('im'), 'series': v.integer('series'), 'nextNumber': v.integer('next')}));
    if (saved) await reload();
  }

  @override
  Widget build(BuildContext context) => DataPage<({Json settings, List<Json> notes})>(
    title: 'NFS-e',
    load: () async => (settings: await panel.api.get('$_base/settings') as Json, notes: await panel.list(_base)),
    actions: (context, data, reload) => [
      IconButton(tooltip: 'Configurar', icon: const Icon(Icons.settings), onPressed: () => _settings(context, data.settings, reload)),
    ],
    fab: (context, data, reload) => data.settings['hasCertificate'] == true
        ? FloatingActionButton.extended(onPressed: () => _issue(context, data.settings, reload), icon: const Icon(Icons.add), label: const Text('Emitir'))
        : null,
    builder: (context, data, reload) => Records(
      items: data.notes,
      empty: 'Nenhuma NFS-e emitida.',
      onRefresh: reload,
      search: (n) => '${n['takerName']} ${n['externalId']}',
      header: [
        Text('Padrão nacional · ${data.settings['environment'] == 1 ? 'produção' : 'homologação, sem valor fiscal'}'),
        if (data.settings['hasCertificate'] != true) const Text('Envie o certificado A1 em "Emitente e certificado" antes de emitir.'),
      ],
      tile: (n) => Card(
        child: ListTile(
          title: Text('${n['series']}/${n['number']} · ${n['takerName']}'),
          subtitle: Text(
            '${_serviceStatus[n['status']]} · ${when(n['createdAt'] as String?)}\n${n['status'] != 'authorized' ? n['message'] ?? '' : n['description']}',
            maxLines: 3,
          ),
          trailing: Text(brl(n['amountInCents'] as int)),
          onTap: () => chooseAction(context, 'NFS-e ${n['series']}/${n['number']}', [
            if (n['danfseUrl'] != null) (Icons.picture_as_pdf, 'Abrir DANFSe', () => openLink('${n['danfseUrl']}')),
            if (n['hasXml'] == true)
              (
                Icons.code,
                'Enviar XML',
                () async {
                  await attempt(context, () async {
                    final bytes = await panel.api.file('$_base/${n['id']}/xml');
                    var content = utf8.decode(bytes);
                    if (content.startsWith('"')) content = jsonDecode(content) as String;
                    await shareText(content, 'nfse-${n['accessKey'] ?? n['number']}.xml', 'application/xml');
                  });
                },
              ),
            if (n['status'] == 'authorized')
              (
                Icons.cancel_outlined,
                'Cancelar',
                () async {
                  final reason = await askText(
                    context,
                    title: 'Cancelar a NFS-e',
                    label: 'Justificativa (15 letras ou mais)',
                    confirm: 'Cancelar NFS-e',
                    minLength: 15,
                  );
                  if (reason == null || !context.mounted) return;
                  if (await attempt(context, () => panel.api.post('$_base/${n['id']}/cancel', {'reason': reason}))) await reload();
                },
              ),
          ]),
        ),
      ),
    ),
  );
}
