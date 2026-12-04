import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import 'kit.dart';
import 'share.dart';

/// Who does the books and the monthly closing that goes to them.
class AccountingPage extends StatelessWidget {
  const AccountingPage(this.panel, {super.key});

  final Panel panel;

  String get _base => '${panel.base}/accounting';

  Future<void> _edit(BuildContext context, Json? contact, Future<void> Function() reload) async {
    Json? invite;
    final saved = await showForm(
      context,
      'Sua contabilidade',
      [
        Field('name', 'Nome da contadora ou do escritório', initial: contact?['name'], required: true),
        Field('email', 'E-mail', kind: Kind.email, initial: contact?['email']),
        Field('phone', 'WhatsApp com DDD', kind: Kind.phone, initial: contact?['phone']),
        Field('software', 'Sistema que ela usa', initial: contact?['softwareName'], help: 'Domínio, Alterdata, Questor… Pergunte a ela.'),
        Field('day', 'Dia do envio (1 a 28)', kind: Kind.integer, initial: contact?['deliveryDay'] ?? 5),
        Field('monthly', 'Mandar sozinho todo mês', kind: Kind.toggle, initial: contact?['monthlyDelivery']),
      ],
      (v) async {
        final result = await panel.api.put(_base, {
          'name': v.text('name') ?? '',
          'email': v.text('email'),
          'phone': v.text('phone'),
          'softwareName': v.text('software'),
          'monthlyDelivery': v.flag('monthly'),
          'deliveryDay': v.integer('day'),
        }) as Json;
        invite = result['invite'] as Json?;
      },
    );
    if (!saved) return;
    await reload();
    if (invite != null && context.mounted) {
      final link = invite!['link'] as Json;
      if (await confirm(
        context,
        'Convite do portal criado',
        message:
            '${link['inviteEmailedAt'] != null ? 'Enviado para ${link['invitedEmail']}.' : 'O e-mail não saiu: passe o código para ${link['invitedEmail']}.'}\nCódigo: ${invite!['code']}',
        yes: 'Copiar código',
      )) {
        if (context.mounted) await copy(context, '${invite!['code']}');
      }
    }
  }

  Future<void> _send(BuildContext context, Future<void> Function() reload) async {
    Json? sent;
    if (!await attempt(context, () async => sent = await panel.api.post('$_base/send') as Json) || !context.mounted) return;
    await reload();
    if (!context.mounted) return;
    final result = sent!;
    await chooseAction(context, result['sent'] == true ? 'Colocado para envio por ${result['channels']}.' : 'Nada saiu sozinho. ${result['problem'] ?? ''}', [
      if (result['phone'] != null) (Icons.chat_outlined, 'Abrir no meu WhatsApp', () => openWhatsApp('${result['phone']}', '${result['text']}')),
      (Icons.copy, 'Copiar mensagem', () => copy(context, '${result['text']}')),
    ]);
  }

  @override
  Widget build(BuildContext context) => DataPage<Json>(
    title: 'Contabilidade',
    load: () async => await panel.api.get(_base) as Json,
    builder: (context, data, reload) {
      final contact = data['contact'] as Json?;
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('No dia escolhido, o sistema manda para a contadora o link com as vendas e compras do mês anterior, em planilha.'),
          const SizedBox(height: 12),
          if (contact != null)
            Card(
              child: ListTile(
                title: Text('${contact['name']}'),
                subtitle: Text([contact['email'], contact['phone'], contact['softwareName']].nonNulls.join(' · ')),
                trailing: const Icon(Icons.edit_outlined),
                onTap: () => _edit(context, contact, reload),
              ),
            )
          else
            FilledButton(onPressed: () => _edit(context, null, reload), child: const Text('Cadastrar contadora')),
          if (data['emailConfigured'] != true)
            const Padding(padding: EdgeInsets.all(8), child: Text('E-mail ainda desligado no servidor: o envio sai pelo WhatsApp da loja.')),
          if (contact != null) ...[
            const Heading('Fechamento do mês'),
            Text(
              contact['lastSentAt'] == null
                  ? 'Nada foi enviado ainda.'
                  : 'Último envio: ${contact['lastPeriod']} em ${hourMinute(contact['lastSentAt'] as String)}, por ${contact['lastSentBy']}.',
            ),
            if (contact['lastError'] != null) Text('Não saiu: ${contact['lastError']}', style: TextStyle(color: Theme.of(context).colorScheme.error)),
            const SizedBox(height: 8),
            FilledButton(onPressed: () => _send(context, reload), child: const Text('Mandar o mês passado agora')),
            OutlinedButton(
              onPressed: () => chooseAction(context, 'Baixar fechamento', [
                for (final m in rows(data['months']))
                  (
                    Icons.download,
                    '${'${m['month']}'.padLeft(2, '0')}/${m['year']}',
                    () => shareFile(
                      context,
                      panel,
                      '$_base/files/${m['year']}/${m['month']}',
                      'fechamento-${m['year']}-${'${m['month']}'.padLeft(2, '0')}.zip',
                      'application/zip',
                    ),
                  ),
              ]),
              child: const Text('Baixar um mês'),
            ),
            const Heading('Link da contadora'),
            const Text('Quem tiver o link vê as vendas da loja, sem dados de clientes.'),
            SelectableText('${contact['link']}'),
            Row(
              children: [
                TextButton(onPressed: () => copy(context, '${contact['link']}'), child: const Text('Copiar link')),
                TextButton(
                  onPressed: () async {
                    if (!await confirm(context, 'Trocar o link?', message: 'O link antigo para de abrir na hora.', yes: 'Trocar') || !context.mounted) return;
                    if (await attempt(context, () => panel.api.post('$_base/link'), 'Link trocado.')) await reload();
                  },
                  child: const Text('Trocar link'),
                ),
              ],
            ),
          ],
          const SizedBox(height: 24),
        ],
      );
    },
  );
}
