import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smartsocket/controllers/socket_controller.dart';
import 'package:smartsocket/main.dart';
import 'package:smartsocket/services/cozylife_client.dart';
import 'package:smartsocket/services/cozylife_protocol.dart';
import 'package:smartsocket/services/lan_scanner_service.dart';
import 'package:smartsocket/services/socket_storage_service.dart';

class _FakeCozyLifeClient implements CozyLifeClientBase {
  final Map<String, bool> switchStates = {
    '192.168.1.3': true,
    '192.168.1.4': true,
    '192.168.1.6': false,
    '192.168.1.9': true,
  };

  final Map<String, int> powerMap = {
    '192.168.1.3': 50,
    '192.168.1.4': 60,
    '192.168.1.6': 0,
    '192.168.1.9': 80,
  };

  @override
  Future<CozyLifeDeviceInfo> fetchInfo(
    String ip, {
    int port = CozyLifeProtocol.defaultPort,
    Duration? timeout,
  }) async {
    return CozyLifeDeviceInfo(
      did: 'did_$ip',
      dtp: '02',
      pid: '2MWESf',
      mac: '0050c2000001',
      ip: ip,
      rssi: -45,
      sv: '1.0.2',
    );
  }

  @override
  Future<CozyLifeSocketState> queryState(
    String ip, {
    int port = CozyLifeProtocol.defaultPort,
    bool includeMetering = true,
    Duration? timeout,
  }) async {
    final isOn = switchStates[ip] ?? false;
    final power = isOn ? (powerMap[ip] ?? 25) : 0;
    return CozyLifeSocketState(
      isOn: isOn,
      powerWatts: power,
      voltageVolts: 225,
      currentMa: isOn ? 230 : 0,
      energyWh: 50,
    );
  }

  @override
  Future<CozyLifeSocketState> setSwitch(
    String ip,
    bool turnOn, {
    int port = CozyLifeProtocol.defaultPort,
    bool includeMetering = true,
    Duration? timeout,
  }) async {
    switchStates[ip] = turnOn;
    return queryState(ip, port: port, includeMetering: includeMetering);
  }

  @override
  Future<CozyLifeProbeResult?> probeDevice(
    String ip, {
    int port = CozyLifeProtocol.defaultPort,
    Duration? timeout,
  }) async {
    return null;
  }
}

void main() {
  testWidgets('HomeScreen menampilkan 4 socket F660, total daya, dan toggle',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final fakeClient = _FakeCozyLifeClient();
    final controller = SocketController(
      client: fakeClient,
      scanner: LanScannerService(client: fakeClient),
      storage: SocketStorageService(),
    );
    await controller.initialize(startTimer: false);

    await tester.pumpWidget(SmartSocketApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('Socket 1'), findsOneWidget);
    expect(find.text('Socket 2'), findsOneWidget);
    expect(find.text('Socket 3'), findsOneWidget);
    expect(find.text('Socket 4'), findsOneWidget);

    // 3 nyala (50W + 60W + 80W = 190W)
    expect(find.text('3 / 4'), findsOneWidget);
    expect(find.text('190 W'), findsOneWidget);

    // Toggle Socket 1 (dari ON ke OFF)
    await tester.tap(find.byKey(const ValueKey('power_btn_786768900050c2cef79f')));
    await tester.pumpAndSettle();

    expect(fakeClient.switchStates['192.168.1.3'], isFalse);
    expect(find.text('2 / 4'), findsOneWidget);
    expect(find.text('140 W'), findsOneWidget);

    controller.dispose();
  });
}
