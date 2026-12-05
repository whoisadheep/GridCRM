import 'dart:convert';
import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'settings.dart';

final imageUploadServiceProvider = Provider((ref) => ImageUploadService(ref));

class CallImage {
  final String id;
  final String base64Data;
  final String uploadedBy;
  final DateTime uploadedAt;
  final String ownerId;

  CallImage({
    required this.id,
    required this.base64Data,
    required this.uploadedBy,
    required this.uploadedAt,
    required this.ownerId,
  });

  factory CallImage.fromDocument(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>;
    return CallImage(
      id: doc.id,
      base64Data: data['image_data'] ?? '',
      uploadedBy: data['uploaded_by'] ?? 'Unknown',
      uploadedAt: (data['uploaded_at'] as Timestamp?)?.toDate() ?? DateTime.now(),
      ownerId: data['ownerId'] ?? '',
    );
  }
}

class ImageUploadService {
  final Ref _ref;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  ImageUploadService(this._ref);

  Stream<List<CallImage>> streamCallImages(String callId) async* {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      yield [];
      return;
    }
    final ownerId = await _ref.read(settingsProvider).getOwnerId() ?? user.uid;

    yield* _firestore
        .collection('calls')
        .doc(callId)
        .collection('images')
        .where('ownerId', isEqualTo: ownerId)
        .snapshots()
        .map((snapshot) {
          final images = snapshot.docs.map((doc) => CallImage.fromDocument(doc)).toList();
          images.sort((a, b) => b.uploadedAt.compareTo(a.uploadedAt));
          return images;
        });
  }

  Future<void> uploadImage(String callId, XFile file) async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;

      // Read file and encode to base64
      final bytes = await File(file.path).readAsBytes();
      final base64String = base64Encode(bytes);

      // Get user display name and ownerId from settings
      final settings = _ref.read(settingsProvider);
      final username = await settings.getUsername() ?? 'Unknown';
      final ownerId = await settings.getOwnerId() ?? user.uid;

      // Save directly to Firestore subcollection
      await _firestore.collection('calls').doc(callId).collection('images').add({
        'image_data': base64String,
        'uploaded_by': username,
        'uploaded_at': FieldValue.serverTimestamp(),
        'ownerId': ownerId,
      });
    } catch (e) {
      print('Failed to upload image: $e');
      rethrow;
    }
  }

  Future<void> deleteImage(String callId, CallImage image) async {
    try {
      await _firestore
          .collection('calls')
          .doc(callId)
          .collection('images')
          .doc(image.id)
          .delete();
    } catch (e) {
      print('Failed to delete image: $e');
      rethrow;
    }
  }
}
