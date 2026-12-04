/// Who issues, with which certificate, how each product is taxed and the monthly files.
library;

import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/widgets.dart';
import 'kit.dart';
import 'share.dart';
import 'tax_codes.dart';

const _regimes = {'LucroPresumido': 'Lucro Presumido', 'LucroReal': 'Lucro Real', 'SimplesNacional': 'Simples Nacional', 'Mei': 'MEI'};

class FiscalSetupPage extends StatelessWidget {
  const FiscalSetupPage(this.panel, {super.key});

  final Panel panel;

  String get _base => '${panel.base}/fiscal';

  Future<void> _profile(BuildContext context, Json? p, Future<void> Function() reload) async {
    final files = panel.has('fiscal_sintegra') || panel.has('fiscal_sped');
    const required = [
      ('legalName', 'Razão social'),
      ('cnpj', 'CNPJ'),
      ('stateRegistration', 'Inscrição estadual'),
      ('street', 'Rua'),
      ('number', 'Número'),
      ('district', 'Bairro'),
      ('city', 'Cidade'),
      ('state', 'UF'),
      ('postalCode', 'CEP'),
      ('cityIbgeCode', 'Código IBGE do município'),
    ];
    const accountant = [
      ('accountantName', 'Contador'),
      ('accountantCpf', 'CPF do contador'),
      ('accountantCrc', 'CRC'),
      ('accountantEmail', 'E-mail do contador'),
      ('spedProfile', 'Perfil do SPED (A, B ou C)'),
    ];
    final saved = await showForm(
      context,
      'Dados do emitente',
      [
        Field('taxRegime', 'Regime tributário', kind: Kind.choice, options: _regimes, initial: p?['taxRegime'] ?? 'SimplesNacional'),
        for (final (key, label) in required) Field(key, label, initial: p?[key], required: true),
        Field('tradeName', 'Nome fantasia', initial: p?['tradeName']),
        Field('series', 'Série', kind: Kind.integer, initial: p?['series'] ?? 1, required: true),
        Field('nextNumber', 'Próximo número', kind: Kind.integer, initial: p?['nextNumber'] ?? 1, required: true),
        if (files)
          for (final (key, label) in accountant) Field(key, label, initial: p?[key]),
      ],
      (v) => panel.api.put('$_base/profile', {
        for (final (key, _) in required) key: v.text(key),
        'tradeName': v.text('tradeName'),
        'series': v.integer('series'),
        'nextNumber': v.integer('nextNumber'),
        'taxRegime': v.text('taxRegime'),
        for (final (key, _) in accountant) key: files ? v.text(key) : p?[key],
      }),
    );
    if (saved) await reload();
  }

