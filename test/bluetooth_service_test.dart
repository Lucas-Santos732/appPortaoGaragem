// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart' as fbp;
import 'package:flutter_blue_plus_platform_interface/flutter_blue_plus_platform_interface.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:app_portao_garagem/services/bluetooth_service.dart';

final class FakeEsp32Platform extends FlutterBluePlusPlatform {
  static final DeviceIdentifier esp32Id = DeviceIdentifier('AA:BB:CC:DD:EE:FF');
  static final Guid serviceGuid = Guid(BluetoothService.defaultServiceUuid);
  static final Guid charGuid = Guid(BluetoothService.defaultCharacteristicUuid);
  static final Guid cccdGuid = Guid('00002902-0000-1000-8000-00805f9b34fb');

  final _adapterStateCtrl = StreamController<BmBluetoothAdapterState>.broadcast();
  final _connectionStateCtrl = StreamController<BmConnectionStateResponse>.broadcast();
  final _charReceivedCtrl = StreamController<BmCharacteristicData>.broadcast();
  final _charWrittenCtrl = StreamController<BmCharacteristicData>.broadcast();
  final _descWrittenCtrl = StreamController<BmDescriptorData>.broadcast();
  final _discoveredServicesCtrl = StreamController<BmDiscoverServicesResult>.broadcast();
  final _readRssiCtrl = StreamController<BmReadRssiResult>.broadcast();
  final _scanResponseCtrl = StreamController<BmScanResponse>.broadcast();

  final List<String> callLog = [];
  final List<BmScanSettings> scanSettingsHistory = [];
  final List<BmConnectRequest> connectRequests = [];
  final List<String> writtenCommands = [];
  final List<BmWriteType> writeTypes = [];

  bool isConnected = false;
  bool isAuthenticatedOnDevice = false;
  String devicePin = BluetoothService.defaultSecurityPin;
  String challengeNonce = 'nonce123';
  String txNonce = 'tx456';
  int deviceRssi = -55;
  bool advertiseServiceUuid = true;
  bool advertiseDeviceName = true;
  bool suppressScanResults = false;
  int maxScansBeforeThrottle = 999;
  int scanCount = 0;
  int failConnectAttemptsRemaining = 0;
  int disconnectDelayMs = 0;
  bool failReadRssi = false;
  bool disconnectOnConnectCommand = false;
  String? dropResponseForCommand;
  bool forceUnauthorizedOnTrigger = false;
  bool forceTriggerFail = false;
  String notificationSuffix = '';

  void reset() {
    callLog.clear();
    scanSettingsHistory.clear();
    connectRequests.clear();
    writtenCommands.clear();
    writeTypes.clear();

    isConnected = false;
    isAuthenticatedOnDevice = false;
    devicePin = BluetoothService.defaultSecurityPin;
    challengeNonce = 'nonce123';
    txNonce = 'tx456';
    deviceRssi = -55;
    advertiseServiceUuid = true;
    advertiseDeviceName = true;
    suppressScanResults = false;
    maxScansBeforeThrottle = 999;
    scanCount = 0;
    failConnectAttemptsRemaining = 0;
    disconnectDelayMs = 0;
    failReadRssi = false;
    disconnectOnConnectCommand = false;
    dropResponseForCommand = null;
    forceUnauthorizedOnTrigger = false;
    forceTriggerFail = false;
    notificationSuffix = '';
  }

  void simulatePeripheralDisconnect() {
    isConnected = false;
    isAuthenticatedOnDevice = false;
    _connectionStateCtrl.add(
      BmConnectionStateResponse(
        remoteId: esp32Id,
        connectionState: BmConnectionStateEnum.disconnected,
        disconnectReasonCode: 19,
        disconnectReasonString: 'Remote user terminated connection',
      ),
    );
  }

