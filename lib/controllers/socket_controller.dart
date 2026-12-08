import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/smart_socket.dart';
import '../models/smart_socket_starter_config.dart';
import '../services/cozylife_client.dart';
import '../services/cozylife_protocol.dart';
import '../services/lan_scanner_service.dart';
import '../services/socket_storage_service.dart';

/// Controller utama untuk menyinkronkan, mengontrol, dan memindai Smart Socket.
class SocketController extends ChangeNotifier {
  SocketController({
    required this.client,
    required this.scanner,
    required this.storage,
    this.autoRefreshInterval = const Duration(seconds: 5),
    this.autoRelocateCooldown = const Duration(seconds: 30),
    this.enableAutoRelocate = true,
  });

  final CozyLifeClientBase client;
  final LanScannerService scanner;
  final SocketStorageService storage;
  final Duration autoRefreshInterval;
  final Duration autoRelocateCooldown;
  final bool enableAutoRelocate;

  final List<SmartSocket> _sockets = [];
  SmartSocketStarterConfig _starterConfig = SmartSocketStarterConfig.fallback();
  Timer? _autoRefreshTimer;
  DateTime? _lastAutoRelocateAt;
  bool _isDisposed = false;
  bool _isInitialized = false;
  bool _isRefreshingAll = false;
  bool _isScanning = false;
  bool _isRelocating = false;
  bool _autoRefreshEnabled = true;
  int _scanScanned = 0;
  int _scanTotal = 254;
  String? _lastGlobalMessage;

  List<SmartSocket> get sockets => List.unmodifiable(_sockets);
  SmartSocketStarterConfig get starterConfig => _starterConfig;
  bool get isInitialized => _isInitialized;
  bool get isRefreshingAll => _isRefreshingAll;
  bool get isScanning => _isScanning;
  bool get isRelocating => _isRelocating;
  bool get autoRefreshEnabled => _autoRefreshEnabled;
  int get scanScanned => _scanScanned;
  int get scanTotal => _scanTotal;
  String? get lastGlobalMessage => _lastGlobalMessage;

  int get onlineCount => _sockets.where((s) => s.isOnline).length;
  int get activeCount => _sockets.where((s) => s.isOnline && s.isOn).length;
  int get totalPowerWatts => _sockets
      .where((s) => s.isOnline)
      .fold<int>(0, (sum, s) => sum + (s.powerWatts ?? 0));

  Future<void> initialize({bool startTimer = true}) async {
    _starterConfig = await _storageLoadStarter();
    final loaded = await storage.loadSockets();
    if (_isDisposed) return;

    _sockets
      ..clear()
      ..addAll(loaded);
    _isInitialized = true;
    _safeNotify();

    await refreshAll();
    if (startTimer && !_isDisposed) {
      _startAutoRefreshTimer();
    }
  }

  void setAutoRefresh(bool enabled) {
    if (_autoRefreshEnabled == enabled) return;
    _autoRefreshEnabled = enabled;
    if (enabled) {
      _startAutoRefreshTimer();
    } else {
      _autoRefreshTimer?.cancel();
      _autoRefreshTimer = null;
    }
    _safeNotify();
  }

  void _startAutoRefreshTimer() {
    _autoRefreshTimer?.cancel();
    if (!_autoRefreshEnabled || _isDisposed) return;
    _autoRefreshTimer = Timer.periodic(autoRefreshInterval, (_) {
      if (_isScanning ||
          _isRelocating ||
          _isRefreshingAll ||
          !_autoRefreshEnabled) {
        return;
      }
      unawaited(refreshAll(silent: true));
    });
  }

