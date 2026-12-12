import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart' as fbp;
import 'package:permission_handler/permission_handler.dart';

enum BluetoothConnectionState { disconnected, connecting, connected }

class BluetoothService extends ChangeNotifier {
  static const String defaultDeviceName = 'ESP32-Portao';
  static const String defaultServiceUuid = '4fafc201-1fb5-459e-8fcc-c5c9c331914b';
  static const String defaultCharacteristicUuid = 'beb5483e-36e1-4688-b7f5-ea07361b26a8';
  static const String defaultSecurityPin = '123456';
  static const Duration _defaultConnectTimeout = Duration(seconds: 8);
  static const Duration _androidScanWindow = Duration(seconds: 30);
  static const int _androidMaxScansPerWindow = 4;
  static const Duration _androidReconnectCooldown = Duration(milliseconds: 300);

  static final BigInt _fnvOffsetBasis = BigInt.parse('cbf29ce484222325', radix: 16);
  static final BigInt _fnvPrime = BigInt.parse('100000001b3', radix: 16);
  static final BigInt _mask64 = (BigInt.one << 64) - BigInt.one;

  // Singleton Pattern
  static final BluetoothService _instance = BluetoothService._internal();
  factory BluetoothService() => _instance;
  BluetoothService._internal();

  BluetoothConnectionState _connectionState = BluetoothConnectionState.disconnected;
  bool _autoOpen = true;
  bool _autoConnect = true;
  String _targetDeviceName = defaultDeviceName;
  String _connectedDeviceName = '';

  // Security & BLE Configuration properties
  String _securityPin = defaultSecurityPin;
  String _serviceUuid = defaultServiceUuid;
  String _characteristicUuid = defaultCharacteristicUuid;
  int _rssiThreshold = -65;
  Duration _scanTimeout = const Duration(seconds: 10);
  Duration _authTimeout = const Duration(seconds: 5);

  int _lastRssi = -100; // signal strength in dBm
  bool _isAuthenticated = false;
  bool _isLastConnectionSecure = false;
  bool _isTriggering = false;
  String? _lastError;

  // Real BLE properties
  fbp.BluetoothDevice? _connectedDevice;
  fbp.BluetoothDevice? _pendingDevice;
  fbp.BluetoothDevice? _lastKnownDevice;
  fbp.BluetoothCharacteristic? _targetCharacteristic;
  StreamSubscription<List<int>>? _notifySubscription;
  StreamSubscription<fbp.BluetoothConnectionState>? _connectionStateSubscription;
  Completer<String>? _responseCompleter;
  Completer<void>? _scanAbortCompleter;
  Future<void>? _activeDisconnectFuture;
  DateTime? _lastDisconnectAt;
  final List<DateTime> _recentScanTimestamps = [];
  int _connectionAttemptId = 0;

  // Getters
  BluetoothConnectionState get connectionState => _connectionState;
  bool get isConnected => _connectionState == BluetoothConnectionState.connected;
  bool get isConnecting => _connectionState == BluetoothConnectionState.connecting;
  bool get isDisconnected => _connectionState == BluetoothConnectionState.disconnected;
  bool get isDisconnecting => _activeDisconnectFuture != null;
  bool get isAuthenticated => _isAuthenticated;
  bool get autoOpen => _autoOpen;
  bool get autoConnect => _autoConnect;
  String get targetDeviceName => _targetDeviceName;
  String get connectedDeviceName => _connectedDeviceName;

  String get securityPin => _securityPin;
  String get serviceUuid => _serviceUuid;
  String get characteristicUuid => _characteristicUuid;
  int get rssiThreshold => _rssiThreshold;
  int get lastRssi => _lastRssi;
  bool get isLastConnectionSecure => _isLastConnectionSecure;
  String? get lastError => _lastError;

  String _envOrDefault(String key, String fallback) {
    if (!dotenv.isInitialized) return fallback;
    return dotenv.get(key, fallback: fallback);
  }

