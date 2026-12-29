import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../models/station.dart';
import '../services/alert_engine.dart';
import '../services/background.dart';
import '../services/location_service.dart';
import '../services/notification_service.dart';
import '../services/settings.dart';
import '../services/speech_service.dart';
import '../services/station_repository.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final _repo = StationRepository();
  final _speech = SpeechService();
  final _loc = LocationService();
  final _notif = NotificationService();
  final _settings = Settings();
  final _bg = BackgroundTracking();

  StreamSubscription<TrackStatus?>? _sub;

  List<Station> _stations = [];
  bool _loading = true;
  bool _running = false;
  bool _introSeen = false;
  bool _voice = false;
  String? _error;

  /// Missing permissions that would block alerts even while tracking is on.
  bool _notifOff = false;
  bool _needsAlways = false;

  /// Permission dialogs move the app to the back and front during the first-run questions; stay out of it.
  bool _busy = false;

  String? _nextName;
  double? _nextDist;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _init();
  }

  /// Check permissions again when returning from a permission dialog or the phone's settings.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_loading) _sync();
  }

  /// Whenever the app comes to the front: make sure wanted tracking is running, and show problems.
  Future<void> _sync() async {
    if (!_introSeen || _busy) return;
    if (await _settings.trackingWanted()) {
      final problem = await _loc.problem();
      if (!mounted) return;
      if (problem != null) {
        setState(() => _error = problem);
      } else if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        await _start();
      }
    }
    await _checkPermissions();
  }

  Future<void> _checkPermissions() async {
    final notifOff = !await _notif.isAllowed();
    final needsAlways = Platform.isIOS && !await _loc.hasAlways();
    if (!mounted) return;
    setState(() {
      _notifOff = notifOff;
      _needsAlways = needsAlways;
    });
  }

  Future<void> _init() async {
    await _notif.init();
    await _bg.configure();
    await _speech.init();
    final list = await _repo.loadAll();
    final voice = await _settings.voiceEnabled();
    final introSeen = await _settings.introSeen();
    if (!mounted) return;
    setState(() {
      _stations = list;
      _voice = voice;
      _introSeen = introSeen;
      _loading = false;
    });
    _sub = _bg.status().listen((s) {
      if (mounted) {
        setState(() {
          _nextName = s?.name;
          _nextDist = s?.distM;
        });
      }
    });
    await _sync(); // starts without asking if permissions were granted before
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sub?.cancel();
    _speech.stop();
    super.dispose();
  }

  /// First launch: asks for notifications, then location, and then starts tracking.
  Future<void> _grantAndStart() async {
    _busy = true;
    try {
      await _notif.requestPermission();
      await _settings.setIntroSeen();
      if (mounted) setState(() => _introSeen = true);
      await _start();
      if (_running) await _bg.requestAlways(); // iOS shows the second question separately
    } finally {
      _busy = false;
    }
    await _checkPermissions();
  }

  Future<void> _start() async {
    // Permissions must be granted before the service starts.
    final err = await _loc.ensurePermission();
    if (!mounted) return;
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    await _settings.setTrackingWanted(true);
    await _bg.start();
    if (!mounted) return;
    setState(() {
      _running = true;
      _error = null;
    });
  }

  Future<void> _stop() async {
    await _settings.setTrackingWanted(false);
    await _bg.stop();
    setState(() {
      _running = false;
      _nextName = null;
      _nextDist = null;
    });
  }

  Future<void> _setVoice(bool v) async {
    setState(() => _voice = v);
    await _settings.setVoiceEnabled(v);
    if (v) _speech.speak('Sesli okuma açık.');
  }

  // ---------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Kantar Uyarı',
                  style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text(_countText(), style: const TextStyle(color: Colors.white54)),
              const Spacer(),
              if (!_introSeen) _intro() else _status(),
              if (_error != null) ...[
                const SizedBox(height: 16),
                Text(_error!, style: const TextStyle(color: Colors.redAccent, fontSize: 16)),
                TextButton(onPressed: _loc.openSettings, child: const Text('Ayarları aç')),
              ] else if (_introSeen && _notifOff)
                _warning('Bildirim izni kapalı: uyarılar görünmez ve korna çalmaz.')
              else if (_introSeen && _needsAlways)
                _warning('Uygulamayı kaydırıp kapatınca da uyarı gelsin diye ayarlardan '
                    'Konum > "Her Zaman" seçin.'),
              const Spacer(),
              if (_introSeen) ...[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Sesli okuma'),
                  subtitle: const Text('Kornadan sonra mesafeyi sesle de söyler'),
                  value: _voice,
                  onChanged: _setVoice,
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _notif.showTest,
                    icon: const Icon(Icons.campaign_outlined),
                    label: const Text('Uyarı sesini dene'),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              const Text(
                'Liste eksik olabilir. Yol işaretlerinin yerine geçmez.',
                style: TextStyle(color: Colors.white38, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _countText() {
    final verified = _stations.where((s) => s.verified).length;
    return '$verified denetim istasyonu, ${_stations.length - verified} doğrulanmamış kantar';
  }

  Widget _warning(String text) => Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(text,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.orangeAccent, fontSize: 15)),
            TextButton(onPressed: _loc.openSettings, child: const Text('Ayarları aç')),
          ],
        ),
      );

  Widget _intro() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Icon(Icons.local_shipping_outlined, size: 64, color: Colors.amber),
        const SizedBox(height: 16),
        const Text(
          'Kantarın bulunduğu yolda ona doğru giderken 10 km ve 1 km kala '
          'korna sesli bir bildirim alırsınız.',
          style: TextStyle(fontSize: 17),
        ),
        const SizedBox(height: 12),
        const Text(
          'Bunun için iki izin gerekiyor:\n'
          '• Bildirim: uyarıları gösterebilmek için\n'
          '• Konum: yaklaştığınızı anlamak için. Önce "Uygulamayı kullanırken", '
          'sonra sorulursa "Her Zaman" seçin; böylece uygulama kapalıyken de uyarır.',
          style: TextStyle(fontSize: 15, color: Colors.white70),
        ),
        const SizedBox(height: 24),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
          onPressed: _grantAndStart,
          child: const Text('İzin ver ve başlat', style: TextStyle(fontSize: 18)),
        ),
      ],
    );
  }

  Widget _status() {
    final next = _nextName;
    final dist = _nextDist;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(
          _running ? Icons.check_circle : Icons.pause_circle,
          size: 72,
          color: _running ? Colors.greenAccent : Colors.white38,
        ),
        const SizedBox(height: 12),
        Text(
          _running ? 'Takip açık' : 'Takip kapalı',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Text(
          _running
              ? 'Telefonu kilitleyebilir, başka uygulamaya geçebilirsiniz.\n'
                  'Kantara yaklaşınca bildirim gelir.'
              : 'Uyarı almak için takibi başlatın.',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white70),
        ),
        if (_running && next != null && dist != null) ...[
          const SizedBox(height: 16),
          Text(
            'Sıradaki kantar: $next · ${formatDistanceShort(dist)}',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, color: Colors.amber),
          ),
        ],
        const SizedBox(height: 24),
        _running
            ? OutlinedButton(
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                onPressed: _stop,
                child: const Text('Durdur'),
              )
            : FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                onPressed: _start,
                child: const Text('Başlat'),
              ),
      ],
    );
  }
}