  Future<void> refreshAll({
    bool silent = false,
    bool allowAutoRelocate = true,
  }) async {
    if (_isRefreshingAll || _sockets.isEmpty) return;
    _isRefreshingAll = true;
    if (!silent) {
      _lastGlobalMessage = null;
      _safeNotify();
    }

    try {
      final ids = _sockets.map((s) => s.id).toList(growable: false);
      await Future.wait(ids.map((id) => refreshSocket(id, skipIfBusy: true)));
    } finally {
      _isRefreshingAll = false;
      _safeNotify();
    }

    if (_isDisposed || !allowAutoRelocate || !enableAutoRelocate) return;
    if (!_starterConfig.network.autoRelocateByMac ||
        _isScanning ||
        _isRelocating) {
      return;
    }

    final hasOfflineTrackable = _sockets.any(
      (s) => !s.isOnline && (s.mac != null || s.did != null),
    );
    if (!hasOfflineTrackable) return;

    final now = DateTime.now();
    final cooldownPassed = _lastAutoRelocateAt == null ||
        now.difference(_lastAutoRelocateAt!) >= autoRelocateCooldown;

    if (!silent || cooldownPassed) {
      await relocateOfflineSockets(silent: silent);
    }
  }

  Future<void> refreshSocket(String id, {bool skipIfBusy = false}) async {
    final index = _indexOfId(id);
    if (index < 0) return;
    final current = _sockets[index];
    if (skipIfBusy && current.isBusy) return;

    try {
      var updated = current;
      var configChanged = false;

      if (!updated.isOnline ||
          updated.pid == null ||
          updated.did == null ||
          updated.mac == null ||
          updated.rssi == null) {
        final info = await client.fetchInfo(updated.ip, port: updated.port);

        if (!_matchesIdentity(updated, info)) {
          await _handleIdentityMismatch(updated, info);
          return;
        }

        final normalizedMac = SmartSocket.normalizeMac(info.mac);
        updated = updated.copyWith(
          did: info.did.isNotEmpty ? info.did : updated.did,
          pid: info.pid.isNotEmpty ? info.pid : updated.pid,
          dtp: info.dtp.isNotEmpty ? info.dtp : updated.dtp,
          mac: normalizedMac ?? updated.mac,
          firmwareVersion: info.sv ?? updated.firmwareVersion,
          rssi: info.rssi ?? updated.rssi,
        );
        configChanged = true;
      }

      final includeMetering = updated.pid == null ||
          updated.pid == '2MWESf' ||
          updated.hasMeteringData;
      final state = await client.queryState(
        updated.ip,
        port: updated.port,
        includeMetering: includeMetering,
      );

      updated = updated.copyWith(
        isOn: state.isOn,
        isOnline: true,
        powerWatts: state.powerWatts ?? updated.powerWatts,
        voltageVolts: state.voltageVolts ?? updated.voltageVolts,
        currentMa: state.currentMa ?? updated.currentMa,
        energyWh: state.energyWh ?? updated.energyWh,
        totalEnergyRaw: state.totalEnergyRaw ?? updated.totalEnergyRaw,
        lastUpdated: DateTime.now(),
        lastError: null,
      );

      _replaceSocket(id, updated);
      if (configChanged) {
        await storage.saveSockets(_sockets);
      }
    } catch (err) {
      final latest = _findById(id);
      if (latest != null) {
        _replaceSocket(
          id,
          latest.copyWith(
            isOnline: false,
            lastError: err.toString(),
          ),
        );
      }
    }
  }

  /// Melacak IP baru untuk socket offline menggunakan MAC/DID di jaringan lokal.
  Future<int> relocateOfflineSockets({bool silent = false}) async {
    if (_isRelocating || _isScanning) return 0;

    final offlineTargets = _sockets
        .where((s) => !s.isOnline && (s.mac != null || s.did != null))
        .toList(growable: false);
    if (offlineTargets.isEmpty) return 0;

    _isRelocating = true;
    _lastAutoRelocateAt = DateTime.now();
    _scanScanned = 0;
    _scanTotal = 254;
    if (!silent) {
      _safeNotify();
    } else {
      _safeNotify();
    }

    try {
      final targetMacs = offlineTargets
          .map((s) => SmartSocket.normalizeMac(s.mac))
          .whereType<String>()
          .toSet();
      final targetDids = offlineTargets
          .map((s) => s.did?.trim())
          .whereType<String>()
          .where((d) => d.isNotEmpty)
          .toSet();
      final skipIps = _sockets
          .where((s) => s.isOnline)
          .map((s) => s.ip)
          .toSet();

      final prefix = await scanner.detectLocalSubnetPrefix();
      final discovered = await scanner.scanSubnet(
        prefix,
        skipIps: skipIps,
        targetMacs: targetMacs,
        targetDids: targetDids,
        onProgress: (scanned, total) {
          _scanScanned = scanned;
          _scanTotal = total;
          _safeNotify();
        },
      );

      final relocated = _mergeDiscoveredDevices(
        discovered,
        addUnmatched: false,
        relocateOnlyIds: offlineTargets.map((s) => s.id).toSet(),
      );

      if (relocated.updated > 0) {
        await storage.saveSockets(_sockets);
      }
      return relocated.updated;
    } finally {
      _isRelocating = false;
      _safeNotify();
    }
  }

