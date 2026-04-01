// import 'dart:io'; // Commenté pour éviter les erreurs de plateforme en dev
// import 'package:http/http.dart' as http; // Désactivé pour le mode hors-ligne
import 'package:shared_preferences/shared_preferences.dart';

class AuthService {
  // L'URL de base est conservée en commentaire pour référence future
  static String get baseUrl {
    return ""; // Neutralisé pour le développement rapide
  }

  Future<bool> login(String username, String password) async {
    try {
      /* // LOGIQUE RÉSEAU DÉSACTIVÉE
      final response = await http.post(
        Uri.parse('$baseUrl/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'username': username.trim(),
          'password': password.trim(),
        }),
      );
      */

      // Simulation de succès immédiat
      print("MODE DEV : Authentification simulée pour $username");

      final prefs = await SharedPreferences.getInstance();
      // On stocke un faux token pour que l'application croit être connectée
      await prefs.setString('token', "mock_token_12345");

      return true; // Accès toujours autorisé
    } catch (e) {
      print("Erreur simulée: $e");
      return true; // Même en cas d'erreur, on laisse passer
    }
  }

  Future<String?> getToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('token');
  }

  Future<void> logout() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('token');
  }
}