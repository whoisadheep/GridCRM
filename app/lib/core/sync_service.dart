import 'dart:async';
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import 'settings.dart';
import '../models/call.dart';

final syncServiceProvider = Provider((ref) => SyncService(ref));

final authStateProvider = StreamProvider<User?>((ref) {
  return FirebaseAuth.instance.authStateChanges();
});

final callsStreamProvider = StreamProvider.autoDispose<List<Call>>((ref) {
  ref.watch(authStateProvider);
  final syncService = ref.watch(syncServiceProvider);
  return syncService.streamCalls();
});

final callsProvider = Provider.autoDispose<List<Call>>((ref) {
  final asyncValue = ref.watch(callsStreamProvider);
  return asyncValue.value ?? [];
});

final techniciansProvider = StreamProvider.autoDispose<List<Map<String, dynamic>>>((ref) {
  ref.watch(authStateProvider);
  final syncService = ref.watch(syncServiceProvider);
  return syncService.streamTechnicians();
});

final userProfileStreamProvider = StreamProvider.autoDispose<Map<String, dynamic>?>((ref) {
  ref.watch(authStateProvider);
  final syncService = ref.watch(syncServiceProvider);
  return syncService.streamUserProfile();
});

class SyncService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final Ref ref;

  SyncService(this.ref);

  SettingsService get _settings => ref.read(settingsProvider);

  Future<String?> _getOwnerId() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return null;
    return await _settings.getOwnerId() ?? user.uid;
  }

  Future<Map<String, String>> _authHeaders() async {
    final headers = <String, String>{'Content-Type': 'application/json'};
    final token = await FirebaseAuth.instance.currentUser?.getIdToken();
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    return headers;
  }

  Future<void> enablePushNotifications() async {
    final role = await _settings.getRole();
    if (role != 'technician') return;

    final techName = await _settings.getAssignedTechnician();
    if (techName == null || techName.isEmpty) return;

    final ownerId = await _getOwnerId();
    if (ownerId == null) return;

    final messaging = FirebaseMessaging.instance;
    final settings = await messaging.requestPermission();

    if (settings.authorizationStatus == AuthorizationStatus.authorized) {
      final token = await messaging.getToken();
      if (token != null) {
        final snapshot = await _firestore
            .collection('technicians')
            .where('ownerId', isEqualTo: ownerId)
            .where('name', isEqualTo: techName)
            .get();
        if (snapshot.docs.isNotEmpty) {
          await snapshot.docs.first.reference.update({'fcm_token': token});
        }
      }
    }
  }

  Future<void> disablePushNotifications() async {
    final role = await _settings.getRole();
    if (role != 'technician') return;

    final techName = await _settings.getAssignedTechnician();
    if (techName == null || techName.isEmpty) return;

    final ownerId = await _getOwnerId();
    if (ownerId == null) return;

    final snapshot = await _firestore
        .collection('technicians')
        .where('ownerId', isEqualTo: ownerId)
        .where('name', isEqualTo: techName)
        .get();
    if (snapshot.docs.isNotEmpty) {
      await snapshot.docs.first.reference.update({'fcm_token': FieldValue.delete()});
    }
    await FirebaseMessaging.instance.deleteToken();
  }

  Stream<List<Call>> streamCalls() async* {
    final ownerId = await _getOwnerId();
    if (ownerId == null) {
      yield <Call>[];
      return;
    }

    final role = await _settings.getRole();
    Query query = _firestore
        .collection('calls')
        .where('ownerId', isEqualTo: ownerId)
        .orderBy('created_at', descending: true)
        .limit(200);

    if (role == 'technician') {
      final techName = await _settings.getAssignedTechnician();
      if (techName != null && techName.trim().isNotEmpty) {
        query = _firestore
            .collection('calls')
            .where('ownerId', isEqualTo: ownerId)
            .where('technician_assigned', isEqualTo: techName.trim())
            .orderBy('created_at', descending: true)
            .limit(200);
      }
    }

    yield* query.snapshots().map((snapshot) {
      return snapshot.docs.map((doc) {
        return Call.fromJson(doc.data() as Map<String, dynamic>, docId: doc.id);
      }).toList();
    }).transform(
      StreamTransformer.fromHandlers(
        handleError: (error, stackTrace, sink) {
          debugPrint('Calls stream error: $error');
          sink.add(<Call>[]);
        },
      ),
    );
  }

  Stream<List<Map<String, dynamic>>> streamTechnicians() async* {
    final ownerId = await _getOwnerId();
    if (ownerId == null) {
      yield <Map<String, dynamic>>[];
      return;
    }

    yield* _firestore
        .collection('technicians')
        .where('ownerId', isEqualTo: ownerId)
        .orderBy('name')
        .snapshots()
        .map((snapshot) {
      return snapshot.docs.map((doc) {
        final data = doc.data();
        data['id'] = doc.id;
        return data;
      }).toList();
    }).transform(
      StreamTransformer.fromHandlers(
        handleError: (error, stackTrace, sink) {
          debugPrint('Technicians stream error: $error');
          sink.add(<Map<String, dynamic>>[]);
        },
      ),
    );
  }

  Stream<Map<String, dynamic>?> streamUserProfile() async* {
    final ownerId = await _getOwnerId();
    if (ownerId == null) {
      yield null;
      return;
    }

    final role = await _settings.getRole();
    final username = await _settings.getUsername() ?? ownerId;

    Query<Map<String, dynamic>> query;
    if (role == 'admin') {
      query = _firestore.collection('admins').where('username', isEqualTo: username);
    } else {
      query = _firestore
          .collection('technicians')
          .where('ownerId', isEqualTo: ownerId)
          .where('name', isEqualTo: username);
    }

    yield* query.snapshots().asyncMap((snapshot) async {
      if (snapshot.docs.isEmpty) return null;
      final data = snapshot.docs.first.data();

      final isSub = data['is_subscribed'] == true;
      await _settings.setProSubscribed(isSub);

      final rawCreated = data['created_at'];
      if (rawCreated is Timestamp) {
        await _settings.setTrialStartDate(rawCreated.toDate());
      } else if (rawCreated != null) {
        final dt = DateTime.tryParse(rawCreated.toString());
        if (dt != null) {
          await _settings.setTrialStartDate(dt);
        }
      }
      await ref.read(trialStatusProvider.notifier).refresh();
      return data;
    }).transform(
      StreamTransformer.fromHandlers(
        handleError: (error, stackTrace, sink) {
          debugPrint('User profile stream error: $error');
          sink.add(null);
        },
      ),
    );
  }

  Future<bool> addTechnician(
    String name,
    String pin, {
    String phone = '',
    String email = '',
    String specialty = '',
  }) async {
    try {
      final ownerId = await _getOwnerId();
      if (ownerId == null) return false;
      final existing = await _firestore
          .collection('technicians')
          .where('ownerId', isEqualTo: ownerId)
          .where('name', isEqualTo: name)
          .get();
      if (existing.docs.isNotEmpty) return false;

      await _firestore.collection('technicians').add({
        'ownerId': ownerId,
        'name': name,
        'pin': pin,
        'phone': phone,
        'email': email,
        'specialty': specialty,
        'created_at': FieldValue.serverTimestamp(),
      });
      return true;
    } catch (e) {
      debugPrint('Add technician error: $e');
      rethrow;
    }
  }

  Future<bool> updateTechnician(
    String id,
    String name,
    String pin, {
    String phone = '',
    String email = '',
    String specialty = '',
  }) async {
    try {
      final ownerId = await _getOwnerId();
      if (ownerId == null) return false;
      final existing = await _firestore
          .collection('technicians')
          .where('ownerId', isEqualTo: ownerId)
          .where('name', isEqualTo: name)
          .get();
      if (existing.docs.isNotEmpty && existing.docs.first.id != id) {
        return false;
      }

      await _firestore.collection('technicians').doc(id).update({
        'name': name,
        'pin': pin,
        'phone': phone,
        'email': email,
        'specialty': specialty,
      });
      return true;
    } catch (e) {
      debugPrint('Update technician error: $e');
      return false;
    }
  }

  Future<bool> deleteTechnician(String id) async {
    try {
      await _firestore.collection('technicians').doc(id).delete();
      return true;
    } catch (e) {
      debugPrint('Delete technician error: $e');
      return false;
    }
  }

  Stream<Call?> streamCallDetail(String callId) {
    return _firestore.collection('calls').doc(callId).snapshots().map((doc) {
      if (!doc.exists) return null;
      return Call.fromJson(doc.data() as Map<String, dynamic>, docId: doc.id);
    });
  }

  Future<Call?> createCall(Map<String, dynamic> payload) async {
    try {
      final ownerId = await _getOwnerId();
      if (ownerId == null) return null;

      final data = {
        'ownerId': ownerId,
        'call_type': payload['call_type'] ?? 'Other',
        'problem_description': payload['problem_description'] ?? '',
        'priority': payload['priority'] ?? 'Medium',
        'status': 'Pending',
        'created_at': FieldValue.serverTimestamp(),
        'updated_at': FieldValue.serverTimestamp(),
        'customer': {
          'name': payload['customer_name'] ?? 'Unknown',
          'phone': payload['phone_number'] ?? '',
        },
        'technician_assigned': payload['technician_assigned'],
        'updates': [
          {
            'note': 'Call created.',
            'status_change': 'Pending',
            'timestamp': Timestamp.now(),
          }
        ]
      };

      final docRef = await _firestore.collection('calls').add(data);

      await _notifyIfRequired(
        data['priority'] as String?,
        data['technician_assigned'] as String?,
        data['problem_description'] as String?,
      );

      final docSnap = await docRef.get();
      return Call.fromJson(docSnap.data() as Map<String, dynamic>, docId: docSnap.id);
    } catch (e) {
      debugPrint('Create call error: $e');
      rethrow;
    }
  }

  Future<Call?> updateCall(String callId, Map<String, dynamic> payload) async {
    try {
      final docRef = _firestore.collection('calls').doc(callId);
      final newUpdate = {
        'note': payload['note'] ?? 'Updated',
        'status_change': payload['status'],
        'timestamp': Timestamp.now(),
      };

      final updateData = <String, dynamic>{
        'updated_at': FieldValue.serverTimestamp(),
        'updates': FieldValue.arrayUnion([newUpdate]),
      };

      if (payload['status'] != null) updateData['status'] = payload['status'];
      if (payload['priority'] != null) updateData['priority'] = payload['priority'];
      if (payload['technician_assigned'] != null) updateData['technician_assigned'] = payload['technician_assigned'];
      if (payload['call_type'] != null) updateData['call_type'] = payload['call_type'];
      if (payload['problem_description'] != null) updateData['problem_description'] = payload['problem_description'];
      if (payload['customer_name'] != null) updateData['customer.name'] = payload['customer_name'];
      if (payload['phone_number'] != null) updateData['customer.phone'] = payload['phone_number'];

      await docRef.update(updateData);

      if (payload['priority'] == 'High' && payload['technician_assigned'] != null) {
        await _notifyIfRequired('High', payload['technician_assigned'], payload['note']);
      }

      final docSnap = await docRef.get();
      if (!docSnap.exists) return null;
      return Call.fromJson(docSnap.data() as Map<String, dynamic>, docId: docSnap.id);
    } catch (e) {
      debugPrint('Update call error: $e');
      return null;
    }
  }

  Future<void> deleteCall(String callId) async {
    try {
      final callRef = _firestore.collection('calls').doc(callId);
      for (final sub in ['images', 'taken_items']) {
        final subDocs = await callRef.collection(sub).get();
        for (final doc in subDocs.docs) {
          await doc.reference.delete();
        }
      }
      await callRef.delete();
    } catch (e) {
      debugPrint('Delete call error: $e');
    }
  }

  Future<Map<String, dynamic>> extractCallInfo(String rawText) async {
    try {
      final baseUrl = await _settings.getBaseUrl();
      final headers = await _authHeaders();
      final response = await http
          .post(
            Uri.parse('$baseUrl/calls/extract'),
            headers: headers,
            body: jsonEncode({'raw_text': rawText}),
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode == 200) {
        return jsonDecode(response.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('Extract info error: $e');
    }
    return {};
  }

  Future<void> _notifyIfRequired(String? priority, String? techName, String? problemDesc) async {
    if (priority == 'High' && techName != null && techName.isNotEmpty) {
      try {
        final baseUrl = await _settings.getBaseUrl();
        final headers = await _authHeaders();
        await http
            .post(
              Uri.parse('$baseUrl/notify'),
              headers: headers,
              body: jsonEncode({
                'technician_assigned': techName,
                'title': 'New High Priority Call',
                'body': problemDesc ?? 'Urgent call assigned.',
              }),
            )
            .timeout(const Duration(seconds: 15));
      } catch (e) {
        debugPrint('Notify error: $e');
      }
    }
  }
}