  /// Mengubah status nyala/mati satu soket. Mengembalikan pesan error jika gagal.
  Future<String?> toggleSocket(String id, {bool? targetState}) async {
    final current = _findById(id);
    if (current == null || current.isBusy) return null;

    final nextState = targetState ?? !current.isOn;
    _replaceSocket(id, current.copyWith(isBusy: true, lastError: null));

    try {
      final includeMetering = current.pid == null ||
          current.pid == '2MWESf' ||
          current.hasMeteringData;
      final newState = await client.setSwitch(
        current.ip,
        nextState,
        port: current.port,
        includeMetering: includeMetering,
      );

      final latest = _findById(id) ?? current;
      _replaceSocket(
        id,
        latest.copyWith(
          isOn: newState.isOn,
          isOnline: true,
          isBusy: false,
          powerWatts:
              newState.powerWatts ?? (newState.isOn ? latest.powerWatts : 0),
          voltageVolts: newState.voltageVolts ?? latest.voltageVolts,
          currentMa:
              newState.currentMa ?? (newState.isOn ? latest.currentMa : 0),
          energyWh: newState.energyWh ?? latest.energyWh,
          totalEnergyRaw: newState.totalEnergyRaw ?? latest.totalEnergyRaw,
          lastUpdated: DateTime.now(),
          lastError: null,
        ),
      );
      return null;
    } catch (err) {
      final latest = _findById(id) ?? current;
      final message = err.toString();
      _replaceSocket(
        id,
        latest.copyWith(
          isBusy: false,
          isOnline: false,
          lastError: message,
        ),
      );
      return '${latest.name}: $message';
    }
  }

  /// Menyalakan atau mematikan seluruh soket sekaligus.
  Future<int> turnAll(bool turnOn) async {
    final ids = _sockets.map((s) => s.id).toList(growable: false);
    final errors = await Future.wait(
      ids.map((id) => toggleSocket(id, targetState: turnOn)),
    );
    return errors.whereType<String>().length;
  }

  Future<String> detectSubnetPrefix() => scanner.detectLocalSubnetPrefix();

  /// Memindai jaringan lokal, mencocokkan berdasarkan DID/MAC agar nama kustom terjaga.
  Future<({int totalFound, int added, int updated})> scanLan({
    String? subnetPrefix,
  }) async {
    if (_isScanning || _isRelocating) {
      return (totalFound: 0, added: 0, updated: 0);
    }

    _isScanning = true;
    _scanScanned = 0;
    _scanTotal = 254;
    _safeNotify();

    try {
      final prefix = subnetPrefix ?? await scanner.detectLocalSubnetPrefix();
      final discovered = await scanner.scanSubnet(
        prefix,
        onProgress: (scanned, total) {
          _scanScanned = scanned;
          _scanTotal = total;
          _safeNotify();
        },
      );

      final result = _mergeDiscoveredDevices(discovered, addUnmatched: true);
      if (result.added > 0 || result.updated > 0) {
        await storage.saveSockets(_sockets);
      }

      return (
        totalFound: discovered.length,
        added: result.added,
        updated: result.updated,
      );
    } finally {
      _isScanning = false;
      _safeNotify();
    }
  }

  Future<String?> addManualSocket({
    required String name,
    required String ip,
    int port = CozyLifeProtocol.defaultPort,
  }) async {
    final cleanIp = ip.trim();
    final cleanName = name.trim();
    if (_sockets.any((s) => s.ip == cleanIp && s.port == port)) {
      return 'Alamat $cleanIp:$port sudah ada di daftar.';
    }

    final id = 'manual_${cleanIp}_$port';
    final socket = SmartSocket(
      id: id,
      name: cleanName.isNotEmpty ? cleanName : 'Socket $cleanIp',
      ip: cleanIp,
      port: port,
    );

    _sockets.add(socket);
    await storage.saveSockets(_sockets);
    _safeNotify();

    await refreshSocket(id);
    return null;
  }