  void _emitNotification(String payload) {
    final fullPayload = '$payload$notificationSuffix';
    _charReceivedCtrl.add(
      BmCharacteristicData(
        remoteId: esp32Id,
        primaryServiceUuid: null,
        serviceUuid: serviceGuid,
        characteristicUuid: charGuid,
        instanceId: 0,
        value: utf8.encode(fullPayload),
        success: true,
        errorCode: 0,
        errorString: '',
      ),
    );
  }

  @override
  Stream<BmBluetoothAdapterState> get onAdapterStateChanged => _adapterStateCtrl.stream;

  @override
  Stream<BmConnectionStateResponse> get onConnectionStateChanged => _connectionStateCtrl.stream;

  @override
  Stream<BmCharacteristicData> get onCharacteristicReceived => _charReceivedCtrl.stream;

  @override
  Stream<BmCharacteristicData> get onCharacteristicWritten => _charWrittenCtrl.stream;

  @override
  Stream<BmDescriptorData> get onDescriptorWritten => _descWrittenCtrl.stream;

  @override
  Stream<BmDiscoverServicesResult> get onDiscoveredServices => _discoveredServicesCtrl.stream;

  @override
  Stream<BmReadRssiResult> get onReadRssi => _readRssiCtrl.stream;

  @override
  Stream<BmScanResponse> get onScanResponse => _scanResponseCtrl.stream;

  @override
  Future<bool> isSupported(BmIsSupportedRequest request) async => true;

  @override
  Future<BmBluetoothAdapterState> getAdapterState(BmBluetoothAdapterStateRequest request) async {
    return BmBluetoothAdapterState(adapterState: BmAdapterStateEnum.on);
  }

  @override
  Future<bool> startScan(BmScanSettings request) async {
    callLog.add('startScan');
    scanSettingsHistory.add(request);
    scanCount++;

    Future.microtask(() {
      if (scanCount > maxScansBeforeThrottle) {
        _scanResponseCtrl.add(
          BmScanResponse(
            advertisements: const [],
            success: false,
            errorCode: 6,
            errorString: 'SCAN_FAILED_SCANNING_TOO_FREQUENTLY',
          ),
        );
        return;
      }
      if (suppressScanResults) return;
      _scanResponseCtrl.add(
        BmScanResponse(
          advertisements: [
            BmScanAdvertisement(
              remoteId: esp32Id,
              platformName: advertiseDeviceName ? BluetoothService.defaultDeviceName : '',
              advName: advertiseDeviceName ? BluetoothService.defaultDeviceName : '',
              connectable: true,
              txPowerLevel: null,
              appearance: null,
              manufacturerData: const {},
              serviceData: const {},
              serviceUuids: advertiseServiceUuid ? [serviceGuid] : const [],
              rssi: deviceRssi,
            ),
          ],
          success: true,
          errorCode: 0,
          errorString: '',
        ),
      );
    });
    return true;
  }

  @override
  Future<bool> stopScan(BmStopScanRequest request) async {
    callLog.add('stopScan');
    return true;
  }

  @override
  Future<bool> connect(BmConnectRequest request) async {
    callLog.add('connect');
    connectRequests.add(request);
    if (isConnected) return false;

    if (failConnectAttemptsRemaining > 0) {
      failConnectAttemptsRemaining--;
      Future.microtask(() {
        _connectionStateCtrl.add(
          BmConnectionStateResponse(
            remoteId: request.remoteId,
            connectionState: BmConnectionStateEnum.disconnected,
            disconnectReasonCode: 133,
            disconnectReasonString: 'GATT_ERROR',
          ),
        );
      });
      return true;
    }

    isConnected = true;
    Future.microtask(() {
      _connectionStateCtrl.add(
        BmConnectionStateResponse(
          remoteId: request.remoteId,
          connectionState: BmConnectionStateEnum.connected,
          disconnectReasonCode: null,
          disconnectReasonString: null,
        ),
      );
    });
    return true;
  }

