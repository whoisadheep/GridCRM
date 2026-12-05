import 'date_utils.dart';

class CallUpdate {
  final String? id;
  final String? callId;
  final String note;
  final String? statusChange;
  final String? timestamp;

  CallUpdate({
    this.id,
    this.callId,
    required this.note,
    this.statusChange,
    this.timestamp,
  });

  factory CallUpdate.fromJson(Map<String, dynamic> json, {String? docId}) {
    return CallUpdate(
      id: docId ?? json['id']?.toString(),
      callId: json['call_id']?.toString(),
      note: json['note']?.toString() ?? '',
      statusChange: json['status_change']?.toString(),
      timestamp: parseFirestoreDate(json['timestamp']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'call_id': callId,
      'note': note,
      'status_change': statusChange,
      'timestamp': timestamp,
    };
  }
}
