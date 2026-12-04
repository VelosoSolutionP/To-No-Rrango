/// The accountant's side: review, monthly package, books, history, partners, API and tables.
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/widgets.dart';
import 'fiscal.dart';
import 'kit.dart';
import 'share.dart';

class ReviewPage extends StatelessWidget {
  const ReviewPage(this.panel, {super.key});

  final Panel panel;

  @override
  Widget build(BuildContext context) => DataPage<Json>(
    title: 'Conferência fiscal',
    load: () async => await panel.api.get('${panel.base}/fiscal/review') as Json,
    builder: (context, data, reload) => RefreshIndicator(
      onRefresh: reload,
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          const Text('A conferência aponta pendências e o que fazer. Ela não decide tributação: toda mudança passa pelo contador.'),
          const SizedBox(height: 8),
          Numbers([('Críticos', '${data['critical']}'), ('Atenção', '${data['warnings']}')]),
          if (rows(data['findings']).isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('Nada a apontar agora.')),
          for (final f in rows(data['findings']))
            Card(
              child: ListTile(
                leading: Icon(f['level'] == 'Critical' ? Icons.error : (f['level'] == 'Warning' ? Icons.warning_amber : Icons.info_outline)),
                title: Text('${f['title']}'),
                subtitle: Text('${f['area']}\n${f['detail']}\n→ ${f['action']}'),
              ),
            ),
        ],
      ),
    ),
  );
}

class ClosingPage extends StatelessWidget {
  const ClosingPage(this.panel, {super.key});

  final Panel panel;

  Future<void> _build(BuildContext context) async {
    final last = DateTime(DateTime.now().year, DateTime.now().month - 1);
    await showForm(
      context,
      'Pacote do mês',
      [
        Field('year', 'Ano', kind: Kind.integer, initial: last.year, required: true),
        Field('month', 'Mês (1 a 12)', kind: Kind.integer, initial: last.month, required: true),
      ],
      (v) async {
        final file = await panel.api.post('${panel.base}/fiscal/accountant-package', {'year': v.integer('year'), 'month': v.integer('month')}) as Json;
        await shareBytes(base64Decode(file['contentBase64'] as String), file['fileName'] as String, 'application/zip');
        final warnings = (file['warnings'] as List).join('\n');
        if (context.mounted) toast(context, '${file['issuedNotes']} emitida(s) e ${file['receivedNotes']} recebida(s). $warnings');
      },
      save: 'Montar e enviar',
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Fechamento do mês')),
    body: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Um arquivo .zip com os XMLs emitidos e recebidos, os arquivos digitais do mês (se contratados) e um resumo em planilha. O escritório confere e transmite.',
          ),
          const SizedBox(height: 16),
          FilledButton.icon(onPressed: () => _build(context), icon: const Icon(Icons.folder_zip_outlined), label: const Text('Escolher o mês')),
        ],
      ),
    ),
  );
}

/// Spreadsheet-friendly CSV: semicolon, comma decimals and the mark Excel needs for accents.
String csv(List<List<Object?>> lines) {
  String cell(Object? value) {
    final text = '${value ?? ''}';
    return text.contains(RegExp('[;"\n]')) ? '"${text.replaceAll('"', '""')}"' : text;
  }

  return '﻿${lines.map((l) => l.map(cell).join(';')).join('\r\n')}';
}

class BooksPage extends StatefulWidget {
  const BooksPage(this.panel, {super.key});

  final Panel panel;

  @override
  State<BooksPage> createState() => _BooksPageState();
}

