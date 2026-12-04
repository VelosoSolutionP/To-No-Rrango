/// Radar of offers (platform only): prices found below the reference, with a siren until someone sees them.
library;

import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/sound.dart';
import 'fiscal.dart';
import 'kit.dart';

const _cities = ['Belo Horizonte', 'Contagem', 'Betim', 'Ribeirão das Neves', 'Santa Luzia', 'Ibirité', 'Sabará', 'Vespasiano', 'Nova Lima'];
const _kinds = {'Online': 'E-commerce / endpoint', 'Flyer': 'Encarte digital', 'Receipt': 'NFC-e'};

String _reais(num value) => brl(value * 100);

class RadarPage extends StatefulWidget {
  const RadarPage(this.panel, {super.key});

  final Panel panel;

  @override
  State<RadarPage> createState() => _RadarPageState();
}

class _RadarPageState extends State<RadarPage> {
  static const _base = '/api/admin/radar';

  bool _muted = false;

  Api get _api => widget.panel.api;

  Future<Json> _load() async {
    final data = await _api.get(_base) as Json;
    if (!_muted && (data['unacknowledgedCount'] as int) > 0) ring();
    return data;
  }

  Future<void> _acknowledge(Future<void> Function() reload, [String? id]) async {
    if (await attempt(context, () => _api.post(id == null ? '$_base/alerts/acknowledge' : '$_base/alerts/$id/acknowledge'))) {
      _muted = false;
      await reload();
    }
  }

  Future<void> _product(Json? p, Future<void> Function() reload) async {
    final saved = await showForm(
      context,
      p == null ? 'Novo produto' : 'Produto',
      [
        Field('name', 'Produto', initial: p?['name'], required: true),
        Field('ean', 'Código de barras (EAN)', kind: Kind.integer, initial: p?['ean'], required: true),
        Field('price', 'Preço de referência por unidade (R\$)', kind: Kind.decimal, initial: qty(p?['referencePrice'] as num?), required: true),
        Field('pack', 'Unidades por fardo', kind: Kind.integer, initial: p?['unitsPerPack'] ?? 12, required: true),
        if (p != null) Field('active', 'Monitorar', kind: Kind.toggle, initial: p['isActive']),
      ],
      (v) {
        final body = {
          'name': v.text('name'),
          'ean': v.text('ean'),
          'referencePrice': v.decimal('price'),
          'unitsPerPack': v.integer('pack'),
          'isActive': p == null || v.flag('active'),
        };
        return p == null ? _api.post('$_base/products', body) : _api.put('$_base/products/${p['id']}', body);
      },
    );
    if (saved) await reload();
  }

  Future<void> _market(Json? m, Future<void> Function() reload) async {
    final saved = await showForm(
      context,
      m == null ? 'Novo mercado' : 'Mercado',
      [
        Field('name', 'Mercado / atacarejo', initial: m?['name'], required: true),
        Field('city', 'Cidade', kind: Kind.choice, options: {for (final c in _cities) c: c}, initial: m?['city']),
        Field('kind', 'Tipo', kind: Kind.choice, options: _kinds, initial: m?['kind']),
        Field('cep', 'CEP âncora', kind: Kind.integer, initial: m?['anchorPostalCode']),
        Field('url', 'Endereço de coleta (com {ean} e {cep})', initial: m?['collectUrlTemplate'], help: 'Só para e-commerce.'),
        Field('path', 'Caminho do preço no JSON', initial: m?['pricePath']),
        Field('flyer', 'Link do encarte', initial: m?['flyerUrl']),
        if (m != null) Field('active', 'Ativo', kind: Kind.toggle, initial: m['isActive']),
      ],
      (v) {
        final body = {
          'name': v.text('name'),
          'city': v.text('city'),
          'kind': v.text('kind'),
          'collectUrlTemplate': v.text('url'),
          'pricePath': v.text('path'),
          'anchorPostalCode': v.text('cep'),
          'flyerUrl': v.text('flyer'),
          'isActive': m == null || v.flag('active'),
        };
        return m == null ? _api.post('$_base/markets', body) : _api.put('$_base/markets/${m['id']}', body);
      },
    );
    if (saved) await reload();
  }

  Future<void> _ingest(List<Json> markets, bool flyer, Future<void> Function() reload) async {
    Json? result;
    final saved = await showForm(
      context,
      flyer ? 'Lançar encarte' : 'Ler NFC-e',
      [
        Field('market', 'Mercado', kind: Kind.choice, options: {for (final m in markets) m['id'] as String: '${m['name']} — ${m['city']}'}),
        flyer
            ? const Field('lines', 'Uma linha por item: EAN;preço', kind: Kind.multiline, required: true)
            : const Field('receipt', 'Chave de 44 números ou endereço do QR Code', required: true),
      ],
      (v) async {
        result =
            await (flyer
                    ? _api.post('$_base/flyers', {
                        'marketId': v.text('market'),
                        'items': [
                          for (final line in v.text('lines')!.split('\n'))
                            if (line.split(';').length >= 2) {'ean': line.split(';')[0].trim(), 'price': toDecimal(line.split(';')[1])},
                        ],
                      })
                    : _api.post('$_base/receipts', {'marketId': v.text('market'), 'qrUrl': v.text('receipt')}))
                as Json;
      },
      save: 'Lançar',
    );
    if (!saved || !mounted) return;
    await confirm(context, '${result!['created']} alerta(s) novo(s)', message: result!['message'] as String?, yes: 'Ok');
    await reload();
  }