  // Initialize service settings with .env defaults and SharedPreferences persistence
  Future<void> init() async {
    final defaultAutoOpenValue = _envOrDefault('DEFAULT_AUTO_OPEN', 'true').toLowerCase() == 'true';
    final defaultAutoConnectValue = _envOrDefault('DEFAULT_AUTO_CONNECT', 'true').toLowerCase() == 'true';
    final defaultName = _envOrDefault('ESP32_DEVICE_NAME', defaultDeviceName);
    final defaultPin = _envOrDefault('ESP32_SECURITY_PIN', defaultSecurityPin);

    final newServiceUuid = _envOrDefault('ESP32_SERVICE_UUID', defaultServiceUuid).toLowerCase();
    if (_serviceUuid != newServiceUuid) {
      _lastKnownDevice = null;
    }
    _serviceUuid = newServiceUuid;
    _characteristicUuid = _envOrDefault('ESP32_CHARACTERISTIC_UUID', defaultCharacteristicUuid).toLowerCase();
    _rssiThreshold = int.tryParse(_envOrDefault('BLE_RSSI_THRESHOLD', '-65')) ?? -65;

    final scanSeconds = int.tryParse(_envOrDefault('BLE_SCAN_TIMEOUT', '10')) ?? 10;
    _scanTimeout = Duration(seconds: scanSeconds > 0 ? scanSeconds : 10);

    final authSeconds = int.tryParse(_envOrDefault('BLE_AUTH_TIMEOUT', '5')) ?? 5;
    _authTimeout = Duration(seconds: authSeconds > 0 ? authSeconds : 5);

    final prefs = await SharedPreferences.getInstance();
    _autoOpen = prefs.getBool('auto_open') ?? defaultAutoOpenValue;
    _autoConnect = prefs.getBool('auto_connect') ?? defaultAutoConnectValue;
    final loadedTargetName = prefs.getString('target_device_name') ?? defaultName;
    if (_targetDeviceName != loadedTargetName) {
      _lastKnownDevice = null;
    }
    _targetDeviceName = loadedTargetName;
    _securityPin = prefs.getString('security_pin') ?? defaultPin;

    notifyListeners();

    // If auto-connect is enabled, trigger connection attempt
    if (_autoConnect) {
      unawaited(connect());
    }
  }

  /// Calculates the unsigned 64-bit FNV-1a hash of `"$nonce:$pin"`
  /// formatted as 16 lowercase hexadecimal characters.
  static String computeFnv1a64Hex(String nonce, String pin) {
    final bytes = utf8.encode('$nonce:$pin');
    var hash = _fnvOffsetBasis;
    for (final b in bytes) {
      hash = hash ^ BigInt.from(b);
      hash = (hash * _fnvPrime) & _mask64;
    }
    return hash.toRadixString(16).padLeft(16, '0');
  }

