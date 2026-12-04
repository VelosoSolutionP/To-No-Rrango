import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/storage.dart';
import '../core/widgets.dart';
import 'store_home.dart';

/// Sign in of the store's team; a valid session goes straight in.
class StoreGate extends StatefulWidget {
  const StoreGate({super.key});

  @override
  State<StoreGate> createState() => _StoreGateState();
}

class _StoreGateState extends State<StoreGate> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  Json? _session;
  bool _loading = true;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    SessionStore.load().catchError((Object _) => null).then((session) {
      if (mounted) {
        setState(() {
          _session = session;
          _loading = false;
        });
      }
    });
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    setState(() => _sending = true);
    try {
      final session = await Api().post('/api/auth/login', {'email': _email.text.trim(), 'password': _password.text}) as Json;
      await SessionStore.save(session);
      _password.clear();
      if (mounted) setState(() => _session = session);
    } catch (error) {
      if (mounted) toast(context, error);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _signOut() async {
    await SessionStore.clear();
    if (mounted) setState(() => _session = null);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_session != null) return StoreHome(session: _session!, onSignOut: _signOut);
    return Scaffold(
      appBar: AppBar(title: const Text('Entrar na loja')),
      body: AutofillGroup(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text('Use o mesmo e-mail e senha do painel.'),
            const SizedBox(height: 16),
            TextField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              autofillHints: const [AutofillHints.email],
              decoration: const InputDecoration(labelText: 'E-mail'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _password,
              obscureText: true,
              autofillHints: const [AutofillHints.password],
              onSubmitted: (_) => _signIn(),
              decoration: const InputDecoration(labelText: 'Senha'),
            ),
            const SizedBox(height: 16),
            FilledButton(onPressed: _sending ? null : _signIn, child: Text(_sending ? 'Entrando…' : 'Entrar')),
          ],
        ),
      ),
    );
  }
}