  @override
  Future<bool> disconnect(BmDisconnectRequest request) async {
    callLog.add('disconnect');
    if (!isConnected) return false;
    isConnected = false;
    isAuthenticatedOnDevice = false;
    Future<void> emitDisconnect() async {
      if (disconnectDelayMs > 0) {
        await Future<void>.delayed(Duration(milliseconds: disconnectDelayMs));
      }
      _connectionStateCtrl.add(
        BmConnectionStateResponse(
          remoteId: request.remoteId,
          connectionState: BmConnectionStateEnum.disconnected,
          disconnectReasonCode: null,
          disconnectReasonString: null,
        ),
      );
    }

    unawaited(emitDisconnect());
    return true;
  }

  @override
  Future<bool> discoverServices(BmDiscoverServicesRequest request) async {
    callLog.add('discoverServices');
    Future.microtask(() {
      _discoveredServicesCtrl.add(
        BmDiscoverServicesResult(
          remoteId: request.remoteId,
          services: [
            BmBluetoothService(
              remoteId: request.remoteId,
              primaryServiceUuid: null,
              serviceUuid: serviceGuid,
              characteristics: [
                BmBluetoothCharacteristic(
                  remoteId: request.remoteId,
                  primaryServiceUuid: null,
                  serviceUuid: serviceGuid,
                  characteristicUuid: charGuid,
                  instanceId: 0,
                  descriptors: [
                    BmBluetoothDescriptor(
                      remoteId: request.remoteId,
                      primaryServiceUuid: null,
                      serviceUuid: serviceGuid,
                      characteristicUuid: charGuid,
                      instanceId: 0,
                      descriptorUuid: cccdGuid,
                    ),
                  ],
                  properties: BmCharacteristicProperties(
                    broadcast: false,
                    read: true,
                    writeWithoutResponse: false,
                    write: true,
                    notify: true,
                    indicate: false,
                    authenticatedSignedWrites: false,
                    extendedProperties: false,
                    notifyEncryptionRequired: false,
                    indicateEncryptionRequired: false,
                  ),
                ),
              ],
            ),
          ],
          success: true,
          errorCode: 0,
          errorString: '',
        ),
      );
    });
    return true;
  }

  @override
  Future<bool> setNotifyValue(BmSetNotifyValueRequest request) async {
    callLog.add('setNotifyValue:${request.enable}');
    Future.microtask(() {
      _descWrittenCtrl.add(
        BmDescriptorData(
          remoteId: request.remoteId,
          primaryServiceUuid: request.primaryServiceUuid,
          serviceUuid: request.serviceUuid,
          characteristicUuid: request.characteristicUuid,
          instanceId: request.instanceId,
          descriptorUuid: cccdGuid,
          value: [request.enable ? 1 : 0, 0],
          success: true,
          errorCode: 0,
          errorString: '',
        ),
      );
    });
    return true;
  }

  @override
  Future<bool> readRssi(BmReadRssiRequest request) async {
    callLog.add('readRssi');
    Future.microtask(() {
      _readRssiCtrl.add(
        BmReadRssiResult(
          remoteId: request.remoteId,
          rssi: deviceRssi,
          success: !failReadRssi,
          errorCode: failReadRssi ? 1 : 0,
          errorString: failReadRssi ? 'RSSI read failed' : '',
        ),
      );
    });
    return true;
  }

