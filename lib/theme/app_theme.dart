import 'package:flutter/material.dart';

class AppTheme {
  // Brand Colors
  static const Color obsidianBg = Color(0xFF0A0A0C);
  static const Color cardBg = Color(0xFF16161C);
  static const Color cardBgElevated = Color(0xFF22222B);
  
  // Premium Blue Accents
  static const Color primaryBlue = Color(0xFF2979FF); // Electric Blue
  static const Color accentBlue = Color(0xFF00D5FF); // Light Blue / Cyan accent
  static const Color accentPurple = Color(0xFF7C4DFF);
  
  // Connection / Action States
  static const Color stateDisconnected = Color(0xFF8E8E93); // Gray
  static const Color stateConnecting = Color(0xFFFF9F0A); // Amber
  static const Color stateConnected = Color(0xFF2979FF); // Blue
  static const Color stateSuccess = Color(0xFF30D158); // Green (OK signal)
  
  // Neutral Text
  static const Color textPrimary = Color(0xFFF2F2F7);
  static const Color textSecondary = Color(0xFF8E8E93);
  static const Color textTertiary = Color(0xFF48484A);

  static ThemeData get darkTheme {
    return ThemeData(
      brightness: Brightness.dark,
      primaryColor: primaryBlue,
      scaffoldBackgroundColor: obsidianBg,
      cardColor: cardBg,
      
      // Color Scheme
      colorScheme: const ColorScheme.dark(
        primary: primaryBlue,
        secondary: accentBlue,
        surface: cardBg,
        error: stateDisconnected,
        onPrimary: obsidianBg,
        onSecondary: obsidianBg,
        onSurface: textPrimary,
      ),

      // AppBar Theme
      appBarTheme: const AppBarTheme(
        backgroundColor: obsidianBg,
        elevation: 0,
        centerTitle: true,
        titleTextStyle: TextStyle(
          color: textPrimary,
          fontSize: 20,
          fontWeight: FontWeight.bold,
          letterSpacing: 0.5,
        ),
        iconTheme: IconThemeData(color: primaryBlue),
      ),

      // Text Theme
      textTheme: const TextTheme(
        displayLarge: TextStyle(fontSize: 32, fontWeight: FontWeight.bold, color: textPrimary),
        headlineMedium: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: textPrimary),
        titleLarge: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: textPrimary),
        bodyLarge: TextStyle(fontSize: 16, color: textPrimary, height: 1.4),
        bodyMedium: TextStyle(fontSize: 14, color: textSecondary, height: 1.4),
      ),

      // Card Design
      cardTheme: CardThemeData(
        color: cardBg,
        elevation: 4,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFF2C2C35), width: 1),
        ),
      ),

      // Button Themes
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: elevatedButtonStyleFromButton(),
      ),
      
      useMaterial3: true,
    );
  }

  // Helper for generating premium button styles with high hit-targets
  static ButtonStyle elevatedButtonStyleFromButton({
    Color bg = primaryBlue,
    Color fg = textPrimary,
    double minHeight = 56,
  }) {
    return ElevatedButton.styleFrom(
      foregroundColor: fg,
      backgroundColor: bg,
      minimumSize: Size(88, minHeight),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
      ),
      elevation: 8,
      shadowColor: bg.withValues(alpha: 0.4),
      textStyle: const TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.bold,
        letterSpacing: 1.0,
      ),
    );
  }
}
