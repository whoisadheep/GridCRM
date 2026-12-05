import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:clay_containers/clay_containers.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import '../../core/settings.dart';
import '../../core/sync_service.dart';
import 'call_list_screen.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  bool _isAdmin = true;
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _nameController = TextEditingController();
  final _pinController = TextEditingController();
  bool _isLoading = false;
  bool _isSignUp = false;

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    _nameController.dispose();
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _authenticate() async {
    setState(() => _isLoading = true);
    try {
      final settings = ref.read(settingsProvider);
      final baseUrl = await settings.getBaseUrl();
      
      final Map<String, dynamic> body = {
        'role': _isAdmin ? 'admin' : 'technician',
      };
      
      if (_isAdmin) {
        body['username'] = _usernameController.text;
        body['password'] = _passwordController.text;
      } else {
        body['name'] = _nameController.text;
        body['pin'] = _pinController.text;
      }

      final endpoint = _isSignUp ? '/register' : '/login';
      final response = await http
          .post(
            Uri.parse('$baseUrl$endpoint'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 20));

      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body);
        
        if (_isSignUp) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Account created! Please log in.')),
            );
            setState(() => _isSignUp = false);
          }
          return;
        }

        if (data['custom_token'] != null) {
          await FirebaseAuth.instance.signOut();
          await FirebaseAuth.instance.signInWithCustomToken(data['custom_token']);
        }

        await settings.setLoggedIn(true);
        await settings.setRole(data['role']);
        await settings.setOwnerId(data['owner_id']?.toString());
        ref.read(roleProvider.notifier).state = data['role'];
        
        final uname = data['username'] ?? data['technician_name'] ?? _usernameController.text;
        if (uname.isNotEmpty) {
          await settings.setUsername(uname);
        }
        if (data['role'] == 'technician') {
          await settings.setAssignedTechnician(data['technician_name']);
        }

        // Sync subscription state & trial date from backend login response
        final isSubscribed = data['is_subscribed'] == true;
        await settings.setProSubscribed(isSubscribed);

        if (data['created_at'] != null) {
          final dt = DateTime.tryParse(data['created_at'].toString());
          if (dt != null) {
            await settings.setTrialStartDate(dt);
          }
        }
        await ref.read(trialStatusProvider.notifier).refresh();

        ref.invalidate(callsStreamProvider);
        ref.invalidate(callsProvider);
        ref.invalidate(techniciansProvider);
        
        if (mounted) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (_) => const CallListScreen()),
          );
        }
      } else {
        final error = jsonDecode(response.body)['error'] ?? 'Login failed';
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error)));
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: ${e.toString()}')));
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _toggleSignUp() {
    setState(() {
      _isSignUp = !_isSignUp;
      if (_isSignUp) {
        _isAdmin = true;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final baseColor = Theme.of(context).scaffoldBackgroundColor;
    
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ClayContainer(
                  color: baseColor,
                  height: 100,
                  width: 100,
                  borderRadius: 50,
                  depth: 20,
                  child: const Icon(Icons.grid_on, size: 50, color: Colors.blueAccent),
                ),
                const SizedBox(height: 32),
                
                if (_isSignUp) ...[
                  const Text(
                    'Start Your Free Trial',
                    style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Create an admin account to get full access free for 3 days.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 14, color: Colors.grey[600]),
                  ),
                ] else ...[
                  const Text(
                    'Grid CRM',
                    style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
                  ),
                ],
                
                const SizedBox(height: 32),
                
                if (!_isSignUp) ...[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      ChoiceChip(
                        label: const Text('Admin'),
                        selected: _isAdmin,
                        onSelected: (val) => setState(() => _isAdmin = true),
                      ),
                      const SizedBox(width: 16),
                      ChoiceChip(
                        label: const Text('Technician'),
                        selected: !_isAdmin,
                        onSelected: (val) => setState(() => _isAdmin = false),
                      ),
                    ],
                  ),
                  const SizedBox(height: 32),
                ],
                
                if (_isAdmin) ...[
                  ClayContainer(
                    color: baseColor,
                    borderRadius: 12,
                    depth: -10,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: TextField(
                        controller: _usernameController,
                        decoration: const InputDecoration(
                          border: InputBorder.none,
                          hintText: 'Username',
                          icon: Icon(Icons.person_outline),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  ClayContainer(
                    color: baseColor,
                    borderRadius: 12,
                    depth: -10,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: TextField(
                        controller: _passwordController,
                        obscureText: true,
                        decoration: const InputDecoration(
                          border: InputBorder.none,
                          hintText: 'Password',
                          icon: Icon(Icons.lock_outline),
                        ),
                      ),
                    ),
                  ),
                ] else ...[
                  ClayContainer(
                    color: baseColor,
                    borderRadius: 12,
                    depth: -10,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: TextField(
                        controller: _nameController,
                        decoration: const InputDecoration(
                          border: InputBorder.none,
                          hintText: 'Technician Name',
                          icon: Icon(Icons.person_outline),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  ClayContainer(
                    color: baseColor,
                    borderRadius: 12,
                    depth: -10,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: TextField(
                        controller: _pinController,
                        obscureText: true,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          border: InputBorder.none,
                          hintText: '4-digit PIN',
                          icon: Icon(Icons.pin_outlined),
                        ),
                      ),
                    ),
                  ),
                ],
                
                const SizedBox(height: 32),
                _isLoading
                    ? const CircularProgressIndicator()
                    : SizedBox(
                        width: double.infinity,
                        height: 50,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _isSignUp ? Colors.green : Colors.blueAccent,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          onPressed: _authenticate,
                          child: Text(
                            _isSignUp ? 'Start 3-Day Free Trial' : 'Login', 
                            style: const TextStyle(fontSize: 18, color: Colors.white, fontWeight: FontWeight.bold)
                          ),
                        ),
                      ),
                const SizedBox(height: 16),
                TextButton(
                  onPressed: _toggleSignUp,
                  child: Text(
                    _isSignUp ? 'Already have an account? Log in' : "Don't have an account? Start Free Trial",
                    style: TextStyle(
                      color: _isSignUp ? Colors.grey[700] : Colors.blueAccent,
                      fontWeight: FontWeight.w600,
                    ),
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
