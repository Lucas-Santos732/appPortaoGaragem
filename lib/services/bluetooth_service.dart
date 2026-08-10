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
  // Singleton Pattern
  static final BluetoothService _instance = BluetoothService._internal();
  factory BluetoothService() => _instance;
  BluetoothService._internal();

  BluetoothConnectionState _connectionState = BluetoothConnectionState.disconnected;
  bool _autoOpen = true;
  bool _autoConnect = true;
  String _targetDeviceName = "ESP32-Portao";
  String _connectedDeviceName = "";
  
  // Security & BLE Configuration properties
  String _securityPin = "123456";
  String _serviceUuid = "4fafc201-1fb5-459e-8fcc-c5c9c331914b";
  String _characteristicUuid = "beb5483e-36e1-4688-b7f5-ea07361b26a8";
  int _rssiThreshold = -65;
  Duration _scanTimeout = const Duration(seconds: 10);
  Duration _authTimeout = const Duration(seconds: 5);

  int _lastRssi = -100; // signal strength in dBm
  bool _isLastConnectionSecure = false;

  // Real BLE properties
  fbp.BluetoothDevice? _connectedDevice;
  fbp.BluetoothCharacteristic? _targetCharacteristic;
  StreamSubscription? _notifySubscription;
  StreamSubscription? _connectionStateSubscription;
  Completer<String>? _responseCompleter;

  // Getters
  BluetoothConnectionState get connectionState => _connectionState;
  bool get isConnected => _connectionState == BluetoothConnectionState.connected;
  bool get isConnecting => _connectionState == BluetoothConnectionState.connecting;
  bool get isDisconnected => _connectionState == BluetoothConnectionState.disconnected;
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

  // Initialize service settings with .env defaults and SharedPreferences persistence
  Future<void> init() async {
    final defaultAutoOpen = dotenv.get('DEFAULT_AUTO_OPEN', fallback: 'true').toLowerCase() == 'true';
    final defaultAutoConnect = dotenv.get('DEFAULT_AUTO_CONNECT', fallback: 'true').toLowerCase() == 'true';
    final defaultDeviceName = dotenv.get('ESP32_DEVICE_NAME', fallback: 'ESP32-Portao');
    final defaultPin = dotenv.get('ESP32_SECURITY_PIN', fallback: '123456');

    _serviceUuid = dotenv.get('ESP32_SERVICE_UUID', fallback: '4fafc201-1fb5-459e-8fcc-c5c9c331914b').toLowerCase();
    _characteristicUuid = dotenv.get('ESP32_CHARACTERISTIC_UUID', fallback: 'beb5483e-36e1-4688-b7f5-ea07361b26a8').toLowerCase();
    _rssiThreshold = int.tryParse(dotenv.get('BLE_RSSI_THRESHOLD', fallback: '-65')) ?? -65;
    
    final scanSeconds = int.tryParse(dotenv.get('BLE_SCAN_TIMEOUT', fallback: '10')) ?? 10;
    _scanTimeout = Duration(seconds: scanSeconds);

    final authSeconds = int.tryParse(dotenv.get('BLE_AUTH_TIMEOUT', fallback: '5')) ?? 5;
    _authTimeout = Duration(seconds: authSeconds);

    final prefs = await SharedPreferences.getInstance();
    _autoOpen = prefs.getBool('auto_open') ?? defaultAutoOpen;
    _autoConnect = prefs.getBool('auto_connect') ?? defaultAutoConnect;
    _targetDeviceName = prefs.getString('target_device_name') ?? defaultDeviceName;
    _securityPin = prefs.getString('security_pin') ?? defaultPin;
    
    notifyListeners();

    // If auto-connect is enabled, trigger connection attempt
    if (_autoConnect) {
      connect();
    }
  }

  // Pure Dart FNV-1a hash calculation
  String _generateHMAC(String nonce, String pin) {
    final bytes = utf8.encode("$nonce:$pin");
    int hash = 0xcbf29ce484222325;
    for (var byte in bytes) {
      hash ^= byte;
      hash *= 0x100000001b3;
    }
    // Convert signed 64-bit int to unsigned 64-bit BigInt to prevent negative sign representation
    return BigInt.from(hash).toUnsigned(64).toRadixString(16).padLeft(16, '0');
  }

  void _handleIncomingNotification(String message) {
    debugPrint("[SECURE BT] Notificação do ESP32: '$message'");
    final completer = _responseCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete(message);
    }
  }

  void _handleDisconnect() {
    debugPrint("[SECURE BT] Dispositivo desconectado.");
    _connectionState = BluetoothConnectionState.disconnected;
    _connectedDeviceName = "";
    _isLastConnectionSecure = false;
    _targetCharacteristic = null;
    _connectedDevice = null;
    
    _notifySubscription?.cancel();
    _notifySubscription = null;
    _connectionStateSubscription?.cancel();
    _connectionStateSubscription = null;
    
    final completer = _responseCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.completeError("Desconectado do dispositivo");
    }
    
    notifyListeners();
  }

  // Connect to the ESP32 via BLE
  Future<bool> connect() async {
    if (_connectionState != BluetoothConnectionState.disconnected) return false;

    _connectionState = BluetoothConnectionState.connecting;
    _connectedDeviceName = "";
    _isLastConnectionSecure = false;
    notifyListeners();

    debugPrint("[SECURE BT] Iniciando conexão BLE com '$_targetDeviceName'...");
    
    try {
      // Request Bluetooth and Location permissions at runtime (especially for Android 12+)
      if (Platform.isAndroid) {
        final bluetoothScanGranted = await Permission.bluetoothScan.request().isGranted;
        final bluetoothConnectGranted = await Permission.bluetoothConnect.request().isGranted;
        final locationGranted = await Permission.location.request().isGranted;

        if (!bluetoothScanGranted || !bluetoothConnectGranted || !locationGranted) {
          debugPrint("[SECURE BT] Permissões necessárias de Bluetooth/Localização foram recusadas.");
          _connectionState = BluetoothConnectionState.disconnected;
          notifyListeners();
          return false;
        }
      }

      // Check if Bluetooth is supported
      if (await fbp.FlutterBluePlus.isSupported == false) {
        debugPrint("[SECURE BT] BLE não é suportado neste aparelho.");
        _connectionState = BluetoothConnectionState.disconnected;
        notifyListeners();
        return false;
      }

      // Turn on Bluetooth if off (Android only)
      if (Platform.isAndroid) {
        await fbp.FlutterBluePlus.turnOn();
      }

      Completer<fbp.BluetoothDevice> deviceCompleter = Completer();
      
      int? scannedRssi;

      // Scan and filter by name
      var scanSub = fbp.FlutterBluePlus.scanResults.listen((results) {
        for (fbp.ScanResult r in results) {
          final name = r.device.platformName.isNotEmpty ? r.device.platformName : r.advertisementData.advName;
          if (name == _targetDeviceName) {
            scannedRssi = r.rssi;
            if (!deviceCompleter.isCompleted) {
              deviceCompleter.complete(r.device);
            }
          }
        }
      });

      await fbp.FlutterBluePlus.startScan(
        timeout: _scanTimeout,
      );

      fbp.BluetoothDevice device;
      try {
        device = await deviceCompleter.future.timeout(_scanTimeout);
      } catch (e) {
        debugPrint("[SECURE BT] Erro: Dispositivo '$_targetDeviceName' não encontrado durante o escaneamento.");
        _connectionState = BluetoothConnectionState.disconnected;
        notifyListeners();
        return false;
      } finally {
        await scanSub.cancel();
        await fbp.FlutterBluePlus.stopScan();
      }

      _lastRssi = scannedRssi ?? -100;
      debugPrint("[SECURE BT] Dispositivo localizado com RSSI: $_lastRssi dBm. Conectando...");

      await device.connect(
        license: fbp.License.nonprofit,
        timeout: _authTimeout,
      );
      _connectedDevice = device;

      // Listen connection state changes
      _connectionStateSubscription = device.connectionState.listen((state) {
        if (state == fbp.BluetoothConnectionState.disconnected) {
          _handleDisconnect();
        }
      });

      // Discover services
      List<fbp.BluetoothService> services = await device.discoverServices();
      fbp.BluetoothCharacteristic? targetChar;

      for (var s in services) {
        if (s.uuid.toString().toLowerCase() == _serviceUuid) {
          for (var c in s.characteristics) {
            if (c.uuid.toString().toLowerCase() == _characteristicUuid) {
              targetChar = c;
              break;
            }
          }
        }
      }

      if (targetChar == null) {
        debugPrint("[SECURE BT] Erro: Serviço ou Característica UUID correspondente não encontrada.");
        await device.disconnect();
        return false;
      }

      _targetCharacteristic = targetChar;

      // Enable notifications
      await targetChar.setNotifyValue(true);
      _notifySubscription = targetChar.lastValueStream.listen((value) {
        if (value.isNotEmpty) {
          final msg = utf8.decode(value).trim();
          _handleIncomingNotification(msg);
        }
      });

      // --- INICIA HANDSHAKE DE SEGURANÇA ---
      debugPrint("[SECURE BT] Iniciando handshake criptográfico...");

      _responseCompleter = Completer<String>();
      await targetChar.write(utf8.encode("CONNECT\n"), withoutResponse: false);

      String challengeResponse;
      try {
        challengeResponse = await _responseCompleter!.future.timeout(_authTimeout);
      } catch (e) {
        debugPrint("[SECURE BT] Erro: Timeout aguardando desafio do ESP32.");
        await device.disconnect();
        return false;
      }

      if (!challengeResponse.startsWith("CHALLENGE:")) {
        debugPrint("[SECURE BT] Erro: Resposta inesperada ao CONNECT: $challengeResponse");
        await device.disconnect();
        return false;
      }

      final nonce = challengeResponse.substring(10);
      debugPrint("[SECURE BT] Desafio recebido do ESP32: '$nonce'");

      final signature = _generateHMAC(nonce, _securityPin);
      debugPrint("[SECURE BT] Assinando desafio com PIN...");

      _responseCompleter = Completer<String>();
      await targetChar.write(utf8.encode("AUTH:$signature\n"), withoutResponse: false);

      String authResponse;
      try {
        authResponse = await _responseCompleter!.future.timeout(_authTimeout);
      } catch (e) {
        debugPrint("[SECURE BT] Erro: Timeout aguardando autenticação.");
        await device.disconnect();
        return false;
      }

      if (authResponse == "AUTH_OK") {
        debugPrint("[SECURE BT] Autenticado e conectado com sucesso!");
        
        try {
          _lastRssi = await device.readRssi();
        } catch (_) {}

        _connectionState = BluetoothConnectionState.connected;
        _connectedDeviceName = _targetDeviceName;
        _isLastConnectionSecure = true;
        notifyListeners();
        return true;
      } else {
        debugPrint("[SECURE BT] Erro: Assinatura rejeitada pelo ESP32.");
        await device.disconnect();
        return false;
      }

    } catch (e) {
      debugPrint("[SECURE BT] Erro geral na conexão: $e");
      _connectionState = BluetoothConnectionState.disconnected;
      notifyListeners();
      return false;
    }
  }

  // Disconnect from the ESP32
  Future<void> disconnect() async {
    if (_connectedDevice != null) {
      try {
        await _connectedDevice!.disconnect();
      } catch (_) {}
    }
    _handleDisconnect();
  }

  // Send trigger command to ESP32 with dynamic transaction token and proximity check
  Future<bool> triggerGate({bool isAutomatic = false}) async {
    if (!isConnected || _targetCharacteristic == null) {
      debugPrint("[SECURE BT] Erro: Bluetooth não conectado.");
      return false;
    }

    try {
      // Read real RSSI
      try {
        _lastRssi = await _connectedDevice!.readRssi();
        notifyListeners();
      } catch (_) {}

      debugPrint("[SECURE BT] RSSI de acionamento: $_lastRssi dBm");

      if (isAutomatic && _lastRssi < _rssiThreshold) {
        debugPrint("[SECURE BT] Abertura automática bloqueada: sinal fraco ($_lastRssi dBm < limite $_rssiThreshold dBm)");
        return false;
      }

      // Get transaction nonce
      _responseCompleter = Completer<String>();
      await _targetCharacteristic!.write(utf8.encode("GET_TX_TOKEN\n"), withoutResponse: false);

      String tokenResponse;
      try {
        tokenResponse = await _responseCompleter!.future.timeout(_authTimeout);
      } catch (e) {
        debugPrint("[SECURE BT] Erro: Timeout obtendo token de transação.");
        return false;
      }

      if (!tokenResponse.startsWith("TX_TOKEN:")) {
        debugPrint("[SECURE BT] Erro: Resposta inesperada ao token: $tokenResponse");
        return false;
      }

      final txNonce = tokenResponse.substring(9);
      debugPrint("[SECURE BT] Token de transação recebido: '$txNonce'");

      final txSignature = _generateHMAC(txNonce, _securityPin);
      debugPrint("[SECURE BT] Enviando comando assinado...");

      _responseCompleter = Completer<String>();
      await _targetCharacteristic!.write(utf8.encode("TRIGGER:$txSignature\n"), withoutResponse: false);

      String triggerResponse;
      try {
        triggerResponse = await _responseCompleter!.future.timeout(_authTimeout);
      } catch (e) {
        debugPrint("[SECURE BT] Erro: Timeout aguardando resposta de acionamento.");
        return false;
      }

      if (triggerResponse == "TRIGGER_OK") {
        debugPrint("[SECURE BT] Comando autorizado! Portão acionado.");
        return true;
      } else {
        debugPrint("[SECURE BT] Comando recusado pelo ESP32: $triggerResponse");
        return false;
      }

    } catch (e) {
      debugPrint("[SECURE BT] Erro no acionamento: $e");
      return false;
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
    _targetDeviceName = name;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('target_device_name', name);
    notifyListeners();
  }

  Future<void> setSecurityPin(String pin) async {
    _securityPin = pin;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('security_pin', pin);
    notifyListeners();
  }
}
