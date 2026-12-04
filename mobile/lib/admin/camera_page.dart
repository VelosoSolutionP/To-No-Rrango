import 'dart:async';

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/api.dart';
import 'kit.dart';

/// The phone itself as the kitchen camera: one picture every few seconds, no sound, nothing recorded.
class KitchenCameraPage extends StatefulWidget {
  const KitchenCameraPage(this.panel, {super.key});

  final Panel panel;

  @override
  State<KitchenCameraPage> createState() => _KitchenCameraPageState();
}

class _KitchenCameraPageState extends State<KitchenCameraPage> with WidgetsBindingObserver {
  Json? _settings;
  CameraController? _camera;
  Timer? _timer;
  bool _agreed = false;
  bool _sending = false;
  String? _error;

  String get _base => '${widget.panel.base}/kitchen-camera';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _stop();
      if (mounted) setState(() {});
    }
  }

  Future<void> _load() async {
    try {
      final settings = await widget.panel.api.get(_base) as Json;
      if (mounted) setState(() => _settings = settings);
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _camera?.dispose();
    _camera = null;
    WakelockPlus.disable().catchError((Object _) {});
  }

  Future<void> _start() async {
    setState(() => _error = null);
    try {
      final cameras = await availableCameras();
      final chosen = cameras.where((c) => c.lensDirection == CameraLensDirection.back).firstOrNull ?? cameras.first;
      final controller = CameraController(chosen, ResolutionPreset.medium, enableAudio: false);
      await controller.initialize();
      await controller.setFlashMode(FlashMode.off).catchError((Object _) {});
      if (!mounted) return await controller.dispose();
      WakelockPlus.enable().catchError((Object _) {});
      setState(() => _camera = controller);
      _timer = Timer.periodic(const Duration(seconds: 3), (_) => _send());
    } catch (_) {
      if (mounted) setState(() => _error = 'Não consegui abrir a câmera. Permita o uso da câmera para o app.');
    }
  }

  Future<void> _send() async {
    final camera = _camera;
    if (camera == null || _sending) return;
    _sending = true;
    try {
      final picture = await camera.takePicture();
      await widget.panel.api.upload('$_base/frame', await picture.readAsBytes());
      if (mounted && _error != null) setState(() => _error = null);
    } catch (error) {
      if (mounted && _camera != null) setState(() => _error = '$error');
    } finally {
      _sending = false;
    }
  }

  Future<void> _enable(bool on) async {
    if (await attempt(context, () => widget.panel.api.put(_base, {'isEnabled': on, 'teamInformed': _agreed || _settings?['teamInformed'] == true}))) {
      if (!on) _stop();
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = _settings;
    final enabled = settings?['isEnabled'] == true;
    return Scaffold(
      appBar: AppBar(title: const Text('Câmera da cozinha')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('O cliente vê imagens da cozinha, a cada poucos segundos, somente enquanto o pedido dele está em preparo. Sem som e sem gravação.'),
          const SizedBox(height: 8),
          const Text('Use este celular ou tablet parado, apontado para a cozinha. Deixe esta tela aberta.'),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          if (settings != null && !enabled && widget.panel.canManage) ...[
            if (settings['teamInformed'] != true)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Avisei a equipe da cozinha sobre a câmera e vou deixar um aviso visível no local.'),
                value: _agreed,
                onChanged: (v) => setState(() => _agreed = v ?? false),
              ),
            FilledButton(onPressed: _agreed || settings['teamInformed'] == true ? () => _enable(true) : null, child: const Text('Ativar na loja')),
          ],
          if (settings != null && !enabled && !widget.panel.canManage) const Text('A câmera está desativada. Peça ao dono ou gerente para ativar.'),
          if (enabled) ...[
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () {
                if (_camera == null) {
                  _start();
                } else {
                  setState(_stop);
                }
              },
              child: Text(_camera == null ? 'Ligar a câmera deste aparelho' : 'Parar câmera'),
            ),
            if (_camera != null) Padding(padding: const EdgeInsets.only(top: 12), child: CameraPreview(_camera!)),
            if (widget.panel.canManage) TextButton(onPressed: () => _enable(false), child: const Text('Desativar na loja')),
          ],
        ],
      ),
    );
  }
}
