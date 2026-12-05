import 'package:cloud_firestore/cloud_firestore.dart';

class TakenItem {
  final String id;
  final String itemName;
  final int quantity;
  final String notes;
  final String imageData;
  final String status; // 'taken' or 'returned'
  final String takenBy;
  final DateTime takenAt;
  final String? returnedBy;
  final DateTime? returnedAt;
  final String ownerId;

  TakenItem({
    required this.id,
    required this.itemName,
    required this.quantity,
    required this.notes,
    required this.imageData,
    required this.status,
    required this.takenBy,
    required this.takenAt,
    this.returnedBy,
    this.returnedAt,
    required this.ownerId,
  });

  bool get isReturned => status == 'returned';

  factory TakenItem.fromDocument(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>;
    return TakenItem(
      id: doc.id,
      itemName: data['item_name'] ?? 'Unnamed Item',
      quantity: (data['quantity'] is int)
          ? data['quantity'] as int
          : int.tryParse(data['quantity']?.toString() ?? '1') ?? 1,
      notes: data['notes'] ?? '',
      imageData: data['image_data'] ?? '',
      status: data['status'] ?? 'taken',
      takenBy: data['taken_by'] ?? 'Unknown',
      takenAt: (data['taken_at'] as Timestamp?)?.toDate() ?? DateTime.now(),
      returnedBy: data['returned_by'],
      returnedAt: (data['returned_at'] as Timestamp?)?.toDate(),
      ownerId: data['ownerId'] ?? '',
    );
  }
}