  @override
  Widget build(BuildContext context) => DataPage<Json>(
    title: 'Radar de Ofertas',
    load: _load,
    every: const Duration(seconds: 8),
    actions: (context, data, reload) => [
      IconButton(
        tooltip: _muted ? 'Reativar som' : 'Silenciar',
        icon: Icon(_muted ? Icons.volume_off : Icons.volume_up),
        onPressed: () => setState(() => _muted = !_muted),
      ),
    ],
    builder: null,
    tabs: [
      (
        'Oportunidades',
        (context, data, reload) => Records(
          items: rows(data['alerts']),
          empty: 'Nenhuma oferta abaixo da referência nas últimas 24 horas.',
          onRefresh: reload,
          header: [
            if (data['dispatchConfigured'] != true) const Text('Envio por WhatsApp desligado: os alertas aparecem só aqui.'),
            if ((data['unacknowledgedCount'] as int) > 0)
              FilledButton(onPressed: () => _acknowledge(reload), child: Text('Reconhecer ${data['unacknowledgedCount']} alerta(s)')),
          ],
          tile: (a) => Card(
            color: a['acknowledged'] == true ? null : Theme.of(context).colorScheme.errorContainer,
            child: ListTile(
              title: Text('${a['product']} · ${_reais(a['price'] as num)}'),
              subtitle: Text(
                '${a['market']} (${a['city']}) · referência ${_reais(a['referencePrice'] as num)}\nEconomia ${_reais(a['savingPerUnit'] as num)}/un · ${_reais(a['savingPerPack'] as num)}/fardo\n${when(a['createdAt'] as String?)} · WhatsApp: ${a['sent']} enviado(s), ${a['pending']} na fila',
              ),
              onTap: a['acknowledged'] == true ? null : () => _acknowledge(reload, a['id'] as String),
            ),
          ),
        ),
      ),
      (
        'Comparativo',
        (context, data, reload) => Records(
          key: const ValueKey('compare'),
          items: rows(data['comparison']),
          empty: 'Ainda não há preços coletados.',
          search: (r) => '${r['product']} ${r['market']}',
          tile: (r) => ListTile(
            leading: r['isCheaper'] == true ? const Icon(Icons.trending_down, color: Colors.green) : const Icon(Icons.remove),
            title: Text('${r['product']} · ${_reais(r['price'] as num)}'),
            subtitle: Text('${r['market']} (${r['city']}) · referência ${_reais(r['referencePrice'] as num)} · ${when(r['collectedAt'] as String?)}'),
          ),
        ),
      ),
      (
        'Produtos',
        (context, data, reload) => Records(
          key: const ValueKey('products'),
          items: rows(data['products']),
          empty: 'Nenhum produto monitorado.',
          header: [FilledButton.tonal(onPressed: () => _product(null, reload), child: const Text('Novo produto'))],
          tile: (p) => ListTile(
            title: Text('${p['name']}${p['isActive'] == true ? '' : ' (parado)'}'),
            subtitle: Text('EAN ${p['ean']} · ${p['unitsPerPack']} un.'),
            trailing: Text(_reais(p['referencePrice'] as num)),
            onTap: () => _product(p, reload),
          ),
        ),
      ),
      (
        'Mercados',
        (context, data, reload) => Records(
          key: const ValueKey('markets'),
          items: rows(data['markets']),
          empty: 'Nenhum mercado cadastrado.',
          header: [
            FilledButton.tonal(onPressed: () => _market(null, reload), child: const Text('Novo mercado')),
            if (rows(data['markets']).isNotEmpty) ...[
              OutlinedButton(onPressed: () => _ingest(rows(data['markets']), true, reload), child: const Text('Lançar encarte')),
              OutlinedButton(onPressed: () => _ingest(rows(data['markets']), false, reload), child: const Text('Ler NFC-e')),
            ],
          ],
          tile: (m) => ListTile(
            title: Text('${m['name']} · ${m['city']}'),
            subtitle: Text(
              m['isActive'] != true
                  ? 'Inativo'
                  : (m['paused'] == true
                        ? 'Pausado: ${m['lastProblem'] ?? 'falhas seguidas'} (toque para retomar)'
                        : (m['lastCollectedAt'] == null ? 'Aguardando' : 'Ok · ${when(m['lastCollectedAt'] as String?)}')),
            ),
            trailing: IconButton(tooltip: 'Editar', icon: const Icon(Icons.edit_outlined), onPressed: () => _market(m, reload)),
            onTap: m['paused'] != true
                ? () => _market(m, reload)
                : () async {
                    if (await attempt(context, () => _api.post('$_base/markets/${m['id']}/resume'))) await reload();
                  },
          ),
        ),
      ),
    ],
  );
}