class _BooksPageState extends State<BooksPage> {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month - 1);
  int _credit = 0;

  String get _period => '${_month.year}-${'${_month.month}'.padLeft(2, '0')}';

  Future<({Json assessment, Json book})> _load() async {
    final base = '${widget.panel.base}/fiscal';
    final query = 'year=${_month.year}&month=${_month.month}';
    return (
      assessment: await widget.panel.api.get('$base/assessment?$query${_credit > 0 ? '&previousIcmsCredit=$_credit' : ''}') as Json,
      book: await widget.panel.api.get('$base/book?$query') as Json,
    );
  }

  Future<void> _export(Json assessment, Json book) => chooseAction(context, 'Planilha', [
    (
      Icons.calculate_outlined,
      'Apuração',
      () => shareText(
        csv([
          ['Imposto', 'Débitos', 'Créditos', 'Saldo', 'Base'],
          for (final t in rows(assessment['taxes']))
            [t['label'], money(t['debitsInCents'] as int), money(t['creditsInCents'] as int), money(t['balanceInCents'] as int), t['basis']],
          [],
          ['Tipo', 'CFOP', 'CST', 'Alíquota', 'Valor', 'Base ICMS', 'ICMS'],
          for (final c in rows(assessment['byCfop']))
            [
              c['isEntry'] == true ? 'Entrada' : 'Saída',
              c['cfop'],
              c['icmsCst'],
              qty(c['icmsRate'] as num),
              money(c['valueInCents'] as int),
              money(c['icmsBaseInCents'] as int),
              money(c['icmsInCents'] as int),
            ],
        ]),
        'apuracao-$_period.csv',
        'text/csv',
      ),
    ),
    (
      Icons.menu_book_outlined,
      'Livro de entradas e saídas',
      () => shareText(
        csv([
          [
            'Tipo',
            'Data',
            'Modelo',
            'Série',
            'Número',
            'Chave',
            'CNPJ/CPF',
            'Participante',
            'UF',
            'CFOP',
            'Valor',
            'Base ICMS',
            'ICMS',
            'ICMS-ST',
            'IPI',
            'PIS',
            'COFINS',
          ],
          for (final r in rows(book['rows']))
            [
              r['isEntry'] == true ? 'Entrada' : 'Saída',
              brDay(r['issuedOn'] as String?),
              r['model'],
              r['series'],
              r['number'],
              r['key'],
              r['partyDocument'],
              r['partyName'],
              r['partyUf'],
              r['cfops'],
              for (final k in ['totalInCents', 'icmsBaseInCents', 'icmsInCents', 'stInCents', 'ipiInCents', 'pisInCents', 'cofinsInCents']) money(r[k] as int),
            ],
        ]),
        'livro-$_period.csv',
        'text/csv',
      ),
    ),
  ]);

  @override
  Widget build(BuildContext context) => DataPage<({Json assessment, Json book})>(
    key: ValueKey('$_period-$_credit'),
    title: 'Apuração e livros',
    load: _load,
    actions: (context, data, reload) => [IconButton(tooltip: 'Exportar', icon: const Icon(Icons.share), onPressed: () => _export(data.assessment, data.book))],
    builder: (context, data, reload) {
      final a = data.assessment;
      final entries = rows(data.book['rows']);
      return ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Mês anterior',
                icon: const Icon(Icons.chevron_left),
                onPressed: () => setState(() => _month = DateTime(_month.year, _month.month - 1)),
              ),
              Expanded(
                child: Text('${'${_month.month}'.padLeft(2, '0')}/${_month.year}', textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
              ),
              IconButton(
                tooltip: 'Mês seguinte',
                icon: const Icon(Icons.chevron_right),
                onPressed: () => setState(() => _month = DateTime(_month.year, _month.month + 1)),
              ),
            ],
          ),
          TextButton(
            onPressed: () async {
              final typed = await askText(context, title: 'Saldo credor de ICMS do mês anterior', label: 'R\$', confirm: 'Usar', minLength: 1);
              if (typed != null) setState(() => _credit = toCents(typed));
            },
            child: Text('Saldo credor anterior: ${brl(_credit)}'),
          ),
          const Text('Para conferir com o contador; as guias e os valores definitivos são dele.'),
          const SizedBox(height: 8),
          Numbers([('Saídas (${a['exitNotes']})', brl(a['exitsInCents'] as int)), ('Entradas (${a['entryNotes']})', brl(a['entriesInCents'] as int))]),
          for (final t in rows(a['taxes']))
            Card(
              child: ListTile(
                title: Text('${t['label']}'),
                subtitle: Text('Débitos ${brl(t['debitsInCents'] as int)} · créditos ${brl(t['creditsInCents'] as int)}\n${t['basis']}'),
                trailing: Text((t['balanceInCents'] as int) < 0 ? '${brl(-(t['balanceInCents'] as int))} credor' : brl(t['balanceInCents'] as int)),
              ),
            ),
          if (rows(a['byCfop']).isNotEmpty) const Heading('Por CFOP'),
          for (final c in rows(a['byCfop']))
            ListTile(
              dense: true,
              title: Text('${c['isEntry'] == true ? 'Entrada' : 'Saída'} · CFOP ${c['cfop']} · CST ${c['icmsCst']}'),
              trailing: Text(brl(c['valueInCents'] as int)),
            ),
          Heading('Livro (${entries.length})'),
          for (final r in entries)
            ListTile(
              dense: true,
              title: Text('${brDay(r['issuedOn'] as String?)} · ${r['model'] == 65 ? 'NFC-e' : 'NF-e'} ${r['series']}/${r['number']}'),
              subtitle: Text(
                '${r['isEntry'] == true ? 'Entrada' : 'Saída'} · ${'${r['partyName'] ?? ''}'.isEmpty ? 'Consumidor' : r['partyName']} · CFOP ${r['cfops']}',
              ),
              trailing: Text(brl(r['totalInCents'] as int)),
            ),
          for (final w in {...(a['warnings'] as List), ...(data.book['warnings'] as List)}) Text('• $w'),
        ],
      );
    },
  );
}

