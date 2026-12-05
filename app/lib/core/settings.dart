import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:firebase_auth/firebase_auth.dart';

final settingsProvider = Provider((ref) => SettingsService());
final roleProvider = StateProvider<String>((ref) => '');

class TrialStatus {
  final int daysRemaining;
  final bool isExpired;
  final bool isSubscribed;
  final int totalDays;

  const TrialStatus({
    required this.daysRemaining,
    required this.isExpired,
    required this.isSubscribed,
    this.totalDays = 3,
  });
}

class TrialStatusNotifier extends StateNotifier<TrialStatus> {
  final SettingsService _settings;

  TrialStatusNotifier(this._settings)
      : super(const TrialStatus(daysRemaining: 3, isExpired: false, isSubscribed: false)) {
    refresh();
  }

  Future<void> refresh() async {
    final isSub = await _settings.isProSubscribed();
    final remaining = await _settings.getRemainingTrialDays();
    final expired = await _settings.isTrialExpired();
    state = TrialStatus(
      daysRemaining: remaining,
      isExpired: expired,
      isSubscribed: isSub,
    );
  }

  Future<void> upgradeToPro() async {
    await _settings.setProSubscribed(true);
    await refresh();
  }
}

final trialStatusProvider = StateNotifierProvider<TrialStatusNotifier, TrialStatus>((ref) {
  final settings = ref.watch(settingsProvider);
  return TrialStatusNotifier(settings);
});

class SettingsService {
  static const int totalTrialDays = 3;

  Future<String> getBaseUrl() async {
    return 'https://gridcrm.onrender.com/api';
  }

  Future<bool> isLoggedIn() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('is_logged_in') ?? false;
  }

  Future<void> setLoggedIn(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('is_logged_in', value);
  }

  Future<void> logout() async {
    try {
      await FirebaseAuth.instance.signOut();
    } catch (e) {
      print('Firebase Auth signout error: $e');
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('is_logged_in', false);
    await prefs.remove('role');
    await prefs.remove('username');
    await prefs.remove('owner_id');
    await prefs.remove('assigned_technician_name');
    await prefs.remove('trial_start_date');
    await prefs.remove('is_pro_subscribed');
  }

  Future<String?> getOwnerId() async {
    final prefs = await SharedPreferences.getInstance();
    final ownerId = prefs.getString('owner_id');
    if (ownerId != null && ownerId.isNotEmpty) return ownerId;
    return FirebaseAuth.instance.currentUser?.uid;
  }

  Future<void> setOwnerId(String? ownerId) async {
    final prefs = await SharedPreferences.getInstance();
    if (ownerId == null || ownerId.isEmpty) {
      await prefs.remove('owner_id');
    } else {
      await prefs.setString('owner_id', ownerId);
    }
  }

  Future<String?> getUsername() async {
    final prefs = await SharedPreferences.getInstance();
    final name = prefs.getString('username');
    if (name != null && name.isNotEmpty) return name;
    final role = await getRole();
    if (role == 'technician') return await getAssignedTechnician();
    return FirebaseAuth.instance.currentUser?.uid;
  }

  Future<void> setUsername(String name) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('username', name);
  }

  Future<String> getRole() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('role') ?? '';
  }

  Future<void> setRole(String role) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('role', role);
  }

  Future<String?> getAssignedTechnician() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('assigned_technician_name');
  }

  Future<void> setAssignedTechnician(String? name) async {
    final prefs = await SharedPreferences.getInstance();
    if (name == null || name.isEmpty) {
      await prefs.remove('assigned_technician_name');
    } else {
      await prefs.setString('assigned_technician_name', name);
    }
  }

  Future<bool> getPushNotificationsEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('push_notifications') ?? true; // Default to true
  }

  Future<void> setPushNotificationsEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('push_notifications', enabled);
  }

  Future<DateTime> getTrialStartDate() async {
    final prefs = await SharedPreferences.getInstance();
    final str = prefs.getString('trial_start_date');
    if (str != null) {
      return DateTime.tryParse(str) ?? DateTime.now();
    }
    final now = DateTime.now();
    await prefs.setString('trial_start_date', now.toIso8601String());
    return now;
  }

  Future<void> setTrialStartDate(DateTime date) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('trial_start_date', date.toIso8601String());
  }

  Future<bool> isProSubscribed() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('is_pro_subscribed') ?? false;
  }

  Future<void> setProSubscribed(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('is_pro_subscribed', value);
  }

  Future<int> getRemainingTrialDays() async {
    final isSub = await isProSubscribed();
    if (isSub) return totalTrialDays;
    final startDate = await getTrialStartDate();
    final differenceInHours = DateTime.now().difference(startDate).inHours;
    final daysPassed = (differenceInHours / 24.0).floor();
    final remaining = totalTrialDays - daysPassed;
    if (remaining > totalTrialDays) return totalTrialDays;
    return remaining < 0 ? 0 : remaining;
  }

  Future<bool> isTrialExpired() async {
    final isSub = await isProSubscribed();
    if (isSub) return false;
    final remaining = await getRemainingTrialDays();
    return remaining <= 0;
  }
}

