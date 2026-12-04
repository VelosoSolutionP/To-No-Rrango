/// The pieces every screen of the panel is made of: lists, forms, numbers on top and confirmations.
library;

import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/widgets.dart';

/// Who is working and on which store.
class Panel {
  const Panel({required this.api, required this.store, required this.role, required this.modules, this.radar = false});

  /// The offer radar belongs to the platform; only its people see it.
  final bool radar;

  final Api api;
  final Json store;
  final String role;
  final List<String> modules;

  String get storeId => store['id'] as String;
  String get base => '/api/admin/establishments/$storeId';
  bool get canManage => role == 'Owner' || role == 'Manager';
  bool has(String module) => modules.contains(module);

  Future<List<Json>> list(String path) async => ((await api.get(path)) as List).cast<Json>();
  Future<Json> menu() async => await api.get('$base/menu') as Json;
}

List<Json> rows(dynamic value) => (value as List? ?? []).cast<Json>();

/// "1.234,56" or "1234.56" -> 123456.
int toCents(String? text) => (toDecimal(text) * 100).round();

double toDecimal(String? text) {
  var value = (text ?? '').trim();
  if (value.contains(',')) value = value.replaceAll('.', '').replaceAll(',', '.');
  return double.tryParse(value) ?? 0;
}

/// 1250 -> "12,50", for filling a field.
String money(num? cents) => cents == null ? '' : (cents / 100).toStringAsFixed(2).replaceAll('.', ',');

String qty(num? value) {
  if (value == null) return '';
  final text = value.toStringAsFixed(3).replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
  return text.replaceAll('.', ',');
}

String isoDay([DateTime? date]) => (date ?? DateTime.now()).toIso8601String().substring(0, 10);

String brDay(String? iso) => iso == null || iso.length < 10 ? '' : iso.substring(0, 10).split('-').reversed.join('/');

String newKey() => '${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(0x7fffffff)}';

/// Lowercase without accents, so "acai" finds "Açaí".
String plain(String value) {
  const accented = 'áàâãäéèêëíìîïóòôõöúùûüçñ';
  const simple = 'aaaaaeeeeiiiiooooouuuucn';
  return value.toLowerCase().split('').map((c) => accented.contains(c) ? simple[accented.indexOf(c)] : c).join();
}

/// Runs a change, showing the server's sentence when it is refused.
Future<bool> attempt(BuildContext context, Future<dynamic> Function() action, [String? done]) async {
  try {
    await action();
    if (done != null && context.mounted) toast(context, done);
    return true;
  } catch (error) {
    if (context.mounted) toast(context, error);
    return false;
  }
}

Future<bool> confirm(BuildContext context, String title, {String? message, String yes = 'Confirmar'}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: message == null ? null : Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Voltar')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: Text(yes)),
        ],
      ),
    ) ??
    false;

Future<T?> openPage<T>(BuildContext context, Widget page) => Navigator.push<T>(context, MaterialPageRoute<T>(builder: (_) => page));

/// A page that loads its data and can reload it; with tabs when there is more than one view.
class DataPage<T> extends StatefulWidget {
  const DataPage({super.key, required this.title, required this.load, required this.builder, this.fab, this.tabs, this.actions, this.every});

  final String title;
  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data, Future<void> Function() reload)? builder;
  final List<(String, Widget Function(BuildContext context, T data, Future<void> Function() reload))>? tabs;
  final Widget? Function(BuildContext context, T data, Future<void> Function() reload)? fab;
  final List<Widget> Function(BuildContext context, T data, Future<void> Function() reload)? actions;
  final Duration? every;

  @override
  State<DataPage<T>> createState() => _DataPageState<T>();
}

class _DataPageState<T> extends State<DataPage<T>> {
  T? _data;
  Future<void> Function()? _reload;
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final tabs = widget.tabs;
    final data = _data;
    final scaffold = Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: data == null ? null : widget.actions?.call(context, data, _reload!),
        bottom: tabs == null
            ? null
            : TabBar(
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                onTap: (i) => setState(() => _tab = i),
                tabs: [for (final tab in tabs) Tab(text: tab.$1)],
              ),
      ),
      floatingActionButton: data == null ? null : widget.fab?.call(context, data, _reload!),
      body: Loader<T>(
        load: widget.load,
        every: widget.every,
        builder: (context, loaded, reload) {
          if (!identical(loaded, _data)) {
            // The bar and the floating button need the data too.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                setState(() {
                  _data = loaded;
                  _reload = reload;
                });
              }
            });
          }
          return tabs == null ? widget.builder!(context, loaded, reload) : tabs[_tab].$2(context, loaded, reload);
        },
      ),
    );
    return tabs == null ? scaffold : DefaultTabController(length: tabs.length, child: scaffold);
  }
}

