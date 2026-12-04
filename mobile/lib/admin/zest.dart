/// The store's WhatsApp and what ZEST still has to learn. The AI itself runs inside ZEST.
library;

import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/widgets.dart';
import 'kit.dart';
import 'share.dart';

class WhatsAppPage extends StatelessWidget {
  const WhatsAppPage(this.panel, {super.key});

  final Panel panel;

  Future<void> _connect(BuildContext context, Future<void> Function() reload) async {
    final phone = await askText(context, title: 'Conectar o WhatsApp', label: 'Número com DDD (ou 0 para QR Code)', confirm: 'Conectar', minLength: 1);
    if (phone == null || !context.mounted) return;
    Json? result;
    if (!await attempt(
          context,
          () async => result = await panel.api.post('${panel.base}/whatsapp/connect', {'phone': digits(phone).length > 9 ? digits(phone) : null}) as Json,
        ) ||
        !context.mounted) {
      return;
    }
    final code = result!['pairingCode'] as String?;
    final qr = result!['qrCodeBase64'] as String?;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('No WhatsApp: Aparelhos conectados'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (code != null) ...[
              const Text('Conectar com número de telefone e digite:'),
              SelectableText(code, style: Theme.of(context).textTheme.headlineMedium),
            ],
            if (code == null && qr != null) ...[
              const Text('Leia este QR Code com o outro celular:'),
              Container(color: Colors.white, padding: const EdgeInsets.all(8), child: Image.memory(base64Decode(qr.split(',').last), width: 220, height: 220)),
            ],
            if (result!['problem'] != null) Text('${result!['problem']}'),
          ],
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Fechar'))],
      ),
    );
    await reload();
  }

  @override
  Widget build(BuildContext context) => DataPage<({Json connection, Json settings, List<Json> chats, Json stats})>(
    title: 'WhatsApp',
    load: () async => (
      connection: await panel.api.get('${panel.base}/whatsapp/connection') as Json,
      settings: await panel.api.get('${panel.base}/whatsapp') as Json,
      chats: await panel.list('${panel.base}/conversations'),
      stats: await panel.api.get('${panel.base}/zest/stats') as Json,
    ),
    every: const Duration(seconds: 8),
    builder: (context, data, reload) {
      final connected = data.connection['connected'] == true;
      final auto = data.settings['autoReply'] == true;
      return Records(
        items: data.chats,
        empty: 'As conversas aparecem aqui quando o canal estiver conectado.',
        onRefresh: reload,
        search: (c) => '${c['customerName'] ?? ''} ${c['phone']}',
        header: [
          Card(
            child: ListTile(
              leading: Icon(connected ? Icons.check_circle : Icons.link_off),
              title: Text(connected ? 'WhatsApp conectado' : 'Conectar o WhatsApp da loja'),
              subtitle: data.connection['problem'] != null
                  ? Text('${data.connection['problem']}')
                  : (connected ? Text('+${data.connection['number'] ?? ''}') : null),
              onTap: panel.canManage
                  ? () async {
                      if (!connected) return _connect(context, reload);
                      if (!await confirm(context, 'Desconectar este WhatsApp?', message: 'O atendimento para até conectar de novo.', yes: 'Desconectar') ||
                          !context.mounted) {
                        return;
                      }
                      if (await attempt(context, () => panel.api.post('${panel.base}/whatsapp/disconnect'))) await reload();
                    }
                  : null,
            ),
          ),
          if (panel.canManage)
            SwitchListTile(
              title: const Text('Atendimento automático'),
              subtitle: const Text('As respostas vão para clientes reais deste número.'),
              value: auto,
              onChanged: !connected && !auto
                  ? null
                  : (on) async {
                      if (on &&
                          !await confirm(
                            context,
                            'Ativar o atendimento automático?',
                            message: 'As respostas automáticas passam a ir para os clientes.',
                            yes: 'Ativar',
                          )) {
                        return;
                      }
                      if (context.mounted && await attempt(context, () => panel.api.put('${panel.base}/whatsapp/automation', {'enabled': on}))) await reload();
                    },
            ),
          Numbers([
            ('Pedidos (30 dias)', '${data.stats['ordersByZest']}'),
            ('Vendido (30 dias)', brl(data.stats['revenueByZestInCents'] as int)),
            ('Conversas', '${data.stats['conversations']}'),
            ('Vendas em andamento', '${data.stats['activeSales']}'),
          ]),
        ],
        tile: (c) => Card(
          child: ListTile(
            title: Text('${c['customerName'] ?? c['phone']}'),
            subtitle: Text('${c['lastMessage'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: Text(hourMinute(c['lastMessageAt'] as String)),
            onTap: () async {
              await openPage<void>(context, _ChatPage(panel, c));
              await reload();
            },
          ),
        ),
      );
    },
  );
}

