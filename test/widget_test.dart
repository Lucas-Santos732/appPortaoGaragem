import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:app_portao_garagem/main.dart';
import 'package:app_portao_garagem/services/bluetooth_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('App smoke test - verifies initial render', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({
      'auto_connect': false,
      'auto_open': false,
    });

    // Load in-memory env test defaults
    dotenv.loadFromString(envString: '''
ESP32_DEVICE_NAME=ESP32-Portao
ESP32_SECURITY_PIN=123456
ESP32_SERVICE_UUID=4fafc201-1fb5-459e-8fcc-c5c9c331914b
ESP32_CHARACTERISTIC_UUID=beb5483e-36e1-4688-b7f5-ea07361b26a8
BLE_RSSI_THRESHOLD=-65
BLE_SCAN_TIMEOUT=10
BLE_AUTH_TIMEOUT=5
DEFAULT_AUTO_OPEN=false
DEFAULT_AUTO_CONNECT=false
DEVICE_LABEL_MOBILE=Celular Teste
DEVICE_LABEL_TABLET=Tablet Teste
''');

    final btService = BluetoothService();
    await btService.init();

    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();

    // Verify main screen title
    expect(find.text('GARAGEM'), findsOneWidget);
    expect(find.text('STATUS DO BLUETOOTH'), findsOneWidget);
  });
}
