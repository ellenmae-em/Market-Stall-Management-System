// lib/dashboards/move_out.dart
//
// ASSUMED Firestore fields (change them to match your app):
//   stalls/{stallId}     : status ('Open' when free), vendorUid
//   payments/{id}        : vendorUid, status ('Paid' / 'Unpaid' / 'voided')
//   users/{uid}          : role ('admin' / 'vendor')
// NEW collections:
//   move_out_requests/{stallId_vendorUid}
//   stall_history/{id}

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

final _db = FirebaseFirestore.instance;

void _snack(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(message)));
}

String _date(Timestamp t) {
  final d = t.toDate();
  return '${d.month}/${d.day}/${d.year}';
}

// ---------------- VENDOR SIDE (put inside My Stall page) ----------------

class MoveOutSection extends StatelessWidget {
  const MoveOutSection({
    super.key,
    required this.stallId,
    required this.stallName,
  });

  final String stallId;
  final String stallName;

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser!.uid;
    final ref = _db.collection('move_out_requests').doc('${stallId}_$uid');

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: ref.snapshots(),
      builder: (context, snap) {
        if (snap.hasError) return Text('Error: ${snap.error}');
        if (!snap.hasData) return const LinearProgressIndicator();

        final data = snap.data!.data();
        final status = data?['status'];

        if (status == 'pending') {
          return Card(
            child: ListTile(
              leading: const Icon(Icons.hourglass_top),
              title: const Text('Move-out request pending'),
              subtitle: Text('Move-out date: ${_date(data!['moveOutDate'])}'),
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (status == 'rejected')
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  'Last request rejected: ${data!['adminNote'] ?? ''}',
                  style: const TextStyle(color: Colors.red),
                ),
              ),
            OutlinedButton.icon(
              icon: const Icon(Icons.logout),
              label: const Text('Request Move-out'),
              onPressed: () => showDialog(
                context: context,
                builder: (_) => _MoveOutDialog(
                  ref: ref,
                  stallId: stallId,
                  stallName: stallName,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _MoveOutDialog extends StatefulWidget {
  const _MoveOutDialog({
    required this.ref,
    required this.stallId,
    required this.stallName,
  });

  final DocumentReference<Map<String, dynamic>> ref;
  final String stallId;
  final String stallName;

  @override
  State<_MoveOutDialog> createState() => _MoveOutDialogState();
}

class _MoveOutDialogState extends State<_MoveOutDialog> {
  final _reason = TextEditingController();
  DateTime? _moveOutDate;
  bool _saving = false;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _moveOutDate ?? now,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked != null && mounted) setState(() => _moveOutDate = picked);
  }

  Future<void> _submit() async {
    if (_moveOutDate == null || _reason.text.trim().isEmpty) {
      _snack(context, 'Please choose a date and enter a reason.');
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.ref.set({
        'vendorUid': FirebaseAuth.instance.currentUser!.uid,
        'stallId': widget.stallId,
        'stallName': widget.stallName,
        'reason': _reason.text.trim(),
        'moveOutDate': Timestamp.fromDate(_moveOutDate!),
        'status': 'pending',
        'createdAt': FieldValue.serverTimestamp(),
      });
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _snack(context, 'Failed to submit: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(
        children: [
          Expanded(child: Text('Move out of ${widget.stallName}')),
          IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close_rounded),
            onPressed: _saving ? null : () => Navigator.pop(context),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            OutlinedButton.icon(
              icon: const Icon(Icons.calendar_today),
              label: Text(_moveOutDate == null
                  ? 'Choose move-out date'
                  : _date(Timestamp.fromDate(_moveOutDate!))),
              onPressed: _pickDate,
            ),
            TextField(
              controller: _reason,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Reason'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: const Text('Submit'),
        ),
      ],
    );
  }
}

// ---------------- ADMIN SIDE ----------------

class AdminMoveOutPage extends StatelessWidget {
  const AdminMoveOutPage({super.key});

  // Unpaid payments of this vendor for this stall, split by move-out date:
  // Rent is paid after each month of use (due Jan 5 covers Dec 5 - Jan 5).
  //   owed     = that month started BEFORE the move-out date (pay first)
  //   upcoming = it had not started yet (cancelled on approval)
  Future<
      ({
        List<DocumentReference<Map<String, dynamic>>> owed,
        List<DocumentReference<Map<String, dynamic>>> upcoming,
      })> _unpaidPayments(Map<String, dynamic> request) async {
    final result = await _db
        .collection('payments')
        .where('vendorUid', isEqualTo: request['vendorUid'])
        .get();

    DateTime dateOnly(Timestamp t) {
      final d = t.toDate();
      return DateTime(d.year, d.month, d.day);
    }

    final moveOut = request['moveOutDate'];
    final owed = <DocumentReference<Map<String, dynamic>>>[];
    final upcoming = <DocumentReference<Map<String, dynamic>>>[];

    for (final doc in result.docs) {
      final d = doc.data();
      final status = (d['status'] ?? 'Unpaid').toString().toLowerCase();
      if (status == 'paid' || status == 'voided') continue;
      if ((d['stallId'] ?? '').toString() != request['stallId']) continue;

      final due = d['dueDate'];
      DateTime? periodStart;
      if (due is Timestamp) {
        final end = dateOnly(due);
        periodStart = DateTime(end.year, end.month - 1, end.day);
      }

      if (periodStart != null &&
          moveOut is Timestamp &&
          !periodStart.isBefore(dateOnly(moveOut))) {
        upcoming.add(doc.reference);
      } else {
        owed.add(doc.reference);
      }
    }

    return (owed: owed, upcoming: upcoming);
  }

  Future<void> _approve(
      BuildContext context, QueryDocumentSnapshot<Map<String, dynamic>> req) async {
    try {
      final data = req.data();
      final payments = await _unpaidPayments(data);
      final unpaid = payments.owed.length;
      if (unpaid > 0) {
        if (context.mounted) {
          _snack(context, 'Cannot approve: $unpaid unpaid payment(s).');
        }
        return;
      }

      final stallRef = _db.collection('stalls').doc(data['stallId']);

      await _db.runTransaction((tx) async {
        final request = await tx.get(req.reference);
        final stall = await tx.get(stallRef);
        if (request.data()?['status'] != 'pending') {
          throw Exception('Request was already processed.');
        }
        if (stall.data()?['vendorUid'] != data['vendorUid']) {
          throw Exception('This vendor no longer holds the stall.');
        }

        tx.update(stallRef, {
          'status': 'Open',
          'vendorUid': FieldValue.delete(),
          'vendorName': FieldValue.delete(),
          'pendingVendorUid': FieldValue.delete(),
          'pendingVendorName': FieldValue.delete(),
          'pendingRequestId': FieldValue.delete(),
        });
        // Cancel payments that are not owed because the vendor is leaving.
        for (final payment in payments.upcoming) {
          tx.update(payment, {'status': 'Voided'});
        }
        tx.update(req.reference, {
          'status': 'approved',
          'processedAt': FieldValue.serverTimestamp(),
        });
        tx.set(_db.collection('stall_history').doc(), {
          'stallId': data['stallId'],
          'stallName': data['stallName'],
          'vendorUid': data['vendorUid'],
          'reason': data['reason'],
          'moveOutDate': data['moveOutDate'],
          'approvedAt': FieldValue.serverTimestamp(),
        });
        tx.set(_db.collection('notifications').doc(), {
          'vendorUid': data['vendorUid'],
          'title': 'Move-out approved',
          'message': "Your move-out request has been approved. (${data['stallName']})",
          'read': false,
          'createdAt': FieldValue.serverTimestamp(),
        });
      });

      if (context.mounted) _snack(context, 'Approved. Stall is now available.');
    } catch (e) {
      if (context.mounted) _snack(context, 'Failed: $e');
    }
  }

  Future<void> _reject(BuildContext context,
      QueryDocumentSnapshot<Map<String, dynamic>> req) async {
    var note = '';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Reject request'),
        content: TextField(
          onChanged: (v) => note = v,
          decoration: const InputDecoration(labelText: 'Reason for rejection'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Reject'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final data = req.data();
      final batch = _db.batch();
      batch.update(req.reference, {
        'status': 'rejected',
        'adminNote': note.trim(),
        'processedAt': FieldValue.serverTimestamp(),
      });
      batch.set(_db.collection('notifications').doc(), {
        'vendorUid': data['vendorUid'],
        'title': 'Move-out rejected',
        'message': "Your move-out request has been rejected. (${data['stallName']}) ${note.trim()}",
        'read': false,
        'createdAt': FieldValue.serverTimestamp(),
      });
      await batch.commit();
    } catch (e) {
      if (context.mounted) _snack(context, 'Failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Move-out Requests')),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _db
            .collection('move_out_requests')
            .where('status', isEqualTo: 'pending')
            .snapshots(),
        builder: (context, snap) {
          if (snap.hasError) return Center(child: Text('Error: ${snap.error}'));
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final docs = snap.data!.docs;
          if (docs.isEmpty) {
            return const Center(child: Text('No pending requests.'));
          }
          return ListView.builder(
            padding: const EdgeInsets.all(12),
            itemCount: docs.length,
            itemBuilder: (_, i) {
              final req = docs[i];
              final data = req.data();
              return Card(
                key: ValueKey(req.id),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(data['stallName'] ?? '',
                          style: Theme.of(context).textTheme.titleMedium),
                      Text('Move-out date: ${_date(data['moveOutDate'])}'),
                      Text('Reason: ${data['reason']}'),
                      FutureBuilder<int>(
                        future: _unpaidPayments(data)
                            .then((p) => p.owed.length),
                        builder: (_, s) => Text(s.hasData
                            ? 'Unpaid payments: ${s.data}'
                            : 'Checking payments...'),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: [
                          FilledButton(
                            // use the page context so messages survive list updates
                            onPressed: () => _approve(context, req),
                            child: const Text('Approve'),
                          ),
                          TextButton(
                            onPressed: () => _reject(context, req),
                            child: const Text('Reject'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}