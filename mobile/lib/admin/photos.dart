/// Bringing many products at once: by barcode, and real photos for those without one.
library;

import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/widgets.dart';
import 'kit.dart';
import 'tax_codes.dart';

/// Real photos searched by name; returns the address of the copy kept in the store.
class PhotoSearchPage extends StatefulWidget {
  const PhotoSearchPage(this.panel, this.query, {super.key});

  final Panel panel;
  final String query;

  @override
  State<PhotoSearchPage> createState() => _PhotoSearchPageState();
}

class _PhotoSearchPageState extends State<PhotoSearchPage> {
  late final _query = TextEditingController(text: widget.query);
  List<Json> _photos = [];
  String? _message;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    if (_query.text.trim().isEmpty) return;
    setState(() => _busy = true);
    await attempt(context, () async {
      final result = await widget.panel.api.get('${widget.panel.base}/photos/search?q=${Uri.encodeQueryComponent(_query.text.trim())}') as Json;
      if (!mounted) return;
      setState(() {
        _photos = rows(result['photos']);
        _message = result['configured'] != true
            ? 'A busca de fotos não está ligada neste servidor.'
            : (result['busy'] == true ? 'Banco de fotos ocupado. Tente daqui a pouco.' : (_photos.isEmpty ? 'Nada encontrado.' : null));
      });
    });
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _pick(Json photo) async {
    setState(() => _busy = true);
    String? url;
    await attempt(
      context,
      () async => url = (await widget.panel.api.post('${widget.panel.base}/photos/import', {'url': photo['imageUrl']}) as Json)['url'] as String,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (url != null) Navigator.pop(context, url);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Fotos reais')),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            controller: _query,
            decoration: const InputDecoration(labelText: 'O que procurar', prefixIcon: Icon(Icons.search)),
            onSubmitted: (_) => _search(),
          ),
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_message != null) Padding(padding: const EdgeInsets.all(12), child: Text(_message!)),
        Expanded(
          child: GridView.extent(
            maxCrossAxisExtent: 180,
            padding: const EdgeInsets.all(8),
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            children: [
              for (final p in _photos)
                InkWell(
                  onTap: _busy ? null : () => _pick(p),
                  child: Image.network('${p['previewUrl']}', fit: BoxFit.cover),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// Codes pasted in any shape: one per line, separated by commas or straight from a spreadsheet column.
List<String> parseCodes(String raw) => raw.split(RegExp(r'[\s,;]+')).map((c) => c.replaceAll(RegExp(r'\D'), '')).where((c) => c.isNotEmpty).toSet().toList();

const _lineLabels = {'created': 'Criado', 'not_found': 'Não achado', 'skipped': 'Já existe', 'invalid': 'Código errado', 'failed': 'Falhou'};

class BarcodeImportPage extends StatefulWidget {
  const BarcodeImportPage(this.panel, this.categories, {super.key, this.regime});

  final Panel panel;
  final List<Json> categories;
  final String? regime;

  @override
  State<BarcodeImportPage> createState() => _BarcodeImportPageState();
}

class _BarcodeImportPageState extends State<BarcodeImportPage> {
  Json? _job;
  Timer? _timer;
  String _codes = '';
  late String _category = widget.categories.first['id'] as String;
  bool _images = true;
  bool _tax = false;
  late final _values = <String, String>{
    'cfop': '5102',
    'icmsCst': taxDefaults(widget.regime).icms,
    'icmsRate': '',
    'pisCofinsCst': taxDefaults(widget.regime).pisCofins,
    'pisRate': taxDefaults(widget.regime).pis,
    'cofinsRate': taxDefaults(widget.regime).cofins,
  };

  String get _base => '${widget.panel.base}/gtin/imports';

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_running) _refresh();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  bool get _running => _job?['state'] == 'queued' || _job?['state'] == 'running';

  Future<void> _refresh() async {
    try {
      final job = await widget.panel.api.get('$_base/current') as Json?;
      if (mounted) setState(() => _job = job);
    } catch (_) {
      // No import yet.
    }
  }

  Future<void> _start() async {
    final codes = parseCodes(_codes);
    if (codes.isEmpty) return toast(context, 'Cole os códigos de barras.');
    await attempt(context, () async {
      final job = await widget.panel.api.post(_base, {
        'categoryId': _category,
        'codes': codes,
        'withImages': _images,
        'fiscal': _tax
            ? {
                'cfop': _values['cfop'],
                'icmsCst': _values['icmsCst'],
                'icmsRate': toDecimal(_values['icmsRate']),
                'pisCofinsCst': _values['pisCofinsCst'],
                'pisRate': toDecimal(_values['pisRate']),
                'cofinsRate': toDecimal(_values['cofinsRate']),
              }
            : null,
      }) as Json;
      if (mounted) setState(() => _job = job);
    });
  }

  @override
  Widget build(BuildContext context) {
    final job = _job;
    return Scaffold(
      appBar: AppBar(title: const Text('Importar por código de barras')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (job != null) ...[
              Numbers([
                ('Andamento', '${job['done']}/${job['total']}'),
                ('Criados', '${job['created']}'),
                ('Não achados', '${job['notFound']}'),
                ('Já existiam', '${job['skipped']}'),
              ]),
              Text(
                _running
                    ? 'Importando em segundo plano; pode sair desta tela. Faltam cerca de ${((job['secondsLeft'] as int) / 60).ceil()} min.'
                    : 'Os produtos entram inativos e sem preço. Defina o preço e reative.',
              ),
              if (_running)
                TextButton(
                  onPressed: () async {
                    if (await attempt(context, () => widget.panel.api.post('$_base/current/cancel'))) await _refresh();
                  },
                  child: const Text('Cancelar importação'),
                ),
              for (final line in rows(job['lines']))
                ListTile(
                  dense: true,
                  title: Text('${line['name'] ?? line['code']}'),
                  subtitle: Text('${_lineLabels[line['status']]} · ${line['message'] ?? ''}'),
                ),
              const Divider(),
            ],
            if (!_running) ...[
              const Text('Para mercadoria com código de barras. Nome, marca, NCM, CEST e foto vêm da base.'),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _category,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Categoria'),
                items: [for (final c in widget.categories) DropdownMenuItem(value: c['id'] as String, child: Text('${c['name']}'))],
                onChanged: (v) => _category = v ?? _category,
              ),
              const SizedBox(height: 12),
              TextField(
                minLines: 5,
                maxLines: 10,
                keyboardType: TextInputType.multiline,
                decoration: const InputDecoration(labelText: 'Códigos (um por linha)'),
                onChanged: (v) => _codes = v,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Trazer a foto de cada produto'),
                value: _images,
                onChanged: (v) => setState(() => _images = v),
              ),
              if (widget.panel.has('fiscal_nfce'))
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Gravar a tributação (confira com o contador)'),
                  value: _tax,
                  onChanged: (v) => setState(() => _tax = v),
                ),
              if (_tax) ...[
                for (final (key, label) in [
                  ('cfop', 'CFOP'),
                  ('icmsRate', 'Alíquota ICMS (%)'),
                  ('pisRate', 'Alíquota PIS (%)'),
                  ('cofinsRate', 'Alíquota COFINS (%)'),
                ])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: TextFormField(
                      initialValue: _values[key],
                      decoration: InputDecoration(labelText: label),
                      onChanged: (v) => _values[key] = v,
                    ),
                  ),
                for (final (key, label, options) in [
                  ('icmsCst', isSimples(widget.regime) ? 'CSOSN' : 'CST ICMS', icmsOptions(widget.regime)),
                  ('pisCofinsCst', 'CST PIS/COFINS', pisCofinsOptions(widget.regime)),
                ])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: DropdownButtonFormField<String>(
                      initialValue: _values[key],
                      isExpanded: true,
                      decoration: InputDecoration(labelText: label),
                      items: [
                        for (final o in options.entries)
                          DropdownMenuItem(
                            value: o.key,
                            child: Text(o.value, overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: (v) => _values[key] = v ?? '',
                    ),
                  ),
              ],
              FilledButton(onPressed: _start, child: const Text('Importar')),
            ],
          ],
        ),
      ),
    );
  }
}

/// For every product still without a picture: real photos to choose from, one at a time.
class MissingPhotosPage extends StatelessWidget {
  const MissingPhotosPage(this.panel, {super.key});

