import 'package:flutter/material.dart';
import '../pages/home.dart';
import '../services/auth_service.dart';
import '../widgets/input.dart';

class Connexion extends StatefulWidget {
  const Connexion({super.key});

  @override
  State<Connexion> createState() => _ConnexionState();
}

class _ConnexionState extends State<Connexion> {
  final TextEditingController usernameController = TextEditingController();
  final TextEditingController passwordController = TextEditingController();
  final _formKey = GlobalKey<FormState>();

  @override
  void dispose() {
    usernameController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          child: Container(
            margin: const EdgeInsets.all(30),
            padding: const EdgeInsets.only(top: 30),
            child: Column(
              children: [
                const Text(
                  "Connexion",
                  style: TextStyle(fontSize: 30, fontWeight: FontWeight.bold),
                ),
                const Text('Bienvenue (Mode Développement)'),
                const SizedBox(height: 25),
                Form(
                  key: _formKey,
                  child: Column(
                    children: [
                      Input(
                        label: "Username",
                        hint: "Tapez n'importe quoi",
                        controller: usernameController,
                      ),
                      Input(
                        label: "Password",
                        hint: "Tapez n'importe quoi",
                        controller: passwordController,
                        obscureText: true,
                      ),
                      const SizedBox(height: 20),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: () async {
                            // On appelle le service qui renvoie true immédiatement
                            final authService = AuthService();
                            final success = await authService.login(
                                usernameController.text,
                                passwordController.text);

                            if (!mounted) return;

                            if (success) {
                              Navigator.pushReplacement(
                                context,
                                MaterialPageRoute(builder: (_) => const Home()),
                              );
                            }
                          },
                          child: const Text("Se connecter"),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}