class _ChatPage extends StatefulWidget {
  const _ChatPage(this.panel, this.chat);

  final Panel panel;
  final Json chat;

  @override
  State<_ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<_ChatPage> {
  final _draft = TextEditingController();
  late bool _paused = widget.chat['isBotPaused'] == true;
  List<Json> _messages = [];
  Timer? _timer;

  String get _base => '/api/admin/conversations/${widget.chat['id']}';

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 6), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _draft.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final messages = await widget.panel.list('$_base/messages');
      if (mounted) setState(() => _messages = messages);
    } catch (_) {
      // The next round tries again.
    }
  }

  Future<void> _send() async {
    final text = _draft.text.trim();
    if (text.isEmpty) return;
    if (await attempt(context, () => widget.panel.api.post('$_base/messages', {'text': text}))) {
      _draft.clear();
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.chat['customerName'] ?? widget.chat['phone']}'),
        actions: [
          TextButton(
            onPressed: () async {
              if (await attempt(context, () => widget.panel.api.patch('$_base/bot', {'paused': !_paused})) && mounted) setState(() => _paused = !_paused);
            },
            child: Text(_paused ? 'Devolver à ZEST' : 'Assumir'),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              reverse: true,
              padding: const EdgeInsets.all(12),
              itemCount: _messages.length,
              itemBuilder: (context, i) {
                final m = _messages[_messages.length - 1 - i];
                final inbound = m['direction'] == 'Inbound';
                return Align(
                  alignment: inbound ? Alignment.centerLeft : Alignment.centerRight,
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 300),
                    margin: const EdgeInsets.symmetric(vertical: 3),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: inbound ? colors.surfaceContainerHighest : colors.primaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${m['text']}\n${const {'Zest': 'ZEST', 'Staff': 'Equipe', 'Customer': 'Cliente'}[m['author']] ?? ''} · ${hourMinute(m['createdAt'] as String)}',
                    ),
                  ),
                );
              },
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _draft,
                      decoration: const InputDecoration(labelText: 'Responder como equipe'),
                      onSubmitted: (_) => _send(),
                    ),
                  ),
                  IconButton.filled(tooltip: 'Enviar', onPressed: _send, icon: const Icon(Icons.send)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class ZestPage extends StatelessWidget {
  const ZestPage(this.panel, {super.key});

  final Panel panel;

  Future<void> _teach(BuildContext context, Future<void> Function() reload, [Json? gap]) async {
    final question = '${gap?['question'] ?? ''}';
    final saved = await showForm(
      context,
      gap == null ? 'Ensinar uma resposta' : 'Responder',
      [
        Field('topic', 'Assunto', initial: question.length > 120 ? question.substring(0, 120) : question, required: true),
        const Field('answer', 'Resposta', kind: Kind.multiline, required: true),
        const Field('keywords', 'Palavras que levam a ela (separe por vírgula)'),
      ],
      (v) async {
        await panel.api.post('${panel.base}/zest/knowledge', {
          'topic': v.text('topic'),
          'answer': v.text('answer'),
          'keywords': v.text('keywords'),
          'isActive': true,
        });
        if (gap != null) await panel.api.post('/api/admin/zest/gaps/${gap['id']}/resolve');
      },
    );
    if (saved) await reload();
  }

  Future<void> _hotel(BuildContext context, Json hotel, Future<void> Function() reload) => chooseAction(context, 'IA desta loja', [
    (
      Icons.badge_outlined,
      'CNPJ da loja: ${hotel['storeCnpj'] ?? 'não informado'}',
      () async {
        final saved = await showForm(context, 'CNPJ da loja', [
          Field('cnpj', 'CNPJ', initial: hotel['storeCnpj']),
        ], (v) => panel.api.put('${panel.base}/zest/cnpj', {'cnpj': v.text('cnpj') ?? ''}));
        if (saved) await reload();
      },
    ),
    for (final bot in rows(hotel['bots']))
      (
        Icons.smart_toy_outlined,
        '${bot['name']}${bot['id'] == hotel['selectedId'] ? ' ✓' : ''}',
        () async {
          if (await attempt(context, () => panel.api.put('${panel.base}/zest/hotel', {'botId': bot['id']}))) await reload();
        },
      ),
  ]);

  @override
  Widget build(BuildContext context) => DataPage<({List<Json> gaps, List<Json> knowledge, Json? hotel})>(
    title: 'ZEST IA',
    load: () async {
      Json? hotel;
      try {
        hotel = await panel.api.get('${panel.base}/zest/hotel') as Json;
      } catch (_) {
        // The rest of the screen works without the hotel.
      }
      return (gaps: await panel.list('${panel.base}/zest/gaps'), knowledge: await panel.list('${panel.base}/zest/knowledge'), hotel: hotel);
    },
    fab: (context, data, reload) =>
        FloatingActionButton.extended(onPressed: () => _teach(context, reload), icon: const Icon(Icons.school_outlined), label: const Text('Ensinar')),
    builder: (context, data, reload) => ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
      children: [
        if (data.hotel != null)
          Card(
            child: ListTile(
              leading: const Icon(Icons.smart_toy_outlined),
              title: Text('IA: ${data.hotel!['selectedName'] ?? 'nenhuma escolhida'}'),
              subtitle: data.hotel!['error'] == null ? null : Text('${data.hotel!['error']}'),
              onTap: () => _hotel(context, data.hotel!, reload),
            ),
          ),
        const Heading('Perguntas sem resposta'),
        if (data.gaps.isEmpty) const Text('Nenhuma pergunta pendente.'),
        for (final g in data.gaps)
          Card(
            child: ListTile(
              title: Text('“${g['question']}”'),
              subtitle: Text('${g['times']}× · última ${hourMinute(g['lastAskedAt'] as String)}'),
              onTap: () => chooseAction(context, '${g['question']}', [
                (Icons.reply, 'Responder', () => _teach(context, reload, g)),
                (
                  Icons.visibility_off_outlined,
                  'Ignorar',
                  () async {
                    if (await attempt(context, () => panel.api.post('/api/admin/zest/gaps/${g['id']}/resolve'))) await reload();
                  },
                ),
              ]),
            ),
          ),
        const Heading('Respostas ensinadas'),
        if (data.knowledge.isEmpty) const Text('Nenhuma ainda.'),
        for (final k in data.knowledge)
          Card(
            child: ListTile(
              title: Text('${k['topic']}'),
              subtitle: Text('${k['answer']}'),
              trailing: IconButton(
                tooltip: 'Remover',
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  if (!await confirm(context, 'Remover esta resposta?') || !context.mounted) return;
                  if (await attempt(context, () => panel.api.delete('/api/admin/zest/knowledge/${k['id']}'))) await reload();
                },
              ),
              onTap: () => copy(context, '${k['answer']}'),
            ),
          ),
      ],
    ),
  );
}