/// Searchable list with filter chips and pull to refresh.
class Records extends StatefulWidget {
  const Records({
    super.key,
    required this.items,
    required this.tile,
    required this.empty,
    this.search,
    this.filters = const {},
    this.onRefresh,
    this.header = const [],
  });

  final List<Json> items;
  final Widget Function(Json item) tile;
  final String empty;
  final String Function(Json item)? search;
  final Map<String, bool Function(Json item)> filters;
  final Future<void> Function()? onRefresh;
  final List<Widget> header;

  @override
  State<Records> createState() => _RecordsState();
}

class _RecordsState extends State<Records> {
  String _query = '';
  String? _filter;

  @override
  Widget build(BuildContext context) {
    final test = widget.filters[_filter];
    final query = plain(_query.trim());
    final shown = widget.items.where((item) => (test == null || test(item)) && (query.isEmpty || plain(widget.search!(item)).contains(query))).toList();
    final top = [
      ...widget.header,
      if (widget.search != null)
        TextField(
          decoration: const InputDecoration(labelText: 'Pesquisar', prefixIcon: Icon(Icons.search)),
          onChanged: (value) => setState(() => _query = value),
        ),
      if (widget.filters.isNotEmpty)
        Wrap(
          spacing: 8,
          children: [
            ChoiceChip(label: const Text('Todos'), selected: _filter == null, onSelected: (_) => setState(() => _filter = null)),
            for (final entry in widget.filters.entries)
              ChoiceChip(
                label: Text('${entry.key} (${widget.items.where(entry.value).length})'),
                selected: _filter == entry.key,
                onSelected: (_) => setState(() => _filter = entry.key),
              ),
          ],
        ),
      if (shown.isEmpty)
        Padding(
          padding: const EdgeInsets.all(40),
          child: Center(child: Text(widget.items.isEmpty ? widget.empty : 'Nada encontrado.', textAlign: TextAlign.center)),
        ),
    ];
    final list = ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
      itemCount: top.length + shown.length,
      itemBuilder: (context, i) => i < top.length ? Padding(padding: const EdgeInsets.only(bottom: 8), child: top[i]) : widget.tile(shown[i - top.length]),
    );
    return widget.onRefresh == null ? list : RefreshIndicator(onRefresh: widget.onRefresh!, child: list);
  }
}

/// The few numbers that matter, side by side.
class Numbers extends StatelessWidget {
  const Numbers(this.values, {super.key});

  final List<(String, String)> values;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final width = (box.maxWidth - 8) / 2;
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (label, value) in values)
            SizedBox(
              width: width,
              child: Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, style: Theme.of(context).textTheme.bodySmall),
                      Text(value, style: Theme.of(context).textTheme.titleLarge),
                    ],
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class Heading extends StatelessWidget {
  const Heading(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 4),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );
}

enum Kind { text, multiline, money, decimal, integer, phone, email, password, date, choice, toggle }

class Field {
  const Field(this.key, this.label, {this.kind = Kind.text, this.initial, this.required = false, this.options = const {}, this.help});

  final String key;
  final String label;
  final Kind kind;
  final Object? initial;
  final bool required;

  /// Value to label, for [Kind.choice].
  final Map<String, String> options;
  final String? help;
}

/// Answers of a form: text is trimmed, empty becomes null.
class Values {
  const Values(this._raw);

  final Map<String, Object?> _raw;

  String? text(String key) {
    final value = '${_raw[key] ?? ''}'.trim();
    return value.isEmpty ? null : value;
  }

  int cents(String key) => toCents(text(key));
  double decimal(String key) => toDecimal(text(key));
  int integer(String key) => int.tryParse(text(key) ?? '') ?? 0;
  bool flag(String key) => _raw[key] == true;
}

/// Opens a form; stays open while the server refuses. True when saved.
Future<bool> showForm(
  BuildContext context,
  String title,
  List<Field> fields,
  Future<dynamic> Function(Values values) submit, {
  String save = 'Salvar',
  Widget? header,
}) async => await openPage<bool>(context, FormPage(title: title, fields: fields, submit: submit, save: save, header: header)) ?? false;

