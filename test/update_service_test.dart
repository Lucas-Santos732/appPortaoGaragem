import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_portao_garagem/services/update_service.dart';

void main() {
  group('UpdateService version comparison', () {
    test('compares semantic versions and build numbers accurately', () {
      expect(UpdateService.isNewerVersion('v1.0.1', '1.0.0+1'), isTrue);
      expect(UpdateService.isNewerVersion('1.1.0', '1.0.9+50'), isTrue);
      expect(UpdateService.isNewerVersion('2.0.0', '1.9.9'), isTrue);
      expect(UpdateService.isNewerVersion('1.0.0+2', '1.0.0+1'), isTrue);

      expect(UpdateService.isNewerVersion('v1.0.0', '1.0.0+1'), isFalse);
      expect(UpdateService.isNewerVersion('1.0.0+1', '1.0.0+1'), isFalse);
      expect(UpdateService.isNewerVersion('0.9.9', '1.0.0+1'), isFalse);
    });
  });

  group('UpdateService GitHub checks', () {
    test('detects newer GitHub release and prefers APK asset download URL', () async {
      final service = UpdateService();
      service.configureForTest(
        repo: 'Lucas-Santos732/appPortaoGaragem',
        currentVersion: '1.0.0+1',
        httpGetOverride: (uri, headers) async {
          expect(uri.host, 'api.github.com');
          expect(uri.path, '/repos/Lucas-Santos732/appPortaoGaragem/releases/latest');
          return (
            statusCode: 200,
            body: jsonEncode({
              'tag_name': 'v1.2.0',
              'body': 'Conexão BLE mais rápida',
              'html_url': 'https://github.com/Lucas-Santos732/appPortaoGaragem/releases/tag/v1.2.0',
              'assets': [
                {
                  'name': 'app-portao-v1.2.0.apk',
                  'browser_download_url':
                      'https://github.com/Lucas-Santos732/appPortaoGaragem/releases/download/v1.2.0/app-portao-v1.2.0.apk',
                },
              ],
            }),
          );
        },
      );

      final hasUpdate = await service.checkForUpdates();

      expect(hasUpdate, isTrue);
      expect(service.hasUpdate, isTrue);
      expect(service.latestVersion, 'v1.2.0');
      expect(service.releaseNotes, 'Conexão BLE mais rápida');
      expect(service.downloadUrl, endsWith('.apk'));
      expect(service.errorMessage, isNull);
    });

    test('falls back to pubspec.yaml on main when no GitHub Release exists (404)', () async {
      final service = UpdateService();
      service.configureForTest(
        repo: 'Lucas-Santos732/appPortaoGaragem',
        currentVersion: '1.0.0+1',
        httpGetOverride: (uri, headers) async {
          if (uri.host == 'api.github.com') {
            return (statusCode: 404, body: '{"message":"Not Found"}');
          }
          expect(uri.host, 'raw.githubusercontent.com');
          expect(uri.path, '/Lucas-Santos732/appPortaoGaragem/main/pubspec.yaml');
          return (
            statusCode: 200,
            body: 'name: app_portao_garagem\nversion: 1.0.1+2\n',
          );
        },
      );

      final hasUpdate = await service.checkForUpdates();

      expect(hasUpdate, isTrue);
      expect(service.latestVersion, '1.0.1+2');
      expect(service.downloadUrl, 'https://github.com/Lucas-Santos732/appPortaoGaragem/releases');
      expect(service.errorMessage, isNull);
    });

    test('reports up-to-date when remote version matches installed version', () async {
      final service = UpdateService();
      service.configureForTest(
        repo: 'Lucas-Santos732/appPortaoGaragem',
        currentVersion: '1.0.0+1',
        httpGetOverride: (uri, headers) async => (
          statusCode: 200,
          body: jsonEncode({
            'tag_name': 'v1.0.0',
            'html_url': 'https://github.com/Lucas-Santos732/appPortaoGaragem/releases/tag/v1.0.0',
            'assets': [],
          }),
        ),
      );

      final hasUpdate = await service.checkForUpdates();

      expect(hasUpdate, isFalse);
      expect(service.hasUpdate, isFalse);
      expect(service.latestVersion, 'v1.0.0');
      expect(service.errorMessage, isNull);
    });

    test('handles network errors gracefully without crashing', () async {
      final service = UpdateService();
      service.configureForTest(
        repo: 'Lucas-Santos732/appPortaoGaragem',
        currentVersion: '1.0.0+1',
        httpGetOverride: (uri, headers) async {
          throw Exception('Network unreachable');
        },
      );

      final hasUpdate = await service.checkForUpdates(silent: false);

      expect(hasUpdate, isFalse);
      expect(service.isChecking, isFalse);
      expect(service.errorMessage, isNotNull);
    });
  });
}
