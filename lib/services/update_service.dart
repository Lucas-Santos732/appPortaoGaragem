import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

typedef HttpGetFn = Future<({int statusCode, String body})> Function(
  Uri uri,
  Map<String, String> headers,
);

class UpdateService extends ChangeNotifier {
  static const String defaultGithubRepo = 'Lucas-Santos732/appPortaoGaragem';
  static const String defaultAppVersion = '1.0.0+1';
  static const MethodChannel _channel = MethodChannel(
    'com.lucassouza.app_portao_garagem/app_update',
  );

  // Singleton Pattern
  static final UpdateService _instance = UpdateService._internal();
  factory UpdateService() => _instance;
  UpdateService._internal();

  String _repo = defaultGithubRepo;
  String _currentVersion = defaultAppVersion;
  String? _latestVersion;
  String? _releaseNotes;
  String? _downloadUrl;
  String? _errorMessage;
  DateTime? _lastCheckedAt;
  bool _isChecking = false;
  bool _hasUpdate = false;
  HttpGetFn? _httpGetOverride;

  // Getters
  String get repo => _repo;
  String get currentVersion => _currentVersion;
  String? get latestVersion => _latestVersion;
  String? get releaseNotes => _releaseNotes;
  String? get downloadUrl => _downloadUrl;
  String? get errorMessage => _errorMessage;
  DateTime? get lastCheckedAt => _lastCheckedAt;
  bool get isChecking => _isChecking;
  bool get hasUpdate => _hasUpdate;

  String _envOrDefault(String key, String fallback) {
    if (!dotenv.isInitialized) return fallback;
    final val = dotenv.get(key, fallback: fallback).trim();
    return val.isEmpty ? fallback : val;
  }

  Future<void> init({bool checkOnStart = true}) async {
    _repo = _envOrDefault('GITHUB_REPO', defaultGithubRepo);
    await _loadCurrentAppVersion();
    notifyListeners();

    if (checkOnStart) {
      unawaited(checkForUpdates(silent: true));
    }
  }

  Future<void> _loadCurrentAppVersion() async {
    try {
      final info = await _channel.invokeMapMethod<String, dynamic>('getAppVersion');
      if (info != null) {
        final name = (info['versionName'] as String?)?.trim();
        final code = info['versionCode'];
        if (name != null && name.isNotEmpty) {
          _currentVersion = code != null ? '$name+$code' : name;
          return;
        }
      }
    } catch (_) {
      // Fallback for non-Android platforms or unit tests
    }
    _currentVersion = defaultAppVersion;
  }

  /// Parses `v1.2.3+4` or `1.2.3` into ([major, minor, patch], buildNumber).
  @visibleForTesting
  static ({List<int> core, int? build}) parseVersion(String raw) {
    var cleaned = raw.trim();
    if (cleaned.startsWith('v') || cleaned.startsWith('V')) {
      cleaned = cleaned.substring(1).trim();
    }
    final plusSplit = cleaned.split('+');
    final corePart = plusSplit.first.split('-').first;
    final coreNums = corePart
        .split('.')
        .map((part) => int.tryParse(part.trim()) ?? 0)
        .toList();
    while (coreNums.length < 3) {
      coreNums.add(0);
    }
    final buildNum = plusSplit.length > 1 ? int.tryParse(plusSplit[1].trim()) : null;
    return (core: coreNums.take(3).toList(), build: buildNum);
  }

  /// Returns true if [remote] represents a strictly newer version than [current].
  @visibleForTesting
  static bool isNewerVersion(String remote, String current) {
    final r = parseVersion(remote);
    final c = parseVersion(current);

    for (int i = 0; i < 3; i++) {
      if (r.core[i] > c.core[i]) return true;
      if (r.core[i] < c.core[i]) return false;
    }

    if (r.build != null && c.build != null) {
      return r.build! > c.build!;
    }
    return false;
  }