  @override
  Future<bool> writeCharacteristic(BmWriteCharacteristicRequest request) async {
    final cmd = utf8.decode(request.value);
    callLog.add('write:$cmd');
    writtenCommands.add(cmd);
    writeTypes.add(request.writeType);

    Future.microtask(() {
      // Emit write confirmation (which would echo in lastValueStream, but NOT in onValueReceived)
      _charWrittenCtrl.add(
        BmCharacteristicData(
          remoteId: request.remoteId,
          primaryServiceUuid: request.primaryServiceUuid,
          serviceUuid: request.serviceUuid,
          characteristicUuid: request.characteristicUuid,
          instanceId: request.instanceId,
          value: request.value,
          success: true,
          errorCode: 0,
          errorString: '',
        ),
      );

      if (dropResponseForCommand != null && cmd.startsWith(dropResponseForCommand!)) {
        return;
      }

      if (cmd == 'CONNECT') {
        if (disconnectOnConnectCommand) {
          simulatePeripheralDisconnect();
          return;
        }
        _emitNotification('CHALLENGE:$challengeNonce');
      } else if (cmd.startsWith('AUTH:')) {
        final receivedHash = cmd.substring('AUTH:'.length);
        final expectedHash = BluetoothService.computeFnv1a64Hex(challengeNonce, devicePin);
        if (receivedHash == expectedHash) {
          isAuthenticatedOnDevice = true;
          _emitNotification('AUTH_OK');
        } else {
          isAuthenticatedOnDevice = false;
          _emitNotification('AUTH_FAIL');
        }
      } else if (cmd == 'GET_TX_TOKEN') {
        if (!isAuthenticatedOnDevice || forceUnauthorizedOnTrigger) {
          _emitNotification('ERROR:UNAUTHORIZED');
        } else {
          _emitNotification('TX_TOKEN:$txNonce');
        }
      } else if (cmd.startsWith('TRIGGER:')) {
        if (!isAuthenticatedOnDevice || forceUnauthorizedOnTrigger) {
          _emitNotification('ERROR:UNAUTHORIZED');
        } else if (forceTriggerFail) {
          _emitNotification('TRIGGER_FAIL');
        } else {
          final receivedHash = cmd.substring('TRIGGER:'.length);
          final expectedHash = BluetoothService.computeFnv1a64Hex(txNonce, devicePin);
          _emitNotification(receivedHash == expectedHash ? 'TRIGGER_OK' : 'TRIGGER_FAIL');
        }
      }
    });

    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final fakePlatform = FakeEsp32Platform();

  setUpAll(() {
    FlutterBluePlusPlatform.instance = fakePlatform;
  });

  setUp(() async {
    fakePlatform.reset();
    SharedPreferences.setMockInitialValues({
      'auto_connect': false,
      'auto_open': false,
    });
    dotenv.loadFromString(envString: '''
ESP32_DEVICE_NAME=ESP32-Portao
ESP32_SECURITY_PIN=123456
ESP32_SERVICE_UUID=4fafc201-1fb5-459e-8fcc-c5c9c331914b
ESP32_CHARACTERISTIC_UUID=beb5483e-36e1-4688-b7f5-ea07361b26a8
BLE_RSSI_THRESHOLD=-65
BLE_SCAN_TIMEOUT=2
BLE_AUTH_TIMEOUT=1
DEFAULT_AUTO_OPEN=false
DEFAULT_AUTO_CONNECT=false
''');
    await BluetoothService().resetForTest();
    await BluetoothService().init();
  });

  group('FNV-1a 64-bit hash', () {
    test('matches reference 64-bit unsigned FNV-1a vectors and pads to 16 lowercase hex chars', () {
      expect(BluetoothService.computeFnv1a64Hex('a', '1'), 'e661e41904a09e69');
      expect(BluetoothService.computeFnv1a64Hex('nonce123', '123456'), '671c8047b1ec4ab9');
      expect(BluetoothService.computeFnv1a64Hex('tx456', '123456'), 'b7121ea5afac2929');
      expect(BluetoothService.computeFnv1a64Hex('abc', 'áéí'), '3a5694730cda837f');
      // Leading zero padding check
      expect(BluetoothService.computeFnv1a64Hex('n235', '123456'), '00ac86ee727cbc2e');
    });
  });

  group('Fast BLE connection & protocol', () {
    test('filters scan by Service UUID, stops scan before autoConnect:false connect, enables 2902 notify before commands, and completes handshake + trigger', () async {
      final bt = BluetoothService();
      fakePlatform.notificationSuffix = '\r\n\x00';

      final connected = await bt.connect();

      expect(connected, isTrue);
      expect(bt.isConnected, isTrue);
      expect(bt.isAuthenticated, isTrue);
      expect(bt.isLastConnectionSecure, isTrue);
      expect(bt.connectedDeviceName, 'ESP32-Portao');
      expect(bt.lastError, isNull);

      // Verify scan filter includes exact Service UUID
      expect(fakePlatform.scanSettingsHistory, hasLength(1));
      expect(
        fakePlatform.scanSettingsHistory.first.withServices,
        contains(fbp.Guid('4fafc201-1fb5-459e-8fcc-c5c9c331914b')),
      );

      // Verify autoConnect: false
      expect(fakePlatform.connectRequests, hasLength(1));
      expect(fakePlatform.connectRequests.first.autoConnect, isFalse);

      // Verify exact ordering: startScan -> stopScan -> connect -> discoverServices -> setNotifyValue(true) -> CONNECT -> AUTH
      final startIdx = fakePlatform.callLog.indexOf('startScan');
      final stopIdx = fakePlatform.callLog.indexOf('stopScan');
      final connectIdx = fakePlatform.callLog.indexOf('connect');
      final discoverIdx = fakePlatform.callLog.indexOf('discoverServices');
      final notifyIdx = fakePlatform.callLog.indexOf('setNotifyValue:true');
      final writeConnectIdx = fakePlatform.callLog.indexOf('write:CONNECT');
      final writeAuthIdx = fakePlatform.callLog.indexWhere((e) => e.startsWith('write:AUTH:'));

      expect(startIdx, lessThan(stopIdx));
      expect(stopIdx, lessThan(connectIdx));
      expect(connectIdx, lessThan(discoverIdx));
      expect(discoverIdx, lessThan(notifyIdx));
      expect(notifyIdx, lessThan(writeConnectIdx));
      expect(writeConnectIdx, lessThan(writeAuthIdx));

      // Verify exact UTF-8 payloads without trailing newline
      expect(fakePlatform.writtenCommands[0], 'CONNECT');
      expect(fakePlatform.writtenCommands[1], 'AUTH:671c8047b1ec4ab9');

      // Stage B: trigger gate
      final triggered = await bt.triggerGate();
      expect(triggered, isTrue);
      expect(bt.lastError, isNull);
      expect(fakePlatform.writtenCommands[2], 'GET_TX_TOKEN');
      expect(fakePlatform.writtenCommands[3], 'TRIGGER:b7121ea5afac2929');
      expect(fakePlatform.writeTypes, everyElement(BmWriteType.withResponse));
    });

    test('blocks automatic trigger when RSSI is below threshold', () async {
      final bt = BluetoothService();
      fakePlatform.deviceRssi = -80;

      expect(await bt.connect(), isTrue);
      final autoTriggered = await bt.triggerGate(isAutomatic: true);
      expect(autoTriggered, isFalse);
      expect(fakePlatform.writtenCommands.where((c) => c == 'GET_TX_TOKEN'), isEmpty);

      // Manual trigger still succeeds regardless of RSSI threshold
      expect(await bt.triggerGate(isAutomatic: false), isTrue);
    });

    test('handles AUTH_FAIL cleanly, clears auth state, and allows reconnect after updating PIN', () async {
      final bt = BluetoothService();
      fakePlatform.devicePin = '654321';

      final firstAttempt = await bt.connect();
      expect(firstAttempt, isFalse);
      expect(bt.isDisconnected, isTrue);
      expect(bt.isAuthenticated, isFalse);
      expect(bt.isLastConnectionSecure, isFalse);
      expect(bt.lastError, contains('AUTH_FAIL'));
      expect(fakePlatform.callLog, contains('disconnect'));

      // Update PIN and reconnect cleanly
      await bt.setSecurityPin('654321');
      final secondAttempt = await bt.connect();
      expect(secondAttempt, isTrue);
      expect(bt.isAuthenticated, isTrue);
      expect(bt.lastError, isNull);
    });

    test('clears auth state on unexpected peripheral disconnect and allows clean reconnection', () async {
      final bt = BluetoothService();
      expect(await bt.connect(), isTrue);
      expect(bt.isAuthenticated, isTrue);

      fakePlatform.simulatePeripheralDisconnect();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(bt.isDisconnected, isTrue);
      expect(bt.isAuthenticated, isFalse);
      expect(bt.isLastConnectionSecure, isFalse);
      expect(bt.connectedDeviceName, isEmpty);
      expect(await bt.triggerGate(), isFalse);

      // Reconnect cleanly
      expect(await bt.connect(), isTrue);
      expect(bt.isAuthenticated, isTrue);
      expect(await bt.triggerGate(), isTrue);
    });

    test('clears auth state and disconnects when ESP32 responds ERROR:UNAUTHORIZED', () async {
      final bt = BluetoothService();
      expect(await bt.connect(), isTrue);

      fakePlatform.forceUnauthorizedOnTrigger = true;
      final triggered = await bt.triggerGate();

      expect(triggered, isFalse);
      expect(bt.isDisconnected, isTrue);
      expect(bt.isAuthenticated, isFalse);
      expect(bt.lastError, contains('ERROR:UNAUTHORIZED'));
    });

    test('handles TRIGGER_FAIL cleanly without crashing', () async {
      final bt = BluetoothService();
      expect(await bt.connect(), isTrue);

      fakePlatform.forceTriggerFail = true;
      final triggered = await bt.triggerGate();

      expect(triggered, isFalse);
      expect(bt.lastError, contains('TRIGGER_FAIL'));
      expect(bt.isConnected, isTrue);
    });

    test('times out cleanly when CHALLENGE or TX_TOKEN notification is lost', () async {
      final bt = BluetoothService();

      // Drop CHALLENGE response
      fakePlatform.dropResponseForCommand = 'CONNECT';
      expect(await bt.connect(), isFalse);
      expect(bt.isDisconnected, isTrue);
      expect(bt.isAuthenticated, isFalse);
      expect(bt.lastError, contains('CHALLENGE'));

      // Reconnect normally, then drop TX_TOKEN response
      fakePlatform.dropResponseForCommand = null;
      expect(await bt.connect(), isTrue);

      fakePlatform.dropResponseForCommand = 'GET_TX_TOKEN';
      expect(await bt.triggerGate(), isFalse);
      expect(bt.lastError, contains('TX_TOKEN'));

      // Drop TRIGGER_OK response
      fakePlatform.dropResponseForCommand = 'TRIGGER:';
      expect(await bt.triggerGate(), isFalse);
      expect(bt.lastError, contains('TRIGGER_OK'));

      // Disconnect and drop AUTH_OK response
      await bt.disconnect();
      fakePlatform.dropResponseForCommand = 'AUTH:';
      expect(await bt.connect(), isFalse);
      expect(bt.isDisconnected, isTrue);
      expect(bt.isAuthenticated, isFalse);
      expect(bt.lastError, contains('autenticação'));
    });

    test('connects using Service UUID filter even if device name is absent in advertisement', () async {
      final bt = BluetoothService();
      fakePlatform.advertiseDeviceName = false;
      fakePlatform.advertiseServiceUuid = true;

      expect(await bt.connect(), isTrue);
      expect(bt.isConnected, isTrue);
      expect(bt.isAuthenticated, isTrue);
      expect(bt.connectedDeviceName, 'ESP32-Portao');
    });

    test('stops scan on timeout and aborts scan immediately on disconnect()', () async {
      final bt = BluetoothService();
      fakePlatform.suppressScanResults = true;

      // Scan timeout stops scan and resets state
      expect(await bt.connect(), isFalse);
      expect(bt.isDisconnected, isTrue);
      expect(fakePlatform.callLog, contains('stopScan'));

      // Cancelling via disconnect() mid-scan aborts promptly without waiting full scan timeout
      fakePlatform.callLog.clear();
      final sw = Stopwatch()..start();
      final connectFuture = bt.connect();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(bt.isConnecting, isTrue);
      await bt.disconnect();
      final result = await connectFuture;
      sw.stop();

      expect(result, isFalse);
      expect(bt.isDisconnected, isTrue);
      expect(fakePlatform.callLog, contains('stopScan'));
      expect(sw.elapsedMilliseconds, lessThan(1000));
    });

    test('handles 7 rapid connect/disconnect cycles without hitting scan-too-frequently error', () async {
      final bt = BluetoothService();
      fakePlatform.maxScansBeforeThrottle = 5;

      for (int i = 0; i < 7; i++) {
        expect(await bt.connect(), isTrue, reason: 'Cycle $i connect should succeed');
        expect(bt.isConnected, isTrue);
        expect(bt.isAuthenticated, isTrue);
        expect(await bt.triggerGate(), isTrue, reason: 'Cycle $i trigger should succeed');
        await bt.disconnect();
        expect(bt.isDisconnected, isTrue);
        expect(bt.isAuthenticated, isFalse);
      }

      // Should have stopped scanning before hitting the 5-scan throttle
      expect(fakePlatform.scanCount, lessThanOrEqualTo(4));
    });

    test('serializes connect() behind an in-flight disconnect() teardown', () async {
      final bt = BluetoothService();
      fakePlatform.disconnectDelayMs = 80;

      expect(await bt.connect(), isTrue);
      fakePlatform.callLog.clear();

      // Fire disconnect without awaiting, then immediately call connect()
      final disconnectFuture = bt.disconnect();
      expect(bt.isDisconnecting, isTrue);
      final reconnectFuture = bt.connect();

      expect(await reconnectFuture, isTrue);
      await disconnectFuture;

      final disconnectIdx = fakePlatform.callLog.indexOf('disconnect');
      final nextConnectIdx = fakePlatform.callLog.indexOf('connect');
      expect(disconnectIdx, greaterThanOrEqualTo(0));
      expect(disconnectIdx, lessThan(nextConnectIdx));
    });

    test('retries once on transient GATT 133 connect error and formats persistent failures cleanly', () async {
      final bt = BluetoothService();

      // 1 transient failure -> auto-retry succeeds
      fakePlatform.failConnectAttemptsRemaining = 1;
      expect(await bt.connect(), isTrue);
      expect(bt.isConnected, isTrue);
      await bt.disconnect();

      // 2 consecutive failures -> fails cleanly with friendly error (not raw exception dump)
      fakePlatform.failConnectAttemptsRemaining = 2;
      expect(await bt.connect(), isFalse);
      expect(bt.isDisconnected, isTrue);
      expect(bt.isAuthenticated, isFalse);
      expect(bt.lastError, contains('GATT 133'));
      expect(bt.lastError, isNot(contains('FlutterBluePlusException')));
    });

    test('sets lastError when ESP32 disconnects unexpectedly during handshake', () async {
      final bt = BluetoothService();
      fakePlatform.disconnectOnConnectCommand = true;

      expect(await bt.connect(), isFalse);
      expect(bt.isDisconnected, isTrue);
      expect(bt.isAuthenticated, isFalse);
      expect(bt.lastError, isNotNull);
      expect(bt.lastError, contains('desconectou'));
    });

    test('resets stale RSSI on cached reconnect so automatic trigger cannot use old strong RSSI', () async {
      final bt = BluetoothService();
      fakePlatform.deviceRssi = -50;

      // Burn 4 scans so the 5th reconnect reuses cached device without scanning
      for (int i = 0; i < 4; i++) {
        expect(await bt.connect(), isTrue);
        await bt.disconnect();
      }

      // Now simulate RSSI read failure on cached reconnect
      fakePlatform.failReadRssi = true;
      expect(await bt.connect(), isTrue);
      expect(bt.lastRssi, -100);
      expect(await bt.triggerGate(isAutomatic: true), isFalse);
    });
  });
}
