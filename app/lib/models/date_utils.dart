import 'package:cloud_firestore/cloud_firestore.dart';

String? parseFirestoreDate(dynamic dateStr) {
  if (dateStr == null) return null;
  if (dateStr is Timestamp) return dateStr.toDate().toIso8601String();
  return dateStr.toString();
}