  Future<void> _certificate(BuildContext context, Future<void> Function() reload) async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Certificado A1', extensions: ['pfx', 'p12'], mimeTypes: ['application/x-pkcs12']),
      ],
    );
    if (file == null || !context.mounted) return;
    final bytes = await file.readAsBytes();
    if (!context.mounted) return;
    final saved = await showForm(
      context,
      'Certificado ${file.name}',
      const [Field('password', 'Senha do certificado', kind: Kind.password, required: true)],
      (v) => panel.api.post('$_base/certificate', {'pfxBase64': base64Encode(bytes), 'password': v.text('password')}),
      save: 'Enviar',
    );
    if (saved) await reload();
  }

  Future<void> _sefaz(BuildContext context, Json d, Future<void> Function() reload) async {
    final saved = await showForm(
      context,
      'SEFAZ',
      [
        Field(
          'environment',
          'Ambiente',
          kind: Kind.choice,
          options: const {'2': 'Homologação (teste, sem valor fiscal)', '1': 'Produção'},
          initial: d['environment'],
        ),
        Field('cscId', 'ID do CSC (NFC-e)', initial: d['cscId']),
        Field('cscToken', d['hasCscToken'] == true ? 'CSC (vazio mantém o salvo)' : 'CSC (código da SEFAZ)', kind: Kind.password),
        Field('nfeSeries', 'Série da NF-e', kind: Kind.integer, initial: d['nfeSeries'], required: true),
        Field('nfeNextNumber', 'Próximo número da NF-e', kind: Kind.integer, initial: d['nfeNextNumber'], required: true),
      ],
      (v) => panel.api.put('$_base/dfe', {
        'environment': v.integer('environment'),
        'cscId': v.text('cscId'),
        'cscToken': v.text('cscToken'),
        'nfeSeries': v.integer('nfeSeries'),
        'nfeNextNumber': v.integer('nfeNextNumber'),
      }),
    );
    if (saved) await reload();
  }

  @override
  Widget build(BuildContext context) => DataPage<({Json overview, Json dfe})>(
    title: 'Emitente e certificado',
    load: () async => (overview: await panel.api.get(_base) as Json, dfe: await panel.api.get('$_base/dfe') as Json),
    builder: (context, data, reload) {
      final profile = data.overview['profile'] as Json?;
      final dfe = data.dfe;
      final has = dfe['hasCertificate'] == true;
      Widget row(IconData icon, String title, String subtitle, VoidCallback tap) => Card(
        child: ListTile(leading: Icon(icon), title: Text(title), subtitle: Text(subtitle), onTap: tap),
      );
      return ListView(
        padding: const EdgeInsets.all(12),
        children: [
          row(
            Icons.business,
            'Dados do emitente',
            profile == null ? 'Ainda não preenchido' : '${profile['legalName']} · ${_regimes[profile['taxRegime']]}',
            () => _profile(context, profile, reload),
          ),
          row(
            Icons.workspace_premium_outlined,
            has ? 'Trocar certificado' : 'Enviar certificado A1 (.pfx)',
            has ? '${dfe['certificateSubject']}\nVence em ${brDay(dfe['certificateExpiresAt'] as String?)}' : 'Fica guardado criptografado.',
            () => _certificate(context, reload),
          ),
          row(Icons.cloud_outlined, 'SEFAZ e CSC', dfe['environment'] == 1 ? 'Produção' : 'Homologação, sem valor fiscal', () => _sefaz(context, dfe, reload)),
          if (has) ...[
            row(Icons.wifi_tethering, 'Testar comunicação com a SEFAZ', 'Pergunta se está no ar', () async {
              await attempt(context, () async {
                final answer = await panel.api.get('$_base/status?model=65') as Json;
                if (context.mounted) toast(context, '${answer['accepted'] == true ? 'SEFAZ no ar' : 'SEFAZ com problema'}: ${answer['message']}');
              });
            }),
            row(Icons.delete_outline, 'Remover certificado', 'As notas param de sair até enviar outro', () async {
              if (!await confirm(context, 'Remover o certificado desta loja?', yes: 'Remover') || !context.mounted) return;
              if (await attempt(context, () => panel.api.delete('$_base/certificate'))) await reload();
            }),
          ],
          if ((dfe['contingencyPending'] as int? ?? 0) > 0)
            row(Icons.warning_amber, '${dfe['contingencyPending']} NFC-e em contingência', 'Toque para enviar agora (prazo de 24 horas)', () async {
              if (await attempt(context, () => panel.api.post('$_base/contingency/send'))) await reload();
            }),
          const Heading('Ainda não disponível'),
          const Text('A transmissão à SEFAZ ainda não foi homologada com um certificado A1 real. O SPED Contribuições do Lucro Real ainda não é gerado.'),
        ],
      );
    },
  );
}

class ProductTaxPage extends StatelessWidget {
  const ProductTaxPage(this.panel, {super.key});

  final Panel panel;

