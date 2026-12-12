import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import '../theme/app_theme.dart';
import '../widgets/responsive_layout.dart';
import '../widgets/garage_logo.dart';
import '../services/bluetooth_service.dart';
import '../services/update_service.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with SingleTickerProviderStateMixin {
  final BluetoothService _btService = BluetoothService();
  final UpdateService _updateService = UpdateService();
  late AnimationController _pulseController;

  bool _isSendingSignal = false;
  bool _signalSuccess = false;
  Timer? _successResetTimer;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    );
    _syncPulseAnimation();

    // Listen to Bluetooth and Update services to refresh UI
    _btService.addListener(_onBluetoothServiceUpdate);
    _updateService.addListener(_onUpdateServiceChanged);
  }

  @override
  void dispose() {
    _successResetTimer?.cancel();
    _btService.removeListener(_onBluetoothServiceUpdate);
    _updateService.removeListener(_onUpdateServiceChanged);
    _pulseController.dispose();
    super.dispose();
  }

  void _onUpdateServiceChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _syncPulseAnimation() {
    final shouldAnimate = _isSendingSignal || _btService.isConnecting;
    if (shouldAnimate && !_pulseController.isAnimating) {
      _pulseController.repeat(reverse: true);
    } else if (!shouldAnimate && _pulseController.isAnimating) {
      _pulseController.stop();
      _pulseController.value = 0.0;
    }
  }

  void _onBluetoothServiceUpdate() {
    if (mounted) {
      if (!_btService.isConnected && _signalSuccess) {
        _successResetTimer?.cancel();
        _signalSuccess = false;
      }

      _syncPulseAnimation();
      setState(() {});
    }
  }

  Future<void> _triggerGate({bool isAutomatic = false}) async {
    if (!_btService.isConnected || _isSendingSignal) return;

    _successResetTimer?.cancel();
    setState(() {
      _isSendingSignal = true;
      _signalSuccess = false;
    });
    _syncPulseAnimation();

    _addLog(
      isAutomatic ? "Enviando sinal automático por proximidade..." : "Enviando sinal para acionar...",
      _getDeviceName(),
    );

    // Call Bluetooth service to trigger and wait for validation
    bool success = await _btService.triggerGate(isAutomatic: isAutomatic);

    if (mounted) {
      setState(() {
        _isSendingSignal = false;
        _syncPulseAnimation();

        if (success && _btService.isConnected) {
          _signalSuccess = true;
          _addLog(
            isAutomatic ? "Abertura automática autorizada" : "Sinal OK Recebido - Portão Acionado",
            _getDeviceName(),
            isSuccess: true,
          );
        } else {
          _addLog(
            _btService.lastError ??
                (isAutomatic
                    ? "Abertura automática bloqueada por segurança (sinal fraco)"
                    : "Erro de segurança: Sem resposta do ESP32 ou assinatura inválida"),
            _getDeviceName(),
            isError: true,
          );
        }
      });

      // Clear the green success state after 2 seconds
      if (success && _btService.isConnected) {
        _successResetTimer = Timer(const Duration(seconds: 2), () {
          if (mounted) {
            setState(() {
              _signalSuccess = false;
            });
          }
        });
      }
    }
  }

  String _getDeviceName() {
    final isTablet = ResponsiveLayout.isTablet(context);
    final key = isTablet ? 'DEVICE_LABEL_TABLET' : 'DEVICE_LABEL_MOBILE';
    final fallback = isTablet ? 'Tablet Central' : 'Celular';
    return dotenv.isInitialized
        ? dotenv.get(key, fallback: fallback)
        : fallback;
  }

  void _addLog(
    String action,
    String device, {
    bool isSuccess = false,
    bool isError = false,
  }) {
    debugPrint("[$device] $action (Success: $isSuccess, Error: $isError)");
  }

  Color _getStatusColor() {
    if (_signalSuccess) return AppTheme.stateSuccess;
    if (_isSendingSignal) return AppTheme.stateConnecting;

    switch (_btService.connectionState) {
      case BluetoothConnectionState.disconnected:
        return AppTheme.stateDisconnected;
      case BluetoothConnectionState.connecting:
        return AppTheme.stateConnecting;
      case BluetoothConnectionState.connected:
        return AppTheme.stateConnected;
    }
  }

  String _getStatusText() {
    if (_signalSuccess) return "SINAL ENVIADO (OK)";
    if (_isSendingSignal) return "ENVIANDO SINAL...";

    switch (_btService.connectionState) {
      case BluetoothConnectionState.disconnected:
        return "DESCONECTADO";
      case BluetoothConnectionState.connecting:
        return "CONECTANDO...";
      case BluetoothConnectionState.connected:
        return "CONECTADO";
    }
  }

  IconData _getStatusIcon() {
    if (_signalSuccess) return Icons.check_circle;
    if (_isSendingSignal) return Icons.sensors;

    switch (_btService.connectionState) {
      case BluetoothConnectionState.disconnected:
        return Icons.bluetooth_disabled;
      case BluetoothConnectionState.connecting:
        return Icons.bluetooth_searching;
      case BluetoothConnectionState.connected:
        return Icons.bluetooth_connected;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const GarageLogo(size: 26, color: AppTheme.primaryBlue),
            const SizedBox(width: 10),
            Text(
              "GARAGEM",
              style: Theme.of(context).appBarTheme.titleTextStyle,
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: Icon(
              _btService.isConnected ? Icons.link : Icons.link_off,
              color: _getStatusColor(),
            ),
            onPressed: () {
              if (_btService.isConnected) {
                _btService.disconnect();
                _addLog("Desconectado manualmente", _getDeviceName());
              } else if (_btService.isDisconnected) {
                _btService.connect();
                _addLog("Buscando ESP32...", _getDeviceName());
              }
            },
          ),
        ],
      ),
      body: SafeArea(
        child: ResponsiveLayout(
          mobile: _buildMobileLayout(),
          tablet: _buildTabletLayout(),
        ),
      ),
    );
  }

  // ==========================================
  // MOBILE PORTRAIT LAYOUT
  // ==========================================
  Widget _buildMobileLayout() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isLandscape = constraints.maxWidth > constraints.maxHeight;

        if (isLandscape) {
          return SingleChildScrollView(
            padding: const EdgeInsets.symmetric(
              horizontal: 16.0,
              vertical: 8.0,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_updateService.hasUpdate) ...[
                  _buildUpdateBanner(),
                  const SizedBox(height: 8),
                ],
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Left side: Control Panel
                    Expanded(
                      flex: 8,
                      child: _buildCentralControlSection(isTablet: false),
                    ),
                    const SizedBox(width: 12),
                    // Right side: Settings Panel
                    Expanded(flex: 9, child: _buildSettingsCard()),
                  ],
                ),
              ],
            ),
          );
        } else {
          return SingleChildScrollView(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_updateService.hasUpdate) ...[
                  _buildUpdateBanner(),
                  const SizedBox(height: 12),
                ],
                _buildCentralControlSection(isTablet: false),
                const SizedBox(height: 16),
                _buildSettingsCard(),
              ],
            ),
          );
        }
      },
    );
  }

  // ==========================================
  // CAR TABLET LANDSCAPE LAYOUT
  // ==========================================
  Widget _buildTabletLayout() {
    return Padding(
      padding: const EdgeInsets.all(24.0),
      child: Column(
        children: [
          if (_updateService.hasUpdate) ...[
            _buildUpdateBanner(),
            const SizedBox(height: 16),
          ],
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Left side: Large Control Panel for Driver
                Expanded(
                  flex: 6,
                  child: Center(
                    child: SingleChildScrollView(
                      child: _buildCentralControlSection(isTablet: false),
                    ),
                  ),
                ),
                const SizedBox(width: 24),
                // Right side: Settings Panel
                Expanded(
                  flex: 4,
                  child: Center(
                    child: SingleChildScrollView(child: _buildSettingsCard()),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // REUSABLE COMPONENTS
  // ==========================================

  Widget _buildCentralControlSection({required bool isTablet}) {
    final statusColor = _getStatusColor();
    final bool isReady = _btService.isConnected && !_isSendingSignal;

    return Card(
      elevation: 6,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              AppTheme.cardBg,
              AppTheme.cardBgElevated.withValues(alpha: 0.5),
            ],
          ),
        ),
        padding: EdgeInsets.symmetric(
          horizontal: isTablet ? 24.0 : 16.0,
          vertical: 24.0,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Stylized American Garage Logo Header
            const SizedBox(height: 5),

            // Bluetooth Status Indicator with Glowing Ring
            Stack(
              alignment: Alignment.center,
              children: [
                // Glowing background circle
                Container(
                  width: isTablet ? 170 : 130,
                  height: isTablet ? 170 : 130,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: statusColor.withValues(alpha: 0.2),
                        blurRadius: 40,
                        spreadRadius: 10,
                      ),
                    ],
                  ),
                ),
                // Pulse or Progress ring during search/sending
                _isSendingSignal || _btService.isConnecting
                    ? ScaleTransition(
                        scale: Tween(
                          begin: 0.95,
                          end: 1.05,
                        ).animate(_pulseController),
                        child: SizedBox(
                          width: isTablet ? 160 : 120,
                          height: isTablet ? 160 : 120,
                          child: CircularProgressIndicator(
                            strokeWidth: 4,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              statusColor,
                            ),
                          ),
                        ),
                      )
                    : Container(
                        width: isTablet ? 160 : 120,
                        height: isTablet ? 160 : 120,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: statusColor.withValues(alpha: 0.3),
                            width: 2,
                          ),
                        ),
                      ),
                // Inner button to trigger (Huge target for driving safety)
                InkWell(
                  onTap: isReady ? _triggerGate : null,
                  borderRadius: BorderRadius.circular(100),
                  child: Container(
                    width: isTablet ? 130 : 100,
                    height: isTablet ? 130 : 100,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppTheme.obsidianBg,
                      border: Border.all(color: statusColor, width: 3),
                    ),
                    child: Icon(
                      _getStatusIcon(),
                      size: isTablet ? 54 : 40,
                      color: statusColor,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),

            // Status Label
            Text(
              "STATUS DO BLUETOOTH",
              style: TextStyle(
                fontSize: isTablet ? 13 : 11,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.5,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              _getStatusText(),
              style: TextStyle(
                fontSize: isTablet ? 28 : 22,
                fontWeight: FontWeight.w900,
                color: statusColor,
                shadows: [
                  Shadow(
                    color: statusColor.withValues(alpha: 0.5),
                    blurRadius: 10,
                  ),
                ],
              ),
            ),
            if (_btService.isConnected) ...[
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    Icons.security,
                    size: 14,
                    color: AppTheme.stateSuccess,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    "Autenticado via FNV-1a 64-bit (${_btService.lastRssi} dBm)",
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ],
            if (_btService.lastError != null &&
                !_signalSuccess &&
                !_isSendingSignal &&
                !_btService.isConnecting) ...[
              const SizedBox(height: 8),
              Text(
                _btService.lastError!,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: AppTheme.stateDisconnected,
                ),
              ),
            ],
            const SizedBox(height: 20),

            // Action Button
            SizedBox(
              width: double.infinity,
              height: isTablet ? 72 : 56, // Original comfortable height
              child: ElevatedButton(
                onPressed: isReady ? _triggerGate : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: isReady
                      ? AppTheme.primaryBlue
                      : Colors.grey[800],
                  foregroundColor: Colors.white,
                  shadowColor: isReady
                      ? AppTheme.primaryBlue.withValues(alpha: 0.4)
                      : Colors.transparent,
                  elevation: isReady ? 8 : 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.sensors, size: isTablet ? 28 : 22),
                    const SizedBox(width: 12),
                    Text(
                      "ACIONAR PORTÃO",
                      style: TextStyle(
                        fontSize: isTablet ? 18 : 16,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (isTablet) const Spacer(),
          ],
        ),
      ),
    );
  }

  Widget _buildSettingsCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Row(
              children: [
                Icon(Icons.settings, color: AppTheme.primaryBlue, size: 18),
                SizedBox(width: 8),
                Text(
                  "CONFIGURAÇÕES",
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ],
            ),
            const Divider(color: Color(0xFF2C2C35), height: 16),

            // Auto Connect Toggle
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text(
                "Conexão Automática",
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
              ),
              subtitle: const Text(
                "Conectar ao iniciar o app",
                style: TextStyle(fontSize: 11),
              ),
              value: _btService.autoConnect,
              onChanged: (bool val) {
                _btService.setAutoConnect(val);
                _addLog(
                  val
                      ? "Conexão automática ativada"
                      : "Conexão automática desativada",
                  _getDeviceName(),
                );
              },
            ),

            // Auto Open Toggle
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text(
                "Abrir App Automaticamente",
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
              ),
              subtitle: const Text(
                "Abrir ao parear com Bluetooth",
                style: TextStyle(fontSize: 11),
              ),
              value: _btService.autoOpen,
              onChanged: (bool val) {
                _btService.setAutoOpen(val);
                _addLog(
                  val
                      ? "Abertura automática ativada"
                      : "Abertura automática desativada",
                  _getDeviceName(),
                );
              },
            ),

            const Divider(color: Color(0xFF2C2C35), height: 16),

            // Security PIN Settings Tile
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text(
                "Chave de Segurança (PIN)",
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
              ),
              subtitle: Text(
                "••••••${_btService.securityPin.length > 6 ? '••' : ''}",
                style: const TextStyle(fontSize: 11),
              ),
              trailing: const Icon(
                Icons.lock_outline,
                size: 16,
                color: AppTheme.textSecondary,
              ),
              onTap: _showSecurityPinDialog,
            ),

            const Divider(color: Color(0xFF2C2C35), height: 16),

            // GitHub Update Area
            _buildUpdateSectionTile(),
          ],
        ),
      ),
    );
  }

  Widget _buildUpdateBanner() {
    final latest = _updateService.latestVersion ?? '';
    return Card(
      color: AppTheme.primaryBlue.withValues(alpha: 0.14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: AppTheme.primaryBlue.withValues(alpha: 0.5)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            const Icon(Icons.system_update, color: AppTheme.accentBlue, size: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    "Atualização disponível ($latest)",
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  if (_updateService.releaseNotes != null)
                    Text(
                      _updateService.releaseNotes!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: _showUpdateDetailsDialog,
              child: const Text(
                "Atualizar",
                style: TextStyle(
                  color: AppTheme.accentBlue,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUpdateSectionTile() {
    String subtitle;
    if (_updateService.isChecking) {
      subtitle = "Verificando atualizações no GitHub...";
    } else if (_updateService.hasUpdate) {
      subtitle =
          "Nova versão ${_updateService.latestVersion} disponível (atual: ${_updateService.currentVersion})";
    } else if (_updateService.errorMessage != null) {
      subtitle = _updateService.errorMessage!;
    } else if (_updateService.latestVersion != null) {
      subtitle = "App atualizado (${_updateService.currentVersion})";
    } else {
      subtitle = "Versão atual: ${_updateService.currentVersion}";
    }

    return ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      title: const Text(
        "Atualização do App (GitHub)",
        style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
      ),
      subtitle: Text(
        subtitle,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11,
          color: _updateService.hasUpdate
              ? AppTheme.accentBlue
              : AppTheme.textSecondary,
        ),
      ),
      trailing: _updateService.isChecking
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(
              _updateService.hasUpdate ? Icons.download : Icons.refresh,
              size: 18,
              color: _updateService.hasUpdate
                  ? AppTheme.accentBlue
                  : AppTheme.textSecondary,
            ),
      onTap: _updateService.isChecking
          ? null
          : () {
              if (_updateService.hasUpdate) {
                _showUpdateDetailsDialog();
              } else {
                _updateService.checkForUpdates();
              }
            },
    );
  }

  void _showUpdateDetailsDialog() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text("Atualização ${_updateService.latestVersion ?? ''}"),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                "Versão instalada: ${_updateService.currentVersion}",
                style: const TextStyle(
                  fontSize: 12,
                  color: AppTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                _updateService.releaseNotes ??
                    "Uma nova versão está disponível no GitHub.",
                style: const TextStyle(fontSize: 13),
              ),
            ],
          ),
        ),
        actionsAlignment: MainAxisAlignment.end,
        actionsOverflowButtonSpacing: 8,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text(
              "Fechar",
              style: TextStyle(color: AppTheme.textSecondary),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              minimumSize: const Size(0, 42),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              textStyle: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.bold,
              ),
            ),
            onPressed: () {
              Navigator.pop(context);
              _updateService.openUpdateDownload();
            },
            child: const Text("Baixar no GitHub"),
          ),
        ],
      ),
    );
  }

  void _showSecurityPinDialog() {
    final controller = TextEditingController(text: _btService.securityPin);
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Chave de Segurança (PIN)"),
        content: TextField(
          controller: controller,
          obscureText: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            hintText: "PIN do ESP32",
            focusedBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: AppTheme.primaryBlue),
            ),
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
            child: const Text(
              "Cancelar",
              style: TextStyle(color: AppTheme.textSecondary),
            ),
            onPressed: () => Navigator.pop(context),
          ),
          ElevatedButton(
            child: const Text("Salvar"),
            onPressed: () {
              final newPin = controller.text.trim();
              if (newPin.isNotEmpty) {
                _btService.setSecurityPin(newPin);
                _addLog(
                  "Chave de segurança atualizada",
                  _getDeviceName(),
                );
              }
              Navigator.pop(context);
            },
          ),
        ],
      ),
    );
  }
}
