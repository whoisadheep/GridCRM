import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'settings.dart';
import '../ui/widgets/app_update_dialog.dart';

class AppUpdateInfo {
  final String currentVersion;
  final String latestVersion;
  final String minRequiredVersion;
  final String updateUrl;
  final String releaseNotes;
  final bool forceUpdate;
  final bool hasUpdate;

  AppUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.minRequiredVersion,
    required this.updateUrl,
    required this.releaseNotes,
    required this.forceUpdate,
    required this.hasUpdate,
  });

  factory AppUpdateInfo.fromJson(Map<String, dynamic> json, String currentVer) {
    final latest = json['latest_version'] as String? ?? '1.0.0';
    final minReq = json['min_required_version'] as String? ?? '1.0.0';
    final force = json['force_update'] as bool? ?? false;
    final url = json['update_url'] as String? ?? 'https://github.com/whoisadheep/GridCRM/releases';
    final notes = json['release_notes'] as String? ?? 'A new version of GridCRM is available.';

    final hasUpdate = _isVersionHigher(currentVer, latest);

    return AppUpdateInfo(
      currentVersion: currentVer,
      latestVersion: latest,
      minRequiredVersion: minReq,
      updateUrl: url,
      releaseNotes: notes,
      forceUpdate: force,
      hasUpdate: hasUpdate,
    );
  }

  static bool _isVersionHigher(String current, String latest) {
    try {
      final cleanCurrent = current.split('+')[0].trim();
      final cleanLatest = latest.split('+')[0].trim();

      final cParts = cleanCurrent.split('.').map((e) => int.tryParse(e.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0).toList();
      final lParts = cleanLatest.split('.').map((e) => int.tryParse(e.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0).toList();

      for (int i = 0; i < lParts.length; i++) {
        final c = i < cParts.length ? cParts[i] : 0;
        final l = lParts[i];
        if (l > c) return true;
        if (l < c) return false;
      }
    } catch (_) {}
    return false;
  }
}

class AppUpdateService {
  Future<void> ignoreVersion(String version) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('ignored_update_version', version);
  }

  Future<String?> getIgnoredVersion() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('ignored_update_version');
  }

  Future<AppUpdateInfo?> checkUpdate() async {
    try {
      String currentVer = "1.0.4";
      try {
        final packageInfo = await PackageInfo.fromPlatform();
        if (packageInfo.version.isNotEmpty) {
          currentVer = packageInfo.version;
        }
      } catch (e) {
        debugPrint("Error fetching PackageInfo: $e");
      }

      try {
        final githubResponse = await http.get(
          Uri.parse('https://api.github.com/repos/whoisadheep/GridCRM/releases/latest'),
          headers: {'User-Agent': 'GridCRM-AutoUpdater'},
        ).timeout(const Duration(seconds: 5));

        if (githubResponse.statusCode == 200) {
          final data = jsonDecode(githubResponse.body) as Map<String, dynamic>;
          
          String latestVersion = data['tag_name'] as String? ?? '1.0.0';
          if (latestVersion.startsWith('v')) {
            latestVersion = latestVersion.substring(1);
          }
          
          final releaseNotes = data['body'] as String? ?? 'A new version of GridCRM is available.';
          
          String updateUrl = 'https://github.com/whoisadheep/GridCRM/releases';
          final assets = data['assets'] as List<dynamic>? ?? [];
          for (var asset in assets) {
            final downloadUrl = asset['browser_download_url'] as String?;
            if (downloadUrl != null && downloadUrl.endsWith('.apk')) {
              updateUrl = downloadUrl;
              break;
            }
          }

          final hasUpdate = AppUpdateInfo._isVersionHigher(currentVer, latestVersion);
          
          return AppUpdateInfo(
            currentVersion: currentVer,
            latestVersion: latestVersion,
            minRequiredVersion: '1.0.0',
            updateUrl: updateUrl,
            releaseNotes: releaseNotes,
            forceUpdate: false,
            hasUpdate: hasUpdate,
          );
        }
      } catch (e) {
        debugPrint("Error fetching from GitHub API: $e. Falling back to Firebase...");
      }

      // Fallback to Firebase Hosting
      final response = await http.get(
        Uri.parse('https://grid-a4798.web.app/version.json'),
      ).timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return AppUpdateInfo.fromJson(data, currentVer);
      }
    } catch (e) {
      debugPrint("Error checking app update: $e");
    }
    return null;
  }

  Future<void> checkAndShowUpdateModal(BuildContext context, {bool showToastIfLatest = false, bool isManualCheck = false}) async {
    final info = await checkUpdate();
    if (!context.mounted) return;

    if (info != null && info.hasUpdate) {
      if (!isManualCheck && !info.forceUpdate) {
        final ignoredVer = await getIgnoredVersion();
        if (ignoredVer == info.latestVersion) {
          // User already skipped/dismissed this version. Suppress popup!
          return;
        }
      }

      showDialog(
        context: context,
        barrierDismissible: !info.forceUpdate,
        builder: (ctx) => AppUpdateDialog(updateInfo: info),
      );
    } else if ((showToastIfLatest || isManualCheck) && info != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text("🚀 You are on the latest version of GridCRM! (v${info.currentVersion})"),
          backgroundColor: Colors.green,
        ),
      );
    }
  }

  static Future<void> launchUpdateUrl(String url) async {
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }
}

final appUpdateServiceProvider = Provider<AppUpdateService>((ref) => AppUpdateService());
