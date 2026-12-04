import 'dart:async';

import 'package:material_ui/material_ui.dart';

void toast(BuildContext context, Object message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text('$message')));
}

/// Loads, shows errors with a retry button and, when asked, refreshes by itself.
class Loader<T> extends StatefulWidget {
  const Loader({super.key, required this.load, required this.builder, this.every});

  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data, Future<void> Function() reload) builder;
  final Duration? every;

  @override
  State<Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<Loader<T>> with WidgetsBindingObserver {
  T? _data;
  Object? _error;
  Timer? _timer;
  bool _busy = false;
  bool _visible = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _reload();
    if (widget.every != null) {
      _timer = Timer.periodic(widget.every!, (_) {
        if (_visible) _reload();
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible = state == AppLifecycleState.resumed;
    if (_visible) _reload();
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _reload() async {
    if (_busy) return;
    _busy = true;
    try {
      final data = await widget.load();
      if (mounted) {
        setState(() {
          _data = data;
          _error = null;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    if (data != null) {
      return Column(
        children: [
          if (_error != null)
            Material(
              color: Theme.of(context).colorScheme.errorContainer,
              child: ListTile(dense: true, title: Text('$_error')),
            ),
          Expanded(child: widget.builder(context, data, _reload)),
        ],
      );
    }
    if (_error == null) return const Center(child: CircularProgressIndicator());
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('$_error', textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(onPressed: _reload, child: const Text('Tentar de novo')),
          ],
        ),
      ),
    );
  }
}

/// Asks for a short text; returns null when the person gives up.
Future<String?> askText(BuildContext context, {required String title, required String label, required String confirm, int minLength = 3}) {
  var value = '';
  return showDialog<String>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(title),
        content: TextField(
          autofocus: true,
          maxLength: 300,
          decoration: InputDecoration(labelText: label),
          onChanged: (text) => setState(() => value = text),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Voltar')),
          TextButton(onPressed: value.trim().length < minLength ? null : () => Navigator.pop(context, value.trim()), child: Text(confirm)),
        ],
      ),
    ),
  );
}