  Future<String?> updateSocket({
    required String id,
    required String name,
    required String ip,
    int port = CozyLifeProtocol.defaultPort,
  }) async {
    final index = _indexOfId(id);
    if (index < 0) return 'Socket tidak ditemukan.';

    final cleanIp = ip.trim();
    final cleanName = name.trim();
    final duplicate = _sockets.any(
      (s) => s.id != id && s.ip == cleanIp && s.port == port,
    );
    if (duplicate) {
      return 'Alamat $cleanIp:$port sudah digunakan socket lain.';
    }

    final current = _sockets[index];
    final ipChanged = current.ip != cleanIp || current.port != port;
    _sockets[index] = current.copyWith(
      name: cleanName.isNotEmpty ? cleanName : current.name,
      ip: cleanIp,
      port: port,
      isOnline: ipChanged ? false : current.isOnline,
      lastError: ipChanged ? null : current.lastError,
    );

    await storage.saveSockets(_sockets);
    _safeNotify();

    if (ipChanged) {
      await refreshSocket(id);
    }
    return null;
  }

  Future<void> removeSocket(String id) async {
    _sockets.removeWhere((s) => s.id == id);
    await storage.saveSockets(_sockets);
    _safeNotify();
  }

  Future<void> resetToDefaults() async {
    _starterConfig = await _storageLoadStarter();
    final seeded = _starterConfig.sockets.where((s) => s.enabled).toList();
    _sockets
      ..clear()
      ..addAll(seeded);
    await storage.saveSockets(_sockets);
    _safeNotify();
    await refreshAll();
  }

  String exportStarterJson() {
    return storage.exportStarterJson(_sockets, baseConfig: _starterConfig);
  }

  Future<String?> importStarterJson(String rawJson) async {
    try {
      final parsed = SmartSocketStarterConfig.parseSocketsInput(rawJson);
      _sockets
        ..clear()
        ..addAll(parsed.where((s) => s.enabled));
      await storage.saveSockets(_sockets);
      _safeNotify();
      await refreshAll();
      return null;
    } on FormatException catch (e) {
      return e.message;
    } catch (e) {
      return 'JSON tidak valid: $e';
    }
  }

  bool _matchesIdentity(SmartSocket socket, CozyLifeDeviceInfo info) {
    final socketDid = socket.did?.trim();
    final infoDid = info.did.trim();
    if (socketDid != null &&
        socketDid.isNotEmpty &&
        infoDid.isNotEmpty &&
        socketDid != infoDid) {
      return false;
    }

    final socketMac = SmartSocket.normalizeMac(socket.mac);
    final infoMac = SmartSocket.normalizeMac(info.mac);
    if (socketMac != null && infoMac != null && socketMac != infoMac) {
      return false;
    }

    return true;
  }

  Future<void> _handleIdentityMismatch(
    SmartSocket current,
    CozyLifeDeviceInfo actualInfo,
  ) async {
    _replaceSocket(
      current.id,
      current.copyWith(
        isOnline: false,
        lastError: 'IP berubah (MAC tidak cocok), melacak IP baru...',
      ),
    );

    final ownerIdx = _findIdentityIndex(actualInfo);
    if (ownerIdx >= 0 && _sockets[ownerIdx].id != current.id) {
      final owner = _sockets[ownerIdx];
      _sockets[ownerIdx] = owner.copyWith(
        ip: current.ip,
        port: current.port,
        rssi: actualInfo.rssi ?? owner.rssi,
        firmwareVersion: actualInfo.sv ?? owner.firmwareVersion,
        isOnline: false,
        lastError: null,
      );
      await storage.saveSockets(_sockets);
      _safeNotify();
      await refreshSocket(owner.id, skipIfBusy: true);
    }
  }

  int _findIdentityIndex(CozyLifeDeviceInfo info) {
    final did = info.did.trim();
    final normMac = SmartSocket.normalizeMac(info.mac);

    return _sockets.indexWhere((s) {
      if (did.isNotEmpty && s.did == did) return true;
      if (normMac != null && SmartSocket.normalizeMac(s.mac) == normMac) {
        return true;
      }
      return false;
    });
  }