const _categories = {
  'emissao': 'Emissão',
  'cancelamento': 'Cancelamento',
  'correcao': 'Correção',
  'inutilizacao': 'Inutilização',
  'certificado': 'Certificado',
  'configuracao': 'Configuração',
  'recebidas': 'Notas recebidas',
  'arquivo': 'Arquivo',
  'integracao': 'API e webhooks',
  'contador': 'Contador e parceiros',
};

class HistoryPage extends StatelessWidget {
  const HistoryPage(this.panel, {super.key});

  final Panel panel;

  @override
  Widget build(BuildContext context) => DataPage<({List<Json> periods, List<Json> audit})>(
    title: 'Histórico e auditoria',
    load: () async => (periods: await panel.list('${panel.base}/fiscal/periods?months=12'), audit: await panel.list('${panel.base}/fiscal/audit?take=300')),
    builder: null,
    tabs: [
      (
        'Auditoria',
        (context, data, reload) => Records(
          items: data.audit,
          empty: 'Nenhuma operação fiscal registrada.',
          onRefresh: reload,
          search: (e) => '${e['action']} ${e['actor']} ${_categories[e['category']]}',
          tile: (e) => ListTile(
            leading: Icon(e['succeeded'] == true ? Icons.check_circle_outline : Icons.block),
            title: Text('${e['action']}'),
            subtitle: Text(
              '${when(e['at'] as String?)} · ${e['actor']} · ${_categories[e['category']] ?? e['category']}${e['details'] == null ? '' : '\n${e['details']}'}',
            ),
          ),
        ),
      ),
      (
        'Competências',
        (context, data, reload) => Records(
          items: data.periods,
          empty: 'Sem movimento.',
          tile: (p) => ListTile(
            title: Text('${'${p['month']}'.padLeft(2, '0')}/${p['year']}'),
            subtitle: Text(
              'Saídas ${p['exitNotes']} · ${brl(p['exitsInCents'] as int)}\nEntradas ${p['entryNotes']} · ${brl(p['entriesInCents'] as int)}\n${(p['files'] as List).isEmpty ? 'Nenhum arquivo gerado' : (p['files'] as List).join(', ')}',
            ),
          ),
        ),
      ),
    ],
  );
}