  void _handleIncomingNotification(String message) {
    debugPrint("[SECURE BT] Notificação do ESP32: '$message'");
    final completer = _responseCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete(message);
    }
  }

  void _clearAuthAndConnectionState({String? error, bool clearError = false}) {
    _connectionState = BluetoothConnectionState.disconnected;
    _connectedDeviceName = '';
    _isAuthenticated = false;
    _isLastConnectionSecure = false;
    _targetCharacteristic = null;
    _connectedDevice = null;
    _pendingDevice = null;
    if (clearError) {
      _lastError = null;
    } else if (error != null) {
      _lastError = error;
    }

    _notifySubscription?.cancel();
    _notifySubscription = null;
    _connectionStateSubscription?.cancel();
    _connectionStateSubscription = null;

    final completer = _responseCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.completeError(StateError('Desconectado do dispositivo'));
    }
    _responseCompleter = null;

    notifyListeners();
  }

  void _handleDisconnect({String? error}) {
    debugPrint("[SECURE BT] Dispositivo desconectado.");
    final effectiveError = error ??
        (_connectionState == BluetoothConnectionState.connecting
            ? 'O ESP32 desconectou durante a conexão.'
            : null);
    _connectionAttemptId++;
    _lastDisconnectAt = DateTime.now();
    _clearAuthAndConnectionState(error: effectiveError);
  }

  /// Serializes underlying GATT disconnect so rapid reconnects never overlap
  /// with an in-progress teardown on Android/iOS.
  Future<void> _disconnectDeviceSafely(
    fbp.BluetoothDevice device, {
    bool cancelInProgress = false,
    bool? enforceAndroidDelay,
  }) {
    final prior = _activeDisconnectFuture;
    final future = () async {
      if (prior != null) {
        try {
          await prior;
        } catch (_) {}
      }
      try {
        final alreadyConnected = device.isConnected;
        final useDelay = enforceAndroidDelay ?? (cancelInProgress && !alreadyConnected);
        await device.disconnect(
          queue: !cancelInProgress,
          // Keep FBP's 2s workaround only when aborting an actively establishing connection
          androidDelay: useDelay ? 2000 : 0,
        );
      } catch (e) {
        debugPrint("[SECURE BT] Aviso ao desconectar dispositivo: $e");
      } finally {
        _lastDisconnectAt = DateTime.now();
      }
    }();

    _activeDisconnectFuture = future;
    future.whenComplete(() {
      if (identical(_activeDisconnectFuture, future)) {
        _activeDisconnectFuture = null;
        notifyListeners();
      }
    });
    return future;
  }

  Future<bool> _ensurePermissionsAndAdapterReady() async {
    // Request Bluetooth and Location permissions at runtime (especially for Android 12+)
    if (!kIsWeb && Platform.isAndroid) {
      final statuses = await [
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
        Permission.location,
      ].request();

      final bluetoothScanGranted = statuses[Permission.bluetoothScan]?.isGranted ?? false;
      final bluetoothConnectGranted = statuses[Permission.bluetoothConnect]?.isGranted ?? false;
      final locationGranted = statuses[Permission.location]?.isGranted ?? false;

      if (!bluetoothScanGranted || !bluetoothConnectGranted || !locationGranted) {
        debugPrint("[SECURE BT] Permissões necessárias de Bluetooth/Localização foram recusadas.");
        _clearAuthAndConnectionState(
          error: 'Permissões de Bluetooth/Localização necessárias foram recusadas.',
        );
        return false;
      }
    }

    if (await fbp.FlutterBluePlus.isSupported == false) {
      debugPrint("[SECURE BT] BLE não é suportado neste aparelho.");
      _clearAuthAndConnectionState(error: 'BLE não é suportado neste aparelho.');
      return false;
    }

    if (!kIsWeb && Platform.isAndroid) {
      final currentState = await fbp.FlutterBluePlus.adapterState
          .where((state) => state != fbp.BluetoothAdapterState.unknown)
          .first
          .timeout(
            const Duration(seconds: 2),
            onTimeout: () => fbp.FlutterBluePlus.adapterStateNow,
          );
      if (currentState != fbp.BluetoothAdapterState.on) {
        await fbp.FlutterBluePlus.turnOn();
      }
    } else {
      final adapterState = await fbp.FlutterBluePlus.adapterState
          .where((state) => state != fbp.BluetoothAdapterState.unknown)
          .first
          .timeout(
            const Duration(seconds: 3),
            onTimeout: () => fbp.FlutterBluePlus.adapterStateNow,
          );
      if (adapterState != fbp.BluetoothAdapterState.on) {
        debugPrint("[SECURE BT] Adaptador Bluetooth desligado ou indisponível ($adapterState).");
        _clearAuthAndConnectionState(error: 'Bluetooth desligado ou não autorizado.');
        return false;
      }
    }

    return true;
  }

  void _pruneScanTimestamps() {
    final cutoff = DateTime.now().subtract(_androidScanWindow);
    _recentScanTimestamps.removeWhere((t) => t.isBefore(cutoff));
  }

  bool _shouldReuseKnownDeviceBeforeScan() {
    if (_lastKnownDevice == null) return false;
    _pruneScanTimestamps();
    return _recentScanTimestamps.length >= _androidMaxScansPerWindow;
  }

  bool _matchesTargetDevice(fbp.ScanResult result, fbp.Guid targetServiceGuid) {
    final matchesService = result.advertisementData.serviceUuids.contains(targetServiceGuid);
    final matchesName = _targetDeviceName.isNotEmpty &&
        (result.device.platformName == _targetDeviceName ||
            result.advertisementData.advName == _targetDeviceName);
    return matchesService || matchesName;
  }

  Future<fbp.BluetoothDevice?> _scanForTargetDevice(
    fbp.Guid targetServiceGuid,
    int attemptId,
  ) async {
    if (fbp.FlutterBluePlus.isScanningNow) {
      await fbp.FlutterBluePlus.stopScan();
    }
    if (attemptId != _connectionAttemptId) return null;

    final deviceCompleter = Completer<fbp.BluetoothDevice>();
    final abortCompleter = Completer<void>();
    _scanAbortCompleter = abortCompleter;
    int? scannedRssi;
    StreamSubscription<List<fbp.ScanResult>>? scanSub;

    try {
      scanSub = fbp.FlutterBluePlus.onScanResults.listen(
        (results) {
          for (final r in results) {
            if (_matchesTargetDevice(r, targetServiceGuid)) {
              scannedRssi = r.rssi;
              if (!deviceCompleter.isCompleted) {
                deviceCompleter.complete(r.device);
              }
              break;
            }
          }
        },
        onError: (Object error) {
          if (!deviceCompleter.isCompleted) {
            deviceCompleter.completeError(error);
          }
        },
      );

      _recentScanTimestamps.add(DateTime.now());
      await fbp.FlutterBluePlus.startScan(
        withServices: [targetServiceGuid],
        withNames: (!kIsWeb && Platform.isAndroid && _targetDeviceName.isNotEmpty)
            ? [_targetDeviceName]
            : const [],
        timeout: _scanTimeout,
        androidScanMode: fbp.AndroidScanMode.lowLatency,
      );

      final foundDevice = await Future.any<fbp.BluetoothDevice?>([
        deviceCompleter.future.timeout(_scanTimeout),
        abortCompleter.future.then((_) => null),
      ]);

      if (foundDevice != null) {
        _lastRssi = scannedRssi ?? -100;
        _lastKnownDevice = foundDevice;
      }
      return foundDevice;
    } finally {
      if (identical(_scanAbortCompleter, abortCompleter)) {
        _scanAbortCompleter = null;
      }
      await scanSub?.cancel();
      // Mandatory fast-connect rule: stop scan IMMEDIATELY before calling connect()
      try {
        await fbp.FlutterBluePlus.stopScan();
      } catch (_) {}
    }
  }

  Future<void> _waitReconnectCooldownIfNeeded() async {
    if (kIsWeb || !Platform.isAndroid || _lastDisconnectAt == null) return;
    final elapsed = DateTime.now().difference(_lastDisconnectAt!);
    if (elapsed < _androidReconnectCooldown) {
      await Future<void>.delayed(_androidReconnectCooldown - elapsed);
    }
  }

  Future<void> _connectWithRetry(fbp.BluetoothDevice device, int attemptId) async {
    const maxAttempts = 2;
    for (int tryIndex = 1; tryIndex <= maxAttempts; tryIndex++) {
      if (attemptId != _connectionAttemptId) return;
      try {
        await _waitReconnectCooldownIfNeeded();
        if (attemptId != _connectionAttemptId) return;

        // Pass mtu: null here so transient MTU errors don't abort connect()
        // without cleanup; MTU 512 is requested right after with safe fallback.
        await device.connect(
          license: fbp.License.nonprofit,
          autoConnect: false,
          mtu: null,
          timeout: _defaultConnectTimeout,
        );
        return;
      } on fbp.FlutterBluePlusException catch (e) {
        final isCanceledByUser = attemptId != _connectionAttemptId ||
            e.code == fbp.FbpErrorCode.connectionCanceled.index;
        if (isCanceledByUser || tryIndex == maxAttempts) {
          rethrow;
        }
        debugPrint("[SECURE BT] Tentativa $tryIndex de conexão falhou ($e). Tentando novamente...");
        await _disconnectDeviceSafely(
          device,
          cancelInProgress: true,
          enforceAndroidDelay: false,
        );
        await Future<void>.delayed(const Duration(milliseconds: 350));
      }
    }
  }

  String _formatBleError(Object error, {required String contextLabel}) {
    if (error is fbp.FlutterBluePlusException) {
      if (error.code == fbp.FbpErrorCode.timeout.index) {
        return 'Tempo esgotado na operação BLE (${error.function}).';
      }
      if (error.code == fbp.FbpErrorCode.adapterIsOff.index) {
        return 'Bluetooth foi desligado.';
      }
      if (error.code == fbp.FbpErrorCode.deviceIsDisconnected.index) {
        return 'O ESP32 desconectou durante a comunicação.';
      }
      if (error.code == fbp.FbpErrorCode.connectionCanceled.index) {
        return 'Conexão BLE cancelada.';
      }
      final desc = error.description ?? '';
      if (desc.contains('SCAN_FAILED_SCANNING_TOO_FREQUENTLY')) {
        return 'Muitas buscas BLE seguidas no Android. Aguarde alguns segundos e tente novamente.';
      }
      if (error.code == 133 || desc.contains('GATT_ERROR')) {
        return 'Erro temporário do Bluetooth (GATT 133). Tente conectar novamente.';
      }
      return '$contextLabel: ${desc.isNotEmpty ? desc : error.function}';
    }
    return '$contextLabel: $error';
  }

  Future<String> _sendCommandAndWaitResponse(
    fbp.BluetoothCharacteristic characteristic,
    String command,
  ) async {
    final completer = Completer<String>();
    // Prevent uncaught async zone errors if disconnect happens before/after timeout
    completer.future.ignore();
    _responseCompleter = completer;

    try {
      final encoded = utf8.encode(command);
      final needsLongWrite = !kIsWeb &&
          Platform.isAndroid &&
          encoded.length > (characteristic.device.mtuNow - 3);
      await characteristic.write(
        encoded,
        withoutResponse: false,
        allowLongWrite: needsLongWrite,
        timeout: _authTimeout.inSeconds,
      );
      return await completer.future.timeout(_authTimeout);
    } finally {
      if (identical(_responseCompleter, completer)) {
        _responseCompleter = null;
      }
    }
  }

  Future<void> _abortFailedConnect(
    fbp.BluetoothDevice? device, {
    required String error,
    required int attemptId,
  }) async {
    if (attemptId == _connectionAttemptId) {
      _connectionAttemptId++;
    }
    _clearAuthAndConnectionState(error: error);
    if (device != null) {
      await _disconnectDeviceSafely(device, cancelInProgress: true);
    }
  }

  // Connect to the ESP32 via BLE with fast discovery and challenge-response handshake
  Future<bool> connect() async {
    if (_connectionState != BluetoothConnectionState.disconnected) return false;

    final attemptId = ++_connectionAttemptId;
    _connectionState = BluetoothConnectionState.connecting;
    _connectedDeviceName = '';
    _isAuthenticated = false;
    _isLastConnectionSecure = false;
    _lastRssi = -100;
    _lastError = null;
    notifyListeners();

    debugPrint("[SECURE BT] Iniciando conexão BLE rápida com '$_targetDeviceName'...");

    fbp.BluetoothDevice? device;
    try {
      // Wait for any previous disconnect to finish cleanly before starting a new connection
      final pendingDisconnect = _activeDisconnectFuture;
      if (pendingDisconnect != null) {
        await pendingDisconnect;
      }
      if (attemptId != _connectionAttemptId) return false;

      final ready = await _ensurePermissionsAndAdapterReady();
      if (!ready || attemptId != _connectionAttemptId) {
        if (attemptId != _connectionAttemptId && _connectionState == BluetoothConnectionState.connecting) {
          _clearAuthAndConnectionState();
        }
        return false;
      }

      final targetServiceGuid = fbp.Guid(_serviceUuid);
      final targetCharGuid = fbp.Guid(_characteristicUuid);

      bool usedCachedDevice = false;
      if (_shouldReuseKnownDeviceBeforeScan()) {
        debugPrint("[SECURE BT] Reconectando diretamente ao dispositivo em cache para evitar limite de scan...");
        device = _lastKnownDevice;
        usedCachedDevice = true;
      } else {
        try {
          device = await _scanForTargetDevice(targetServiceGuid, attemptId);
        } on TimeoutException {
          debugPrint("[SECURE BT] Erro: Dispositivo '$_targetDeviceName' não encontrado durante o escaneamento.");
          await _abortFailedConnect(
            null,
            error: "Dispositivo '$_targetDeviceName' não encontrado.",
            attemptId: attemptId,
          );
          return false;
        } on fbp.FlutterBluePlusException catch (e) {
          if (_lastKnownDevice != null && attemptId == _connectionAttemptId) {
            debugPrint("[SECURE BT] Scan falhou ($e); tentando reconexão direta com dispositivo conhecido...");
            device = _lastKnownDevice;
            usedCachedDevice = true;
          } else {
            rethrow;
          }
        }
      }

      if (device == null || attemptId != _connectionAttemptId) {
        if (attemptId == _connectionAttemptId) {
          await _abortFailedConnect(
            null,
            error: 'Conexão cancelada durante o escaneamento.',
            attemptId: attemptId,
          );
        }
        return false;
      }

      debugPrint("[SECURE BT] Dispositivo localizado com RSSI: $_lastRssi dBm. Conectando (autoConnect: false)...");

      _pendingDevice = device;
      try {
        await _connectWithRetry(device, attemptId);
      } catch (e) {
        if (usedCachedDevice) {
          _lastKnownDevice = null;
        }
        rethrow;
      }

      if (attemptId != _connectionAttemptId) {
        await _disconnectDeviceSafely(device, cancelInProgress: true);
        return false;
      }

      _connectedDevice = device;
      _pendingDevice = null;

      // Listen for connection drops to clear auth state and allow clean reconnection
      _connectionStateSubscription = device.connectionState.listen((state) {
        if (state == fbp.BluetoothConnectionState.disconnected && attemptId == _connectionAttemptId) {
          _handleDisconnect();
        }
      });

      if (!kIsWeb && Platform.isAndroid) {
        try {
          await device.requestConnectionPriority(
            connectionPriorityRequest: fbp.ConnectionPriority.high,
          );
        } catch (_) {}
        if (attemptId != _connectionAttemptId || device.isDisconnected) {
          if (attemptId == _connectionAttemptId) {
            await _abortFailedConnect(
              device,
              error: 'O ESP32 desconectou logo após conectar.',
              attemptId: attemptId,
            );
          }
          return false;
        }
        try {
          await device.requestMtu(512, predelay: 0.15);
        } catch (e) {
          debugPrint("[SECURE BT] Aviso ao negociar MTU: $e");
        }
      }

      if (attemptId != _connectionAttemptId || device.isDisconnected) {
        if (attemptId == _connectionAttemptId) {
          await _abortFailedConnect(
            device,
            error: 'Conexão perdida antes da descoberta de serviços.',
            attemptId: attemptId,
          );
        }
        return false;
      }

      // Discover GATT services
      final services = await device.discoverServices(
        timeout: _defaultConnectTimeout.inSeconds,
      );
      if (attemptId != _connectionAttemptId) {
        await _disconnectDeviceSafely(device, cancelInProgress: true);
        return false;
      }

      fbp.BluetoothCharacteristic? targetChar;
      for (final s in services) {
        if (s.uuid == targetServiceGuid) {
          for (final c in s.characteristics) {
            if (c.uuid == targetCharGuid) {
              targetChar = c;
              break;
            }
          }
          if (targetChar != null) break;
        }
      }

      if (targetChar == null) {
        debugPrint("[SECURE BT] Erro: Serviço ou Característica UUID correspondente não encontrada.");
        await _abortFailedConnect(
          device,
          error: 'Serviço ou característica BLE não encontrada no ESP32.',
          attemptId: attemptId,
        );
        return false;
      }

      _targetCharacteristic = targetChar;

      // Subscribe to incoming notifications (onValueReceived ignores local writes)
      // and enable CCCD (0x2902) BEFORE sending any commands
      _notifySubscription = targetChar.onValueReceived.listen(
        (value) {
          if (value.isNotEmpty) {
            final msg = utf8.decode(value, allowMalformed: true).replaceAll('\x00', '').trim();
            if (msg.isNotEmpty) {
              _handleIncomingNotification(msg);
            }
          }
        },
        onError: (Object error) {
          debugPrint("[SECURE BT] Erro no stream de notificações: $error");
        },
      );

      await targetChar.setNotifyValue(
        true,
        timeout: _authTimeout.inSeconds,
      );

      if (attemptId != _connectionAttemptId) {
        await _disconnectDeviceSafely(device, cancelInProgress: true);
        return false;
      }

      // --- ETAPA A: HANDSHAKE DE AUTENTICAÇÃO ---
      debugPrint("[SECURE BT] Iniciando handshake FNV-1a 64-bit...");

      final String challengeResponse;
      try {
        challengeResponse = await _sendCommandAndWaitResponse(targetChar, 'CONNECT');
      } on TimeoutException {
        debugPrint("[SECURE BT] Erro: Timeout aguardando CHALLENGE do ESP32.");
        await _abortFailedConnect(
          device,
          error: 'Timeout aguardando desafio (CHALLENGE) do ESP32.',
          attemptId: attemptId,
        );
        return false;
      }

      if (!challengeResponse.startsWith('CHALLENGE:')) {
        debugPrint("[SECURE BT] Erro: Resposta inesperada ao CONNECT: $challengeResponse");
        await _abortFailedConnect(
          device,
          error: 'Resposta inesperada ao CONNECT: $challengeResponse',
          attemptId: attemptId,
        );
        return false;
      }

      final nonce = challengeResponse.substring('CHALLENGE:'.length).trim();
      if (nonce.isEmpty) {
        debugPrint("[SECURE BT] Erro: Challenge nonce vazio recebido do ESP32.");
        await _abortFailedConnect(
          device,
          error: 'Desafio inválido recebido do ESP32.',
          attemptId: attemptId,
        );
        return false;
      }
      debugPrint("[SECURE BT] Desafio recebido do ESP32: '$nonce'");

      final signature = computeFnv1a64Hex(nonce, _securityPin);
      debugPrint("[SECURE BT] Assinando desafio com PIN...");

      final String authResponse;
      try {
        authResponse = await _sendCommandAndWaitResponse(targetChar, 'AUTH:$signature');
      } on TimeoutException {
        debugPrint("[SECURE BT] Erro: Timeout aguardando confirmação de autenticação.");
        await _abortFailedConnect(
          device,
          error: 'Timeout aguardando resposta de autenticação.',
          attemptId: attemptId,
        );
        return false;
      }

      if (authResponse == 'AUTH_OK') {
        if (attemptId != _connectionAttemptId) {
          await _disconnectDeviceSafely(device, cancelInProgress: true);
          return false;
        }

        debugPrint("[SECURE BT] Autenticado e conectado com sucesso!");
        try {
          _lastRssi = await device.readRssi(timeout: 2);
        } catch (_) {}

        _connectionState = BluetoothConnectionState.connected;
        _connectedDeviceName =
            device.platformName.isNotEmpty ? device.platformName : _targetDeviceName;
        _isAuthenticated = true;
        _isLastConnectionSecure = true;
        _lastError = null;
        notifyListeners();
        return true;
      } else {
        debugPrint("[SECURE BT] Erro: Autenticação rejeitada pelo ESP32 ($authResponse).");
        await _abortFailedConnect(
          device,
          error: authResponse == 'AUTH_FAIL'
              ? 'PIN incorreto ou desafio inválido (AUTH_FAIL).'
              : 'Resposta de autenticação inválida: $authResponse',
          attemptId: attemptId,
        );
        return false;
      }
    } catch (e) {
      debugPrint("[SECURE BT] Erro geral na conexão: $e");
      if (attemptId == _connectionAttemptId) {
        await _abortFailedConnect(
          device ?? _connectedDevice ?? _pendingDevice,
          error: _formatBleError(e, contextLabel: 'Falha na conexão BLE'),
          attemptId: attemptId,
        );
      }
      return false;
    }
  }

  // Disconnect from the ESP32 and reset auth state for clean reconnection
  Future<void> disconnect() async {
    _connectionAttemptId++;
    final pendingDevice = _pendingDevice;
    final deviceToDisconnect = _connectedDevice ?? pendingDevice;

    if (_scanAbortCompleter != null && !_scanAbortCompleter!.isCompleted) {
      _scanAbortCompleter!.complete();
    }
    if (fbp.FlutterBluePlus.isScanningNow) {
      try {
        await fbp.FlutterBluePlus.stopScan();
      } catch (_) {}
    }

    _clearAuthAndConnectionState(clearError: true);

    if (deviceToDisconnect != null) {
      await _disconnectDeviceSafely(
        deviceToDisconnect,
        cancelInProgress: pendingDevice != null,
      );
    }
  }

  // Etapa B: Send trigger command to ESP32 with anti-replay transaction token
  Future<bool> triggerGate({bool isAutomatic = false}) async {
    if (!isConnected || !_isAuthenticated || _targetCharacteristic == null) {
      debugPrint("[SECURE BT] Erro: Dispositivo não conectado ou não autenticado.");
      return false;
    }

    if (_isTriggering) {
      debugPrint("[SECURE BT] Acionamento já em andamento.");
      return false;
    }

    _isTriggering = true;
    try {
      final device = _connectedDevice;
      final characteristic = _targetCharacteristic;
      if (device == null || characteristic == null || device.isDisconnected) {
        _handleDisconnect(error: 'Dispositivo desconectado.');
        return false;
      }

      // Read real RSSI
      try {
        _lastRssi = await device.readRssi(timeout: 2);
        notifyListeners();
      } catch (_) {}

      debugPrint("[SECURE BT] RSSI de acionamento: $_lastRssi dBm");

      if (isAutomatic && _lastRssi < _rssiThreshold) {
        debugPrint(
          "[SECURE BT] Abertura automática bloqueada: sinal fraco ($_lastRssi dBm < limite $_rssiThreshold dBm)",
        );
        _lastError = 'Abertura automática bloqueada: sinal fraco ($_lastRssi dBm).';
        notifyListeners();
        return false;
      }

      // 1. Request transaction nonce
      final String tokenResponse;
      try {
        tokenResponse = await _sendCommandAndWaitResponse(characteristic, 'GET_TX_TOKEN');
      } on TimeoutException {
        debugPrint("[SECURE BT] Erro: Timeout obtendo token de transação.");
        _lastError = 'Timeout aguardando token de transação (TX_TOKEN).';
        notifyListeners();
        return false;
      }

      if (tokenResponse == 'ERROR:UNAUTHORIZED') {
        debugPrint("[SECURE BT] Sessão não autorizada ao solicitar token.");
        await _handleUnauthorizedSession();
        return false;
      }

      if (!tokenResponse.startsWith('TX_TOKEN:')) {
        debugPrint("[SECURE BT] Erro: Resposta inesperada ao GET_TX_TOKEN: $tokenResponse");
        _lastError = 'Resposta inesperada ao token: $tokenResponse';
        notifyListeners();
        return false;
      }

      final txNonce = tokenResponse.substring('TX_TOKEN:'.length).trim();
      if (txNonce.isEmpty) {
        debugPrint("[SECURE BT] Erro: Token de transação vazio.");
        _lastError = 'Token de transação inválido recebido do ESP32.';
        notifyListeners();
        return false;
      }
      debugPrint("[SECURE BT] Token de transação recebido: '$txNonce'");

      // 2. Sign transaction nonce and send TRIGGER
      final txSignature = computeFnv1a64Hex(txNonce, _securityPin);
      debugPrint("[SECURE BT] Enviando comando assinado...");

      final String triggerResponse;
      try {
        triggerResponse = await _sendCommandAndWaitResponse(
          characteristic,
          'TRIGGER:$txSignature',
        );
      } on TimeoutException {
        debugPrint("[SECURE BT] Erro: Timeout aguardando resposta de acionamento.");
        _lastError = 'Timeout aguardando confirmação de acionamento (TRIGGER_OK).';
        notifyListeners();
        return false;
      }

      if (triggerResponse == 'TRIGGER_OK') {
        debugPrint("[SECURE BT] Comando autorizado! Portão acionado.");
        _lastError = null;
        notifyListeners();
        return true;
      } else if (triggerResponse == 'ERROR:UNAUTHORIZED') {
        debugPrint("[SECURE BT] Sessão não autorizada ao acionar portão.");
        await _handleUnauthorizedSession();
        return false;
      } else {
        debugPrint("[SECURE BT] Comando recusado pelo ESP32: $triggerResponse");
        _lastError = triggerResponse == 'TRIGGER_FAIL'
            ? 'Acionamento recusado pelo ESP32 (TRIGGER_FAIL).'
            : 'Resposta inesperada ao acionamento: $triggerResponse';
        notifyListeners();
        return false;
      }
    } catch (e) {
      debugPrint("[SECURE BT] Erro no acionamento: $e");
      if (_connectedDevice == null || _connectedDevice!.isDisconnected) {
        _handleDisconnect(error: 'Conexão perdida durante o acionamento.');
      } else {
        _lastError = _formatBleError(e, contextLabel: 'Erro ao acionar portão');
        notifyListeners();
      }
      return false;
    } finally {
      _isTriggering = false;
    }
  }

  Future<void> _handleUnauthorizedSession() async {
    final deviceToDisconnect = _connectedDevice;
    _connectionAttemptId++;
    _clearAuthAndConnectionState(
      error: 'Sessão não autenticada (ERROR:UNAUTHORIZED). Reconecte-se.',
    );
    if (deviceToDisconnect != null) {
      await _disconnectDeviceSafely(deviceToDisconnect);
    }
  }

  // Setters with persistent storage
  Future<void> setAutoOpen(bool value) async {
    _autoOpen = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('auto_open', value);
    notifyListeners();
  }

  Future<void> setAutoConnect(bool value) async {
    _autoConnect = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('auto_connect', value);
    notifyListeners();
  }

  Future<void> setTargetDeviceName(String name) async {
    if (_targetDeviceName != name) {
      _lastKnownDevice = null;
    }
    _targetDeviceName = name;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('target_device_name', name);
    notifyListeners();
  }

  Future<void> setSecurityPin(String pin) async {
    _securityPin = pin;
    _lastError = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('security_pin', pin);
    notifyListeners();
  }

  @visibleForTesting
  Future<void> resetForTest() async {
    await disconnect();
    _autoOpen = true;
    _autoConnect = true;
    _targetDeviceName = defaultDeviceName;
    _securityPin = defaultSecurityPin;
    _serviceUuid = defaultServiceUuid;
    _characteristicUuid = defaultCharacteristicUuid;
    _rssiThreshold = -65;
    _scanTimeout = const Duration(seconds: 10);
    _authTimeout = const Duration(seconds: 5);
    _lastRssi = -100;
    _lastError = null;
    _lastKnownDevice = null;
    _lastDisconnectAt = null;
    _recentScanTimestamps.clear();
    notifyListeners();
  }
}
