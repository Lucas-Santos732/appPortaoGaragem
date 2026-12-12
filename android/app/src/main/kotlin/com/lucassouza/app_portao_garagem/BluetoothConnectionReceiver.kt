package com.lucassouza.app_portao_garagem

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.bluetooth.BluetoothDevice
import android.os.Build
import android.util.Log

class BluetoothConnectionReceiver : BroadcastReceiver() {
    private val TAG = "BTConnectionReceiver"
    private val CHANNEL_ID = "bluetooth_auto_open_channel"
    private val NOTIFICATION_ID = 1001

    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action
        if (BluetoothDevice.ACTION_ACL_CONNECTED == action) {
            val device: BluetoothDevice? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE, BluetoothDevice::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE)
            }

            val deviceName = try {
                device?.name ?: ""
            } catch (e: SecurityException) {
                Log.w(TAG, "Permissão BLUETOOTH_CONNECT ainda não concedida para ler nome do dispositivo: ${e.message}")
                return
            }
            Log.d(TAG, "Conectado ao dispositivo Bluetooth: $deviceName")

            // Access Flutter's SharedPreferences
            val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val autoOpen = prefs.getBoolean("flutter.auto_open", true)
            val targetDevice = prefs.getString("flutter.target_device_name", "ESP32-Portao") ?: "ESP32-Portao"

            Log.d(TAG, "Configurações: autoOpen=$autoOpen, targetDevice=$targetDevice")

            if (autoOpen && deviceName.contains(targetDevice, ignoreCase = true)) {
                Log.d(TAG, "Dispositivo correspondente detectado! Iniciando ações de abertura...")

                // Action 1: Direct activity launch
                val launchIntent = Intent(context, MainActivity::class.java).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
                }

                try {
                    context.startActivity(launchIntent)
                    Log.d(TAG, "Activity principal iniciada diretamente.")
                } catch (e: Exception) {
                    Log.e(TAG, "Falha ao iniciar atividade diretamente: ${e.message}")
                }

                // Action 2: Show high-priority notification (using standard android.app.Notification)
                showLaunchNotification(context)
            }
        }
    }

    private fun showLaunchNotification(context: Context) {
        val notificationManager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        // Create channel for API 26+
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Abertura Automática de Portão",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Notificações para abrir o aplicativo de portão ao conectar ao carro/ESP32"
            }
            notificationManager.createNotificationChannel(channel)
        }

        // Setup intent to open app
        val launchIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK
        }
        val pendingIntentFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val pendingIntent = PendingIntent.getActivity(context, 0, launchIntent, pendingIntentFlags)

        // Build notification using built-in android.app.Notification.Builder
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }

        val notification = builder
            .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
            .setContentTitle("Portão Inteligente")
            .setContentText("Conectado ao Bluetooth do Portão. Toque para abrir.")
            .setContentIntent(pendingIntent)
            .setAutoCancel(true)
            .build()

        try {
            notificationManager.notify(NOTIFICATION_ID, notification)
        } catch (e: SecurityException) {
            Log.w(TAG, "Sem permissão POST_NOTIFICATIONS para exibir notificação: ${e.message}")
        }
    }
}