  Future<void> _edit(BuildContext context, Json p, String? regime, Future<void> Function() reload) async {
    final defaults = taxDefaults(regime);
    final saved = await showForm(
      context,
      '${p['name']}',
      [
        Field('ncm', 'NCM', kind: Kind.integer, initial: p['ncm'], required: true),
        Field('cfop', 'CFOP', kind: Kind.integer, initial: p['cfop'] ?? '5102', required: true),
        Field('cest', 'CEST', kind: Kind.integer, initial: p['cest']),
        Field('icmsCst', isSimples(regime) ? 'CSOSN' : 'CST ICMS', kind: Kind.choice, options: icmsOptions(regime), initial: p['icmsCst'] ?? defaults.icms),
        Field('icmsRate', 'Alíquota ICMS (%)', kind: Kind.decimal, initial: qty(p['icmsRate'] as num?)),
        Field('pisCofinsCst', 'CST PIS/COFINS', kind: Kind.choice, options: pisCofinsOptions(regime), initial: p['pisCofinsCst'] ?? defaults.pisCofins),
        Field('pisRate', 'Alíquota PIS (%)', kind: Kind.decimal, initial: p['pisRate'] == null ? defaults.pis : qty(p['pisRate'] as num)),
        Field('cofinsRate', 'Alíquota COFINS (%)', kind: Kind.decimal, initial: p['cofinsRate'] == null ? defaults.cofins : qty(p['cofinsRate'] as num)),
      ],
      (v) => panel.api.put('${panel.base}/fiscal/products/${p['menuItemId']}', {
        'ncm': v.text('ncm') ?? '',
        'cfop': v.text('cfop') ?? '',
        'cest': v.text('cest'),
        'icmsCst': v.text('icmsCst') ?? '',
        'icmsRate': v.decimal('icmsRate'),
        'pisCofinsCst': v.text('pisCofinsCst') ?? '',
        'pisRate': v.decimal('pisRate'),
        'cofinsRate': v.decimal('cofinsRate'),
      }),
    );
    if (saved) await reload();
  }

  @override
  Widget build(BuildContext context) => DataPage<Json>(
    title: 'Tributação dos produtos',
    load: () async => await panel.api.get('${panel.base}/fiscal') as Json,
    builder: (context, data, reload) {
      final regime = (data['profile'] as Json?)?['taxRegime'] as String?;
      return Records(
        items: rows(data['products']),
        empty: 'Nenhum produto.',
        onRefresh: reload,
        search: (p) => '${p['name']}',
        filters: {'Sem dados': (p) => '${p['ncm'] ?? ''}'.isEmpty},
        header: const [Text('Preencha com o seu contador. Produto sem esses dados não entra em nota.')],
        tile: (p) => ListTile(
          title: Text('${p['name']}'),
          subtitle: Text('${p['ncm'] ?? ''}'.isEmpty ? 'Falta preencher' : 'NCM ${p['ncm']} · CFOP ${p['cfop']} · ${p['icmsCst']}'),
          onTap: () => _edit(context, p, regime, reload),
        ),
      );
    },
  );
}

class DutiesPage extends StatefulWidget {
  const DutiesPage(this.panel, {super.key});

  final Panel panel;

  @override
  State<DutiesPage> createState() => _DutiesPageState();
}

class _DutiesPageState extends State<DutiesPage> {
  List<String> _warnings = [];

  String get _base => '${widget.panel.base}/fiscal';

  Future<void> _file(BuildContext context, String route, String title, bool sped) async {
    final last = DateTime(DateTime.now().year, DateTime.now().month - 1);
    await showForm(
      context,
      title,
      [
        Field('year', 'Ano', kind: Kind.integer, initial: last.year, required: true),
        Field('month', 'Mês (1 a 12)', kind: Kind.integer, initial: last.month, required: true),
        if (sped) ...const [
          Field('credit', 'Saldo credor anterior de ICMS', kind: Kind.money),
          Field('revenue', 'Código de receita do ICMS'),
          Field('due', 'Vencimento do ICMS', kind: Kind.date),
        ],
      ],
      (v) async {
        final file = await widget.panel.api.post('$_base/files/$route', {
          'year': v.integer('year'),
          'month': v.integer('month'),
          'previousCreditInCents': v.cents('credit'),
          'revenueCode': v.text('revenue'),
          'dueDate': v.text('due'),
        }) as Json;
        if (mounted) setState(() => _warnings = ['${file['fileName']}: ${file['notes']} nota(s).', ...(file['warnings'] as List).cast<String>()]);
        await shareBytes(base64Decode(file['contentBase64'] as String), file['fileName'] as String, 'text/plain');
      },
      save: 'Gerar',
    );
  }