  final Panel panel;

  @override
  Widget build(BuildContext context) => DataPage<List<Json>>(
    title: 'Produtos sem foto',
    fab: (context, data, reload) => FloatingActionButton.extended(
      onPressed: () async {
        await sendPhotosByName(context, panel);
        await reload();
      },
      icon: const Icon(Icons.collections_outlined),
      label: const Text('Minhas fotos'),
    ),
    load: () async => [
      for (final c in rows((await panel.menu())['categories']))
        for (final i in rows(c['items']))
          if (i['imageUrl'] == null) i,
    ],
    builder: (context, data, reload) => Records(
      items: data,
      empty: 'Todos os produtos já têm foto.',
      header: const [Text('"Minhas fotos" liga várias fotos de uma vez: dê a cada arquivo o nome do produto.')],
      onRefresh: reload,
      search: (i) => '${i['name']}',
      tile: (i) => ListTile(
        title: Text('${i['name']}'),
        trailing: const Icon(Icons.image_search),
        onTap: () async {
          final url = await openPage<String>(context, PhotoSearchPage(panel, '${i['name']}'));
          if (url != null && context.mounted && await attempt(context, () => panel.api.patch('/api/admin/items/${i['id']}/image', {'imageUrl': url}))) {
            await reload();
          }
        },
      ),
    ),
  );
}

/// "Pizza Margherita Grande.jpg" and "pizza-margherita-grande.png" both become "pizza margherita grande".
String photoName(String value) => plain(value.replaceAll(RegExp(r'\.[A-Za-z0-9]{2,5}$'), '')).replaceAll(RegExp('[^a-z0-9]+'), ' ').trim();

/// Exact name first; then the longest product name the file name starts with, or that starts with it.
Json? matchProduct(String fileName, List<Json> items) {
  final name = photoName(fileName);
  final exact = items.where((i) => photoName('${i['name']}') == name).firstOrNull;
  if (exact != null) return exact;
  final close = items.where((i) {
    final key = photoName('${i['name']}');
    return key.length >= 3 && (name.startsWith(key) || key.startsWith(name));
  }).toList()..sort((a, b) => '${b['name']}'.length.compareTo('${a['name']}'.length));
  return close.firstOrNull;
}

/// Many of the store's own pictures at once, each file named like its product.
Future<void> sendPhotosByName(BuildContext context, Panel panel) async {
  final files = await openFiles(
    acceptedTypeGroups: const [
      XTypeGroup(label: 'Fotos', extensions: ['jpg', 'jpeg', 'png', 'webp'], mimeTypes: ['image/jpeg', 'image/png', 'image/webp']),
    ],
  );
  if (files.isEmpty || !context.mounted) return;
  await attempt(context, () async {
    final items = [for (final c in rows((await panel.menu())['categories'])) ...rows(c['items'])];
    final pairs = [for (final f in files) (file: f, item: matchProduct(f.name, items))];
    final found = pairs.where((p) => p.item != null).toList();
    if (!context.mounted) return;
    final go = await confirm(
      context,
      '${found.length} de ${files.length} foto(s) com produto',
      message: pairs.map((p) => '${p.file.name} → ${p.item?['name'] ?? 'sem produto'}').take(30).join('\n'),
      yes: 'Aplicar',
    );
    if (!go || !context.mounted) return;
    var failed = 0;
    for (final pair in found) {
      try {
        final uploaded = await panel.api.upload('${panel.base}/media', await pair.file.readAsBytes()) as Json;
        await panel.api.patch('/api/admin/items/${pair.item!['id']}/image', {'imageUrl': uploaded['url']});
      } catch (_) {
        failed++;
      }
    }
    if (context.mounted) toast(context, failed == 0 ? '${found.length} foto(s) aplicadas.' : '$failed foto(s) não foram enviadas.');
  });
}