class AccountantDeskPage extends StatelessWidget {
  const AccountantDeskPage(this.panel, {super.key});

  final Panel panel;

  String get _base => '${panel.base}/fiscal/accountant';

  Future<void> _invite(BuildContext context, Future<void> Function() reload) async {
    Json? created;
    var email = '';
    final saved = await showForm(
      context,
      'Convidar',
      const [
        Field('kind', 'Quem', kind: Kind.choice, options: {'Accounting': 'Contador / escritório', 'SoftwareHouse': 'Software house'}),
        Field('email', 'E-mail', kind: Kind.email, required: true),
      ],
      (v) async {
        email = v.text('email')!;
        created = await panel.api.post('$_base/invites', {'email': email, 'kind': v.text('kind')}) as Json;
      },
      save: 'Gerar convite',
    );
    if (!saved || !context.mounted) return;
    final link = created!['link'] as Json?;
    final code = '${created!['code']}';
    final message =
        'Acesse $apiUrl/contador?convite=${Uri.encodeQueryComponent(code)}&email=${Uri.encodeQueryComponent(email)} e use o código $code com o e-mail $email.';
    final send = await confirm(
      context,
      link?['inviteEmailedAt'] != null ? 'Convite enviado por e-mail' : 'O e-mail não saiu',
      message: 'Código: $code (vale 7 dias, uma vez). ${link?['inviteEmailError'] ?? ''}',
      yes: 'Compartilhar',
    );
    if (send && context.mounted) await copy(context, message);
    await reload();
  }

  @override
  Widget build(BuildContext context) => DataPage<Json>(
    title: 'Contador e parceiros',
    load: () async => await panel.api.get(_base) as Json,
    fab: (context, data, reload) =>
        FloatingActionButton.extended(onPressed: () => _invite(context, reload), icon: const Icon(Icons.person_add), label: const Text('Convidar')),
    builder: (context, data, reload) {
      final links = rows(data['links']);
      return ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
        children: [
          const Text('O contador vê só esta loja. A software house cria as próprias chaves, sem ver os livros. Você tira o acesso quando quiser.'),
          if (links.any((l) => l['status'] == 'Active'))
            Card(
              child: ListTile(
                leading: const Icon(Icons.forum_outlined),
                title: const Text('Conversa com o contador'),
                onTap: () => openPage<void>(context, _DeskChat(panel)),
              ),
            ),
          if (links.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('Nenhum parceiro convidado.')),
          for (final l in links)
            Card(
              child: ListTile(
                title: Text('${l['firmName'] ?? l['invitedEmail']}'),
                subtitle: Text(
                  '${l['kind'] == 'SoftwareHouse' ? 'Software house' : 'Contador'} · ${const {'Invited': 'Convite enviado', 'Active': 'Com acesso', 'Revoked': 'Sem acesso'}[l['status']]}',
                ),
                trailing: l['status'] == 'Revoked' ? null : const Icon(Icons.person_remove_outlined),
                onTap: l['status'] == 'Revoked'
                    ? null
                    : () async {
                        if (!await confirm(context, 'Tirar o acesso?', message: 'As chaves de API que ele criou param de funcionar.', yes: 'Tirar') ||
                            !context.mounted) {
                          return;
                        }
                        if (await attempt(context, () => panel.api.delete('$_base/links/${l['id']}'))) await reload();
                      },
              ),
            ),
        ],
      );
    },
  );
}

class _DeskChat extends StatelessWidget {
  const _DeskChat(this.panel);

  final Panel panel;

  String get _path => '${panel.base}/fiscal/accountant/messages';