  @override
  Widget build(BuildContext context) => DataPage<({Json overview, Json dfe})>(
    title: 'Obrigações e inutilização',
    load: () async => (overview: await widget.panel.api.get(_base) as Json, dfe: await widget.panel.api.get('$_base/dfe') as Json),
    builder: (context, data, reload) {
      final regime = (data.overview['profile'] as Json?)?['taxRegime'] as String?;
      final sintegra = widget.panel.has('fiscal_sintegra');
      final sped = widget.panel.has('fiscal_sped');
      Widget row(String title, VoidCallback tap) => Card(
        child: ListTile(leading: const Icon(Icons.description_outlined), title: Text(title), onTap: tap),
      );
      return ListView(
        padding: const EdgeInsets.all(12),
        children: [
          if (regime == null) const Text('Preencha primeiro os dados do emitente.'),
          if (isSimples(regime)) const Text('No Simples e no MEI não há SINTEGRA nem SPED por aqui: o DAS e as declarações ficam com a contadora.'),
          if (regime != null && !isSimples(regime)) ...[
            if (sintegra) row('Gerar SINTEGRA', () => _file(context, 'sintegra', 'SINTEGRA', false)),
            if (sped) row('Gerar SPED Fiscal', () => _file(context, 'efd-icms-ipi', 'SPED Fiscal', true)),
            if (sped && regime == 'LucroPresumido') row('Gerar SPED Contribuições', () => _file(context, 'efd-contribuicoes', 'SPED Contribuições', true)),
          ],
          for (final w in _warnings) Text('• $w'),
          if (data.dfe['hasCertificate'] == true) ...[
            const Heading('Inutilizar numeração'),
            const Text('Para números pulados que nunca serão usados.'),
            FilledButton.tonal(
              onPressed: () async {
                final saved = await showForm(
                  context,
                  'Inutilizar',
                  const [
                    Field('model', 'Modelo', kind: Kind.choice, options: {'65': 'NFC-e (65)', '55': 'NF-e (55)'}),
                    Field('series', 'Série', kind: Kind.integer, initial: 1, required: true),
                    Field('from', 'Do número', kind: Kind.integer, required: true),
                    Field('to', 'Até o número', kind: Kind.integer, required: true),
                    Field('reason', 'Justificativa (15 letras ou mais)', kind: Kind.multiline, required: true),
                  ],
                  (v) => widget.panel.api.post('$_base/number-gaps', {
                    'model': v.integer('model'),
                    'series': v.integer('series'),
                    'fromNumber': v.integer('from'),
                    'toNumber': v.integer('to'),
                    'reason': v.text('reason'),
                  }),
                  save: 'Inutilizar',
                );
                if (saved) await reload();
              },
              child: const Text('Inutilizar faixa'),
            ),
            for (final gap in rows(data.dfe['gaps']))
              ListTile(
                title: Text('${gap['model'] == 55 ? 'NF-e' : 'NFC-e'} série ${gap['series']}: ${gap['fromNumber']} a ${gap['toNumber']}'),
                subtitle: Text(
                  '${gap['status'] == 'Done' ? 'Inutilizada (${gap['protocol']})' : (gap['status'] == 'Rejected' ? 'Recusada' : 'Pendente')} ${gap['message'] ?? ''}',
                ),
              ),
          ],
        ],
      );
    },
  );
}