  /// Pencocokan dua tahap:
  /// 1) Cocokkan DID/MAC terlebih dahulu di seluruh daftar.
  /// 2) Hanya cocokkan IP jika socket belum punya DID maupun MAC (entri manual baru).
  int _findMatchingSocketIndex(CozyLifeDeviceInfo info, String ip) {
    final byIdentity = _findIdentityIndex(info);
    if (byIdentity >= 0) return byIdentity;

    return _sockets.indexWhere(
      (s) => s.ip == ip && s.did == null && s.mac == null,
    );
  }

  ({int added, int updated}) _mergeDiscoveredDevices(
    List<CozyLifeProbeResult> discovered, {
    required bool addUnmatched,
    Set<String>? relocateOnlyIds,
  }) {
    var added = 0;
    var updated = 0;

    for (final item in discovered) {
      final normMac = SmartSocket.normalizeMac(item.info.mac);
      final did = item.info.did.trim();
      final existingIdx = _findMatchingSocketIndex(item.info, item.ip);

      if (existingIdx >= 0) {
        final existing = _sockets[existingIdx];
        if (relocateOnlyIds != null &&
            !relocateOnlyIds.contains(existing.id)) {
          continue;
        }
        _sockets[existingIdx] = existing.copyWith(
          ip: item.ip,
          port: item.port,
          mac: normMac ?? existing.mac,
          did: did.isNotEmpty ? did : existing.did,
          pid: item.info.pid.isNotEmpty ? item.info.pid : existing.pid,
          dtp: item.info.dtp.isNotEmpty ? item.info.dtp : existing.dtp,
          firmwareVersion: item.info.sv ?? existing.firmwareVersion,
          rssi: item.info.rssi ?? existing.rssi,
          isOnline: true,
          isOn: item.state?.isOn ?? existing.isOn,
          powerWatts: item.state?.powerWatts ?? existing.powerWatts,
          voltageVolts: item.state?.voltageVolts ?? existing.voltageVolts,
          currentMa: item.state?.currentMa ?? existing.currentMa,
          energyWh: item.state?.energyWh ?? existing.energyWh,
          totalEnergyRaw: item.state?.totalEnergyRaw ?? existing.totalEnergyRaw,
          lastUpdated: DateTime.now(),
          lastError: null,
        );
        updated++;
      } else if (addUnmatched) {
        final newId = did.isNotEmpty
            ? did
            : (normMac ?? '${item.ip}:${item.port}');
        final newIndex = _sockets.length + 1;
        _sockets.add(
          SmartSocket(
            id: newId,
            name: 'Socket $newIndex',
            ip: item.ip,
            port: item.port,
            mac: normMac,
            did: did.isNotEmpty ? did : null,
            pid: item.info.pid.isNotEmpty ? item.info.pid : null,
            dtp: item.info.dtp.isNotEmpty ? item.info.dtp : null,
            firmwareVersion: item.info.sv,
            rssi: item.info.rssi,
            isOnline: true,
            isOn: item.state?.isOn ?? false,
            powerWatts: item.state?.powerWatts,
            voltageVolts: item.state?.voltageVolts,
            currentMa: item.state?.currentMa,
            energyWh: item.state?.energyWh,
            totalEnergyRaw: item.state?.totalEnergyRaw,
            lastUpdated: DateTime.now(),
          ),
        );
        added++;
      }
    }

    return (added: added, updated: updated);
  }

  Future<SmartSocketStarterConfig> _storageLoadStarter() {
    return storage.loadStarterConfig();
  }

  int _indexOfId(String id) => _sockets.indexWhere((s) => s.id == id);

  SmartSocket? _findById(String id) {
    final idx = _indexOfId(id);
    return idx >= 0 ? _sockets[idx] : null;
  }

  void _replaceSocket(String id, SmartSocket updated) {
    final idx = _indexOfId(id);
    if (idx >= 0) {
      _sockets[idx] = updated;
      _safeNotify();
    }
  }

  void _safeNotify() {
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _autoRefreshTimer?.cancel();
    super.dispose();
  }
}