  @override
  Widget build(BuildContext context) => DataPage<List<Json>>(
    title: 'Conversa com o contador',
    load: () => panel.list(_path),
    every: const Duration(seconds: 15),
    fab: (context, data, reload) => FloatingActionButton.extended(
      onPressed: () async {
        final saved = await showForm(
          context,
          'Mensagem',
          const [
            Field('text', 'Escreva', kind: Kind.multiline, required: true),
            Field('request', 'É um pedido (fica pendente até resolver)', kind: Kind.toggle),
          ],
          (v) => panel.api.post(_path, {'text': v.text('text'), 'isRequest': v.flag('request')}),
          save: 'Enviar',
        );
        if (saved) await reload();
      },
      icon: const Icon(Icons.edit),
      label: const Text('Escrever'),
    ),
    builder: (context, data, reload) => Records(
      items: data,
      empty: 'Nenhuma mensagem.',
      onRefresh: reload,
      tile: (m) {
        final open = m['isRequest'] == true && m['resolvedAt'] == null;
        return Card(
          child: ListTile(
            title: Text('${m['text']}'),
            subtitle: Text(
              '${m['author']} · ${when(m['createdAt'] as String?)}${m['isRequest'] == true ? (open ? ' · pedido em aberto (toque para resolver)' : ' · resolvido') : ''}',
            ),
            onTap: !open
                ? null
                : () async {
                    if (!await confirm(context, 'Marcar como resolvido?') || !context.mounted) return;
                    if (await attempt(context, () => panel.api.post('$_path/${m['id']}/resolve'))) await reload();
                  },
          ),
        );
      },
    ),
  );
}

const _events = {
  'note.authorized': 'Nota autorizada',
  'note.rejected': 'Nota rejeitada',
  'note.cancelled': 'Nota cancelada',
  'note.corrected': 'Carta de correção',
  'note.contingency': 'Nota em contingência',
  'ping': 'Teste',
};

class FiscalApiPage extends StatelessWidget {
  const FiscalApiPage(this.panel, {super.key});

  final Panel panel;

  String get _base => '${panel.base}/fiscal/api';

