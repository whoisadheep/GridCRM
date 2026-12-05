import 'customer.dart';
import 'call_update.dart';
import 'date_utils.dart';

class Call {
  final String? id;
  final String? customerId;
  final String callType;
  final String problemDescription;
  final String priority;
  final String? technicianAssigned;
  final String status;
  final String? rawInput;
  final String? createdAt;
  final String? updatedAt;
  final Customer? customer;
  final List<CallUpdate>? updates;
  final int takenItemsPendingCount;

  Call({
    this.id,
    this.customerId,
    required this.callType,
    required this.problemDescription,
    required this.priority,
    this.technicianAssigned,
    required this.status,
    this.rawInput,
    this.createdAt,
    this.updatedAt,
    this.customer,
    this.updates,
    this.takenItemsPendingCount = 0,
  });

  factory Call.fromJson(Map<String, dynamic> json, {String? docId}) {
    final updatesList = json['updates'] != null
        ? (json['updates'] as List)
            .whereType<Map<String, dynamic>>()
            .map((i) => CallUpdate.fromJson(i))
            .toList()
        : null;
    updatesList?.sort((a, b) => (b.timestamp ?? '').compareTo(a.timestamp ?? ''));

    return Call(
      id: docId ?? json['id']?.toString(),
      customerId: json['customer_id']?.toString(),
      callType: json['call_type'] ?? 'Other',
      problemDescription: json['problem_description'] ?? '',
      priority: json['priority'] ?? 'Medium',
      technicianAssigned: json['technician_assigned'],
      status: json['status'] ?? 'Pending',
      rawInput: json['raw_input'],
      createdAt: parseFirestoreDate(json['created_at']),
      updatedAt: parseFirestoreDate(json['updated_at']),
      customer: json['customer'] is Map<String, dynamic>
          ? Customer.fromJson(json['customer'] as Map<String, dynamic>)
          : null,
      updates: updatesList,
      takenItemsPendingCount: (json['taken_items_pending_count'] is int)
          ? json['taken_items_pending_count'] as int
          : int.tryParse(json['taken_items_pending_count']?.toString() ?? '0') ?? 0,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'customer_id': customerId,
      'call_type': callType,
      'problem_description': problemDescription,
      'priority': priority,
      'technician_assigned': technicianAssigned,
      'status': status,
      'raw_input': rawInput,
      'created_at': createdAt,
      'updated_at': updatedAt,
      'customer': customer?.toJson(),
      'updates': updates?.map((u) => u.toJson()).toList(),
      'taken_items_pending_count': takenItemsPendingCount,
    };
  }
}