  Future<({int statusCode, String body})> _defaultHttpGet(
    Uri uri,
    Map<String, String> headers,
  ) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(uri).timeout(const Duration(seconds: 8));
      headers.forEach(request.headers.set);
      final response = await request.close().timeout(const Duration(seconds: 8));
      final body = await response.transform(utf8.decoder).join().timeout(
        const Duration(seconds: 8),
      );
      return (statusCode: response.statusCode, body: body);
    } finally {
      client.close(force: true);
    }
  }

  Future<({int statusCode, String body})> _httpGet(
    Uri uri,
    Map<String, String> headers,
  ) {
    final override = _httpGetOverride;
    if (override != null) return override(uri, headers);
    return _defaultHttpGet(uri, headers);
  }

  Future<bool> checkForUpdates({bool silent = false}) async {
    if (_isChecking) return _hasUpdate;

    _isChecking = true;
    if (!silent) {
      _errorMessage = null;
    }
    notifyListeners();

    try {
      final releaseUri = Uri.https('api.github.com', '/repos/$_repo/releases/latest');
      final res = await _httpGet(releaseUri, {
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'appPortaoGaragem',
      });

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final tagName = (data['tag_name'] as String?)?.trim() ?? '';
        final body = (data['body'] as String?)?.trim();
        final htmlUrl = (data['html_url'] as String?)?.trim();

        String? apkUrl;
        final assets = data['assets'];
        if (assets is List) {
          for (final asset in assets) {
            if (asset is Map<String, dynamic>) {
              final name = (asset['name'] as String?)?.toLowerCase() ?? '';
              final url = (asset['browser_download_url'] as String?)?.trim();
              if (name.endsWith('.apk') && url != null && url.isNotEmpty) {
                apkUrl = url;
                break;
              }
            }
          }
        }

        if (tagName.isNotEmpty) {
          _latestVersion = tagName;
          _releaseNotes = (body != null && body.isNotEmpty) ? body : null;
          _downloadUrl = apkUrl ?? htmlUrl ?? 'https://github.com/$_repo/releases/latest';
          _hasUpdate = isNewerVersion(tagName, _currentVersion);
          _errorMessage = null;
          _lastCheckedAt = DateTime.now();
          return _hasUpdate;
        }
      }

      // Fallback when no GitHub Release exists yet (404): check pubspec.yaml on main
      if (res.statusCode == 404) {
        final pubspecUri = Uri.https(
          'raw.githubusercontent.com',
          '/$_repo/main/pubspec.yaml',
        );
        final pubspecRes = await _httpGet(pubspecUri, {
          'User-Agent': 'appPortaoGaragem',
        });

        if (pubspecRes.statusCode == 200) {
          final match = RegExp(
            r'^version:\s*([^\s#]+)',
            multiLine: true,
          ).firstMatch(pubspecRes.body);
          final remoteVersion = match?.group(1)?.trim();
          if (remoteVersion != null && remoteVersion.isNotEmpty) {
            _latestVersion = remoteVersion;
            _releaseNotes = 'Nova versão disponível no repositório GitHub ($_repo).';
            _downloadUrl = 'https://github.com/$_repo/releases';
            _hasUpdate = isNewerVersion(remoteVersion, _currentVersion);
            _errorMessage = null;
            _lastCheckedAt = DateTime.now();
            return _hasUpdate;
          }
        }
      }

      if (!silent) {
        _errorMessage = 'Não foi possível verificar atualizações (HTTP ${res.statusCode}).';
      }
      return false;
    } catch (e) {
      debugPrint('[UPDATE] Erro ao verificar atualizações no GitHub: $e');
      if (!silent) {
        _errorMessage = 'Sem conexão para verificar atualizações no GitHub.';
      }
      return false;
    } finally {
      _isChecking = false;
      notifyListeners();
    }
  }

  Future<bool> openUpdateDownload() async {
    final targetUrl = _downloadUrl ?? 'https://github.com/$_repo/releases';
    try {
      final result = await _channel.invokeMethod<bool>('openUrl', {
        'url': targetUrl,
      });
      return result ?? true;
    } catch (e) {
      debugPrint('[UPDATE] Erro ao abrir URL de atualização ($targetUrl): $e');
      _errorMessage = 'Não foi possível abrir o link de atualização.';
      notifyListeners();
      return false;
    }
  }

  @visibleForTesting
  void configureForTest({
    String? repo,
    String? currentVersion,
    HttpGetFn? httpGetOverride,
  }) {
    if (repo != null) _repo = repo;
    if (currentVersion != null) _currentVersion = currentVersion;
    _httpGetOverride = httpGetOverride;
    _latestVersion = null;
    _releaseNotes = null;
    _downloadUrl = null;
    _errorMessage = null;
    _lastCheckedAt = null;
    _isChecking = false;
    _hasUpdate = false;
    notifyListeners();
  }
}