  /// Keys and secrets are shown only once.
  Future<void> _secret(BuildContext context, String label, String value) => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialog) => AlertDialog(
      title: Text('$label: copie agora'),
      content: SelectableText(value),
      actions: [
        TextButton(onPressed: () => copy(dialog, value), child: const Text('Copiar')),
        TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Já guardei')),
      ],
    ),
  );

  Future<void> _key(BuildContext context, Future<void> Function() reload) async {
    Json? created;
    final saved = await showForm(
      context,
      'Nova chave',
      const [
        Field('name', 'Quem vai usar', required: true),
        Field('kind', 'Tipo', kind: Kind.choice, options: {'test': 'Teste (simulação, sem SEFAZ)', 'live': 'Produção (notas de verdade)'}),
        Field('canIssue', 'Pode emitir, cancelar e corrigir', kind: Kind.toggle, initial: true),
      ],
      (v) async =>
          created = await panel.api.post('$_base/keys', {'name': v.text('name'), 'isTest': v.text('kind') == 'test', 'canIssue': v.flag('canIssue')}) as Json,
      save: 'Criar',
    );
    if (!saved || !context.mounted) return;
    await _secret(context, 'Chave da API', '${created!['secret']}');
    await reload();
  }

  Future<void> _webhook(BuildContext context, List<String> events, Future<void> Function() reload) async {
    Json? created;
    final saved = await showForm(
      context,
      'Novo aviso automático',
      [
        const Field('url', 'Endereço (https)', required: true),
        for (final e in events) Field(e, _events[e] ?? e, kind: Kind.toggle, initial: e != 'note.contingency'),
      ],
      (v) async => created = await panel.api.post('$_base/webhooks', {'url': v.text('url'), 'events': events.where(v.flag).toList()}) as Json,
      save: 'Cadastrar',
    );
    if (!saved || !context.mounted) return;
    await _secret(context, 'Segredo do webhook', '${created!['secret']}');
    await reload();
  }

  @override
  Widget build(BuildContext context) => DataPage<Json>(
    title: 'API e integrações',
    load: () async => await panel.api.get(_base) as Json,
    builder: (context, data, reload) {
      Future<void> run(Future<dynamic> Function() action) async {
        if (await attempt(context, action)) await reload();
      }

      return ListView(
        padding: const EdgeInsets.all(12),
        children: [
          const Text('Outros sistemas emitem e consultam as notas desta loja. A chave de teste simula sem falar com a SEFAZ.'),
          SelectableText('Endereço base: $apiUrl/api/fiscal/v1 (header X-Api-Key)'),
          const Heading('Chaves'),
          FilledButton.tonal(onPressed: () => _key(context, reload), child: const Text('Criar chave')),
          for (final k in rows(data['keys']).where((k) => k['revokedAt'] == null))
            ListTile(
              title: Text('${k['name']} · ${k['isTest'] == true ? 'teste' : 'produção'}'),
              subtitle: Text('${k['prefix']}… · ${k['canIssue'] == true ? 'emite e consulta' : 'só consulta'}'),
              trailing: IconButton(
                tooltip: 'Revogar',
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  if (await confirm(context, 'Revogar a chave "${k['name']}"?', yes: 'Revogar') && context.mounted) {
                    await run(() => panel.api.delete('$_base/keys/${k['id']}'));
                  }
                },
              ),
            ),
          const Heading('Avisos automáticos (webhooks)'),
          FilledButton.tonal(onPressed: () => _webhook(context, (data['events'] as List).cast<String>(), reload), child: const Text('Cadastrar webhook')),
          for (final w in rows(data['webhooks']))
            ListTile(
              title: Text('${w['url']}'),
              subtitle: Text((w['events'] as List).map((e) => _events[e] ?? e).join(', ')),
              onTap: () => chooseAction(context, '${w['url']}', [
                (Icons.send, 'Enviar teste', () => run(() => panel.api.post('$_base/webhooks/${w['id']}/test'))),
                (
                  Icons.delete_outline,
                  'Remover',
                  () async {
                    if (await confirm(context, 'Parar de enviar eventos?', yes: 'Parar') && context.mounted) {
                      await run(() => panel.api.delete('$_base/webhooks/${w['id']}'));
                    }
                  },
                ),
              ]),
            ),
          if (rows(data['deliveries']).isNotEmpty) const Heading('Últimos envios (toque para reenviar)'),
          for (final d in rows(data['deliveries']))
            ListTile(
              dense: true,
              title: Text('${_events[d['event']] ?? d['event']} · ${const {'Delivered': 'entregue', 'Pending': 'na fila', 'Failed': 'desistiu'}[d['status']]}'),
              subtitle: Text('${when(d['createdAt'] as String?)} · ${d['attempts']} tentativa(s) ${d['lastError'] ?? ''}'),
              onTap: d['status'] == 'Delivered' ? null : () => run(() => panel.api.post('$_base/deliveries/${d['id']}/retry')),
            ),
        ],
      );
    },
  );
}

const _tables = {'cfop': 'CFOP', 'icmsCst': 'CST ICMS', 'csosn': 'CSOSN', 'pisCofinsCst': 'PIS/COFINS', 'ipiCst': 'IPI', 'origin': 'Origem'};

class FiscalTablesPage extends StatelessWidget {
  const FiscalTablesPage(this.panel, {super.key});

  final Panel panel;

  @override
  Widget build(BuildContext context) => DataPage<Json>(
    title: 'Tabelas fiscais',
    load: () async => await panel.api.get('${panel.base}/fiscal/tables') as Json,
    builder: null,
    tabs: [
      for (final t in _tables.entries)
        (
          t.value,
          (context, data, reload) => Records(
            key: ValueKey(t.key),
            items: rows(data[t.key]),
            empty: 'Tabela vazia.',
            search: (i) => '${i['code']} ${i['description']}',
            tile: (i) => ListTile(dense: true, leading: Text('${i['code']}'), title: Text('${i['description']}'), onTap: () => copy(context, '${i['code']}')),
          ),
        ),
    ],
  );
}