class FormPage extends StatefulWidget {
  const FormPage({super.key, required this.title, required this.fields, required this.submit, this.save = 'Salvar', this.header});

  final String title;
  final List<Field> fields;
  final Future<dynamic> Function(Values values) submit;
  final String save;
  final Widget? header;

  @override
  State<FormPage> createState() => _FormPageState();
}

class _FormPageState extends State<FormPage> {
  late final Map<String, Object?> _values = {
    for (final field in widget.fields)
      field.key: switch (field.kind) {
        Kind.toggle => field.initial == true,
        Kind.choice => field.options.containsKey('${field.initial}') ? '${field.initial}' : field.options.keys.firstOrNull,
        _ => '${field.initial ?? ''}',
      },
  };
  bool _busy = false;

  Future<void> _save() async {
    final missing = widget.fields.where((field) => field.required && '${_values[field.key] ?? ''}'.trim().isEmpty).firstOrNull;
    if (missing != null) {
      toast(context, 'Preencha: ${missing.label}.');
      return;
    }
    setState(() => _busy = true);
    final saved = await attempt(context, () => widget.submit(Values(_values)));
    if (!mounted) return;
    setState(() => _busy = false);
    if (saved) Navigator.pop(context, true);
  }

  Widget _input(Field field) {
    final label = field.required ? '${field.label} *' : field.label;
    switch (field.kind) {
      case Kind.toggle:
        return SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(field.label),
          subtitle: field.help == null ? null : Text(field.help!),
          value: _values[field.key] == true,
          onChanged: (on) => setState(() => _values[field.key] = on),
        );
      case Kind.choice:
        return DropdownButtonFormField<String>(
          initialValue: _values[field.key] as String?,
          isExpanded: true,
          decoration: InputDecoration(labelText: label, helperText: field.help, helperMaxLines: 3),
          items: [
            for (final option in field.options.entries)
              DropdownMenuItem(
                value: option.key,
                child: Text(option.value, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (value) => setState(() => _values[field.key] = value),
        );
      case Kind.date:
        final value = '${_values[field.key] ?? ''}';
        return InkWell(
          onTap: () async {
            final picked = await showDatePicker(
              context: context,
              initialDate: DateTime.tryParse(value) ?? DateTime.now(),
              firstDate: DateTime(2020),
              lastDate: DateTime(2100),
            );
            if (picked != null) setState(() => _values[field.key] = isoDay(picked));
          },
          child: InputDecorator(
            decoration: InputDecoration(labelText: label, helperText: field.help, suffixIcon: const Icon(Icons.calendar_today)),
            child: Text(value.isEmpty ? 'Escolher' : brDay(value)),
          ),
        );
      default:
        return TextFormField(
          initialValue: _values[field.key] as String,
          obscureText: field.kind == Kind.password,
          minLines: field.kind == Kind.multiline ? 3 : 1,
          maxLines: field.kind == Kind.multiline ? 6 : 1,
          keyboardType: switch (field.kind) {
            Kind.money || Kind.decimal => const TextInputType.numberWithOptions(decimal: true, signed: true),
            Kind.integer => TextInputType.number,
            Kind.phone => TextInputType.phone,
            Kind.email => TextInputType.emailAddress,
            Kind.multiline => TextInputType.multiline,
            _ => TextInputType.text,
          },
          decoration: InputDecoration(labelText: label, helperText: field.help, helperMaxLines: 3, prefixText: field.kind == Kind.money ? 'R\$ ' : null),
          onChanged: (value) => _values[field.key] = value,
        );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title)),
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.header != null) widget.header!,
          for (final field in widget.fields) Padding(padding: const EdgeInsets.only(bottom: 14), child: _input(field)),
          FilledButton(onPressed: _busy ? null : _save, child: Text(_busy ? 'Aguarde…' : widget.save)),
        ],
      ),
    ),
  );
}

/// Shows a short menu of actions for one record.
Future<void> chooseAction(BuildContext context, String title, List<(IconData, String, Future<void> Function())> actions) async {
  final chosen = await showModalBottomSheet<Future<void> Function()>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          ListTile(title: Text(title, style: Theme.of(context).textTheme.titleMedium)),
          for (final (icon, label, run) in actions) ListTile(leading: Icon(icon), title: Text(label), onTap: () => Navigator.pop(context, run)),
        ],
      ),
    ),
  );
  await chosen?.call();
}

/// Money on the right of a list line.
Widget amount(num cents) => Text(brl(cents), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15));
