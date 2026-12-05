import 'dart:convert';
import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../models/taken_item.dart';
import 'settings.dart';
import 'sync_service.dart';

final takenItemsServiceProvider = Provider((ref) => TakenItemsService(ref));

class TakenItemsService {
  final Ref _ref;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  TakenItemsService(this._ref);

  CollectionReference<Map<String, dynamic>> _itemsCollection(String callId) {
    return _firestore.collection('calls').doc(callId).collection('taken_items');
  }

  Stream<List<TakenItem>> streamTakenItems(String callId) async* {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      yield [];
      return;
    }
    final ownerId = await _ref.read(settingsProvider).getOwnerId() ?? user.uid;

    yield* _itemsCollection(callId)
        .where('ownerId', isEqualTo: ownerId)
        .snapshots()
        .map((snapshot) {
      final items = snapshot.docs.map((doc) => TakenItem.fromDocument(doc)).toList();
      items.sort((a, b) {
        if (a.isReturned != b.isReturned) {
          return a.isReturned ? 1 : -1;
        }
        return b.takenAt.compareTo(a.takenAt);
      });
      return items;
    });
  }

  Future<void> _adjustPendingCount(String callId, int delta) async {
    if (delta == 0) return;
    try {
      await _firestore.collection('calls').doc(callId).update({
        'taken_items_pending_count': FieldValue.increment(delta),
      });
    } catch (e) {
      debugPrint('Failed to adjust taken_items_pending_count: $e');
    }
  }

  Future<void> addTakenItem({
    required String callId,
    required String itemName,
    int quantity = 1,
    String notes = '',
    XFile? imageFile,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw Exception('User not authenticated');
    }

    String base64String = '';
    if (imageFile != null) {
      final bytes = await File(imageFile.path).readAsBytes();
      base64String = base64Encode(bytes);
    }

    final settings = _ref.read(settingsProvider);
    final username = await settings.getUsername() ?? 'Unknown';
    final ownerId = await settings.getOwnerId() ?? user.uid;
    final trimmedName = itemName.trim();
    final trimmedNotes = notes.trim();

    await _itemsCollection(callId).add({
      'item_name': trimmedName,
      'quantity': quantity,
      'notes': trimmedNotes,
      'image_data': base64String,
      'status': 'taken',
      'taken_by': username,
      'taken_at': FieldValue.serverTimestamp(),
      'returned_by': null,
      'returned_at': null,
      'ownerId': ownerId,
    });

    await _adjustPendingCount(callId, 1);

    final noteSuffix = trimmedNotes.isNotEmpty ? ' - $trimmedNotes' : '';
    await _ref.read(syncServiceProvider).updateCall(callId, {
      'note': 'Item taken for servicing: ${quantity}x $trimmedName$noteSuffix (by $username)',
    });
  }

  Future<void> toggleReturnStatus(String callId, TakenItem item) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    final settings = _ref.read(settingsProvider);
    final username = await settings.getUsername() ?? 'Unknown';
    final markReturned = !item.isReturned;

    await _itemsCollection(callId).doc(item.id).update({
      'status': markReturned ? 'returned' : 'taken',
      'returned_by': markReturned ? username : null,
      'returned_at': markReturned ? FieldValue.serverTimestamp() : null,
    });

    await _adjustPendingCount(callId, markReturned ? -1 : 1);

    final actionText = markReturned
        ? 'Item returned to customer: ${item.quantity}x ${item.itemName} (by $username)'
        : 'Item marked back as taken for servicing: ${item.quantity}x ${item.itemName} (by $username)';
    await _ref.read(syncServiceProvider).updateCall(callId, {
      'note': actionText,
    });
  }

  Future<void> deleteTakenItem(String callId, TakenItem item) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    final settings = _ref.read(settingsProvider);
    final username = await settings.getUsername() ?? 'Unknown';

    await _itemsCollection(callId).doc(item.id).delete();
    if (!item.isReturned) {
      await _adjustPendingCount(callId, -1);
    }

    await _ref.read(syncServiceProvider).updateCall(callId, {
      'note': 'Removed taken item record: ${item.quantity}x ${item.itemName} (by $username)',
    });
  }
}
