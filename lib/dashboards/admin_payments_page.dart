import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';

// ============================================================
// MARKET COLORS
// ============================================================

const Color marketOrange = Color(0xFFE8752A);
const Color marketDark = Color(0xFF263238);
const Color marketCream = Color(0xFFFFF8EF);
const Color marketGreen = Color(0xFF287A5B);
const Color marketRed = Color(0xFFC94F49);

// ============================================================
// AUTOMATIC RENT PAYMENTS
// ============================================================
//
// - Only ONE unpaid payment at a time for each assigned stall.
// - The first payment is due ONE MONTH after the stall is approved
//   (approved Dec 5 -> due Jan 5).
// - When it is paid, next month's payment is created on the same
//   day of the month (Jan 5 -> Feb 5 -> Mar 5).
// Calling this more than once never creates duplicates.

Future<void> ensureStallPayment(String stallId) async {
  final db = FirebaseFirestore.instance;

  final stall = (await db.collection('stalls').doc(stallId).get()).data();
  if (stall == null) return;

  final vendorUid = (stall['vendorUid'] ?? '').toString();
  final amount = (stall['price'] as num?)?.toDouble() ?? 0;
  if (vendorUid.isEmpty || amount <= 0) return; // vendor moved out

  DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  // Set when the admin approves the stall request.
  final startValue = stall['rentStart'];
  final DateTime? rentStart =
      startValue is Timestamp ? dateOnly(startValue.toDate()) : null;

  final snap = await db
      .collection('payments')
      .where('vendorUid', isEqualTo: vendorUid)
      .get();

  // This vendor's payments for this stall since it was assigned.
  final mine = snap.docs.where((doc) {
    final d = doc.data();
    if ((d['stallId'] ?? '').toString() != stallId) return false;
    if ((d['status'] ?? '').toString().toLowerCase() == 'voided') {
      return false;
    }
    final due = d['dueDate'];
    if (rentStart != null && due is Timestamp) {
      return !dateOnly(due.toDate()).isBefore(rentStart);
    }
    return true;
  }).toList();

  // Corrects a first bill that was made due on the approval day itself:
  // it is cancelled here and re-created one month later.
  if (rentStart != null) {
    for (final doc in [...mine]) {
      final d = doc.data();
      final due = d['dueDate'];
      if ((d['status'] ?? '').toString().toLowerCase() == 'unpaid' &&
          d['autoCreatedBy'] != null &&
          (d['autoCreatedFrom'] ?? '').toString().isEmpty &&
          due is Timestamp &&
          dateOnly(due.toDate()) == rentStart) {
        await doc.reference.update({'status': 'Voided'});
        mine.remove(doc);
      }
    }
  }

  // Something is still unpaid: do not show another payment yet.
  final hasUnpaid = mine.any(
    (doc) =>
        (doc.data()['status'] ?? '').toString().toLowerCase() != 'paid',
  );
  if (hasUnpaid) return;

  int year;
  int month;
  int billingDay;
  var previousId = '';

  if (mine.isEmpty) {
    // First payment: one month after the stall was approved.
    final start = rentStart ?? dateOnly(DateTime.now());
    final first = DateTime(start.year, start.month + 1);
    year = first.year;
    month = first.month;
    billingDay = start.day;
  } else {
    // Next payment: one month after the latest paid one.
    mine.sort((a, b) => (a.data()['month'] ?? '')
        .toString()
        .compareTo((b.data()['month'] ?? '').toString()));

    final latest = mine.last;
    final data = latest.data();
    final parts = (data['month'] ?? '').toString().split('-');
    if (parts.length != 2) return;

    final next = DateTime(int.parse(parts[0]), int.parse(parts[1]) + 1);
    year = next.year;
    month = next.month;
    previousId = latest.id;

    final due = data['dueDate'];
    billingDay = rentStart?.day ??
        (data['billingDay'] as num?)?.toInt() ??
        (due is Timestamp ? due.toDate().day : DateTime.now().day);
  }

  final user = (await db.collection('users').doc(vendorUid).get()).data() ?? {};

  for (var attempt = 0; attempt < 24; attempt++) {
    final monthStart = DateTime(year, month + attempt);
    final monthKey = DateFormat('yyyy-MM').format(monthStart);

    // Short months: a 31st billing day becomes the last day of the month.
    final lastDay = DateTime(monthStart.year, monthStart.month + 1, 0).day;
    final dueDate = DateTime(
      monthStart.year,
      monthStart.month,
      billingDay > lastDay ? lastDay : billingDay,
    );

    // The second ID is used only if a previous vendor of this stall
    // already has a payment for the same month.
    for (final id in [
      '${stallId}_$monthKey',
      '${stallId}_${monthKey}_$vendorUid',
    ]) {
      final ref = db.collection('payments').doc(id);

      final result = await db.runTransaction<String>((tx) async {
        final existing = await tx.get(ref);

        if (existing.exists) {
          final d = existing.data() ?? {};
          final status = (d['status'] ?? '').toString().toLowerCase();

          if (status != 'voided') {
            if ((d['vendorUid'] ?? '').toString() != vendorUid) {
              return 'otherVendor';
            }
            return status == 'paid' ? 'nextMonth' : 'done';
          }
        }

        tx.set(ref, {
          'vendorUid': vendorUid,
          'vendorName':
              (user['fullName'] ?? stall['vendorName'] ?? 'Vendor').toString(),
          'businessName': (user['businessName'] ?? '').toString(),
          'stallId': stallId,
          'month': monthKey,
          'amount': amount,
          'status': 'Unpaid',
          'dueDate': Timestamp.fromDate(dueDate),
          'billingDay': billingDay,
          'createdAt': FieldValue.serverTimestamp(),
          'paidAt': null,
          'method': '',
          'reference': '',
          'reminderCount': 0,
          'lastReminderAt': null,
          'markedPaidBy': null,
          'autoCreatedBy': FirebaseAuth.instance.currentUser?.uid,
          'autoCreatedFrom': previousId,
        });
        return 'done';
      });

      if (result == 'done') return;
      if (result == 'nextMonth') break;
    }
  }
}

// ============================================================
// ADMIN PAYMENTS PAGE
// ============================================================

class AdminPaymentsPage extends StatefulWidget {
  const AdminPaymentsPage({super.key});

  @override
  State<AdminPaymentsPage> createState() => _AdminPaymentsPageState();
}

class _AdminPaymentsPageState extends State<AdminPaymentsPage> {
  final FirebaseFirestore _db = FirebaseFirestore.instance;

  // Payment History filter: All, Unpaid, Paid, Overdue
  String _filter = 'All';

  static const List<String> _filters = ['All', 'Unpaid', 'Paid', 'Overdue'];
  static const List<String> _paymentMethods = [
    'Cash',
    'GCash',
    'Bank Transfer',
  ];

  @override
  void initState() {
    super.initState();
    // Creates any payment that is missing, for example for vendors who
    // already had a stall before this update.
    _syncPayments();
  }

  // ==========================================================
  // SMALL HELPERS
  // ==========================================================

  // "2026-12" -> "December 2026"
  String _monthLabel(String month) {
    try {
      final p = month.split('-');
      return DateFormat('MMMM yyyy')
          .format(DateTime(int.parse(p[0]), int.parse(p[1])));
    } catch (_) {
      return month;
    }
  }

  bool _isOverdue(Map<String, dynamic> payment) {
    final status = (payment['status'] ?? 'Unpaid').toString().toLowerCase();
    if (status == 'paid' || status == 'voided') return false;

    final dueTs = payment['dueDate'];
    if (dueTs is! Timestamp) return false;

    return DateTime.now().isAfter(dueTs.toDate().add(const Duration(days: 1)));
  }

  bool _matchesFilter(Map<String, dynamic> payment) {
    final status = (payment['status'] ?? 'Unpaid').toString().toLowerCase();

    switch (_filter) {
      case 'Paid':
        return status == 'paid';
      case 'Unpaid':
        return status != 'paid' && status != 'voided';
      case 'Overdue':
        return _isOverdue(payment);
      default:
        return status != 'voided';
    }
  }

  Future<User> _requireAdmin(String actionText) async {
    final currentUser = FirebaseAuth.instance.currentUser;

    if (currentUser == null) {
      throw Exception('Please log in again.');
    }

    final adminDoc = await _db.collection('users').doc(currentUser.uid).get();
    final role = (adminDoc.data()?['role'] ?? '').toString().toLowerCase();

    if (role != 'admin') {
      throw Exception('Only administrators can $actionText.');
    }

    return currentUser;
  }

  // ==========================================================
  // CHECK EVERY ASSIGNED STALL FOR A MISSING PAYMENT
  // ==========================================================

  Future<void> _syncPayments() async {
    try {
      await _requireAdmin('create payments');
      final stalls = await _db.collection('stalls').get();

      for (final doc in stalls.docs) {
        if ((doc.data()['vendorUid'] ?? '').toString().isEmpty) continue;
        await ensureStallPayment(doc.id);
      }
    } catch (e) {
      debugPrint('Automatic payments skipped: $e');
    }
  }

  // ==========================================================
  // MARK AS PAID
  //   Admin picks: payment method, optional reference number,
  //   and the date the vendor paid. The payment becomes "Paid"
  //   and the vendor gets a "Payment received" notification.
  // ==========================================================

  Future<void> _showMarkPaidDialog({
    required String paymentId,
    required Map<String, dynamic> payment,
  }) async {
    final vendorName = (payment['vendorName'] ?? 'Vendor').toString();
    final stallId = (payment['stallId'] ?? '').toString();
    final month = (payment['month'] ?? '').toString();
    final amount = (payment['amount'] as num?)?.toDouble() ?? 0;

    String method = _paymentMethods.first;
    DateTime paidDate = DateTime.now();
    bool saving = false;
    final referenceController = TextEditingController();

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, dialogSetState) {
            return AlertDialog(
              backgroundColor: const Color(0xFFF8E6DE),
              surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
              title: const Text('Mark as Paid'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // SUMMARY
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            vendorName,
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                              color: marketDark,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Stall $stallId • ${_monthLabel(month)}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: Colors.black54,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '₱${amount.toStringAsFixed(0)}',
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: marketOrange,
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 16),

                    // PAYMENT METHOD
                    DropdownButtonFormField<String>(
                      initialValue: method,
                      decoration: InputDecoration(
                        labelText: 'Payment method',
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      items: _paymentMethods
                          .map(
                            (m) => DropdownMenuItem(
                              value: m,
                              child: Text(m),
                            ),
                          )
                          .toList(),
                      onChanged: saving
                          ? null
                          : (value) {
                              if (value != null) {
                                dialogSetState(() => method = value);
                              }
                            },
                    ),

                    const SizedBox(height: 12),

                    // REFERENCE NUMBER (optional)
                    TextField(
                      controller: referenceController,
                      enabled: !saving,
                      decoration: InputDecoration(
                        labelText: 'Reference number (optional)',
                        hintText: 'For GCash or bank payments',
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),

                    const SizedBox(height: 12),

                    // DATE PAID
                    InkWell(
                      borderRadius: BorderRadius.circular(30),
                      onTap: saving
                          ? null
                          : () async {
                              final picked = await showDatePicker(
                                context: context,
                                initialDate: paidDate,
                                firstDate: DateTime(2025, 1, 1),
                                lastDate: DateTime(2027, 12, 31),
                                helpText: 'Date paid',
                              );

                              if (picked != null) {
                                dialogSetState(() => paidDate = picked);
                              }
                            },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.brown.shade300),
                          borderRadius: BorderRadius.circular(30),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.calendar_month,
                              color: marketOrange,
                              size: 17,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Date paid: ${DateFormat('dd MMMM yyyy').format(paidDate)}',
                              style: const TextStyle(
                                color: marketOrange,
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(width: 8),
                            const Icon(
                              Icons.edit,
                              color: marketOrange,
                              size: 14,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed:
                      saving ? null : () => Navigator.pop(dialogContext),
                  child: const Text(
                    'Cancel',
                    style: TextStyle(color: marketOrange),
                  ),
                ),
                ElevatedButton(
                  onPressed: saving
                      ? null
                      : () async {
                          dialogSetState(() => saving = true);

                          try {
                            await _markPaid(
                              paymentId: paymentId,
                              method: method,
                              reference: referenceController.text.trim(),
                              paidDate: paidDate,
                            );

                            if (dialogContext.mounted) {
                              Navigator.pop(dialogContext);
                            }

                            _showMessage(
                              'Payment from $vendorName marked as paid.',
                            );
                          } catch (e) {
                            dialogSetState(() => saving = false);

                            _showMessage(
                              e.toString().replaceFirst('Exception: ', ''),
                              error: true,
                            );
                          }
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: marketGreen,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: const StadiumBorder(),
                  ),
                  child: saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text('Confirm'),
                ),
              ],
            );
          },
        );
      },
    );

    referenceController.dispose();
  }

  Future<void> _markPaid({
    required String paymentId,
    required String method,
    required String reference,
    required DateTime paidDate,
  }) async {
    final admin = await _requireAdmin('record payments');

    final paymentRef = _db.collection('payments').doc(paymentId);
    final notificationRef = _db.collection('notifications').doc();

    await _db.runTransaction((tx) async {
      final snap = await tx.get(paymentRef);

      if (!snap.exists) {
        throw Exception('This payment record no longer exists.');
      }

      final data = snap.data() ?? {};
      final status = (data['status'] ?? '').toString().toLowerCase();

      if (status == 'paid') {
        throw Exception('This payment is already marked as paid.');
      }

      if (status == 'voided') {
        throw Exception('This payment was voided and cannot be paid.');
      }

      final vendorUid = (data['vendorUid'] ?? '').toString();
      final stallId = (data['stallId'] ?? '').toString();
      final month = (data['month'] ?? '').toString();
      final amount = (data['amount'] as num?)?.toDouble() ?? 0;

      tx.update(paymentRef, {
        'status': 'Paid',
        'paidAt': Timestamp.fromDate(
          DateTime(paidDate.year, paidDate.month, paidDate.day),
        ),
        'method': method,
        'reference': reference,
        'markedPaidBy': admin.uid,
      });

      // Tell the vendor the payment was received.
      if (vendorUid.isNotEmpty) {
        tx.set(notificationRef, {
          'vendorUid': vendorUid,
          'type': 'payment_received',
          'title': 'Payment received',
          'message': 'Your rent payment for Stall $stallId '
              '(${_monthLabel(month)}) of ₱${amount.toStringAsFixed(0)} '
              'was received. Thank you!',
          'paymentId': paymentId,
          'stallId': stallId,
          'month': month,
          'amount': amount,
          'read': false,
          'createdBy': admin.uid,
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
    });

    // Show next month's payment right away.
    try {
      final paid = (await paymentRef.get()).data();
      final stallId = (paid?['stallId'] ?? '').toString();
      if (stallId.isNotEmpty) await ensureStallPayment(stallId);
    } catch (e) {
      // It will be created the next time the Payments page opens.
      debugPrint('Next payment not created yet: $e');
    }
  }

  // ==========================================================
  // MARK AS UNPAID (undo a mistake)
  // ==========================================================

  Future<void> _markUnpaid({
    required String paymentId,
    required Map<String, dynamic> payment,
  }) async {
    final vendorName = (payment['vendorName'] ?? 'Vendor').toString();
    final stallId = (payment['stallId'] ?? '').toString();
    final month = (payment['month'] ?? '').toString();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFFF8E6DE),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
        ),
        title: const Text('Mark as unpaid?'),
        content: Text(
          'This will undo the payment of $vendorName for Stall $stallId '
          '(${_monthLabel(month)}) and show it as unpaid again.',
          style: const TextStyle(fontSize: 13, color: Colors.black87),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text(
              'Cancel',
              style: TextStyle(color: marketOrange),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: marketRed,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: const StadiumBorder(),
            ),
            child: const Text('Mark as Unpaid'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      await _requireAdmin('change payments');

      await _db.collection('payments').doc(paymentId).update({
        'status': 'Unpaid',
        'paidAt': null,
        'method': '',
        'reference': '',
        'markedPaidBy': null,
      });

      // Hide the next payment that was created by this one, so only
      // one unpaid payment is shown.
      final nextPayments = await _db
          .collection('payments')
          .where('autoCreatedFrom', isEqualTo: paymentId)
          .get();

      for (final doc in nextPayments.docs) {
        final status = (doc.data()['status'] ?? '').toString().toLowerCase();
        if (status == 'unpaid') {
          await doc.reference.update({'status': 'Voided'});
        }
      }

      _showMessage('Payment changed back to unpaid.');
    } catch (e) {
      _showMessage(
        e.toString().replaceFirst('Exception: ', ''),
        error: true,
      );
    }
  }

  // ==========================================================
  // FILTER CHIPS  (All / Unpaid / Paid / Overdue)
  // ==========================================================

  Widget _filterChips() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: _filters.map((name) {
        final selected = _filter == name;

        return ChoiceChip(
          label: Text(name),
          selected: selected,
          showCheckmark: false,
          onSelected: (_) => setState(() => _filter = name),
          selectedColor: marketOrange,
          backgroundColor: Colors.white,
          side: BorderSide(
            color: selected ? marketOrange : const Color(0xFFEADDD2),
          ),
          labelStyle: TextStyle(
            color: selected ? Colors.white : marketDark,
            fontWeight: FontWeight.w600,
            fontSize: 12,
          ),
        );
      }).toList(),
    );
  }

  // ==========================================================
  // PAYMENT HISTORY
  // ==========================================================

  Widget _paymentHistory() {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _db
          .collection('payments')
          .orderBy('createdAt', descending: true)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(
            child: Text('Unable to load payment history.'),
          );
        }

        if (!snapshot.hasData) {
          return const Center(
            child: CircularProgressIndicator(),
          );
        }

        final allPayments = snapshot.data!.docs;

        if (allPayments.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(25),
              child: Text(
                'No payment records yet.',
                style: TextStyle(color: Colors.black54),
              ),
            ),
          );
        }

        final payments =
            allPayments.where((d) => _matchesFilter(d.data())).toList();

        if (payments.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(25),
              child: Text(
                'No ${_filter.toLowerCase()} payments.',
                style: const TextStyle(color: Colors.black54),
              ),
            ),
          );
        }

        return ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: payments.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final payment = payments[index].data();

            final status = (payment['status'] ?? 'Unpaid').toString();

            final isPaid = status.toLowerCase() == 'paid';

            final amount = (payment['amount'] as num?)?.toDouble() ?? 0;

            final stallId = (payment['stallId'] ?? '').toString();

            final vendorName = (payment['vendorName'] ?? 'Vendor').toString();

            final month = (payment['month'] ?? '').toString();

            final isVoided = status.toLowerCase() == 'voided';
            final canRemind = !isPaid && !isVoided;
            final paymentId = payments[index].id;
            final reminderCount =
                (payment['reminderCount'] as num?)?.toInt() ?? 0;
            final lastReminder = payment['lastReminderAt'];

            final dueTs = payment['dueDate'];
            DateTime? dueDate;
            if (dueTs is Timestamp) dueDate = dueTs.toDate();

            // Overdue once the whole due day has passed.
            final isOverdue = _isOverdue(payment);

            // Paid details
            final paidTs = payment['paidAt'];
            final paidMethod = (payment['method'] ?? '').toString();
            final paidReference = (payment['reference'] ?? '').toString();
            final paidDetails = [
              if (paidTs is Timestamp)
                'Paid on ${DateFormat('dd MMM yyyy').format(paidTs.toDate())}',
              if (paidMethod.isNotEmpty) paidMethod,
              if (paidReference.isNotEmpty) 'Ref: $paidReference',
            ].join(' • ');

            return Card(
              color: Colors.white,
              elevation: 1,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(13),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    leading: CircleAvatar(
                      backgroundColor: isPaid
                          ? marketGreen.withValues(alpha: 0.12)
                          : marketOrange.withValues(alpha: 0.12),
                      child: Icon(
                        isPaid ? Icons.check_rounded : Icons.receipt_long,
                        color: isPaid ? marketGreen : marketOrange,
                      ),
                    ),
                    title: Text(
                      vendorName,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Stall $stallId • ${_monthLabel(month)}'),
                        if (dueDate != null)
                          Text(
                            isOverdue
                                ? 'Due ${DateFormat('dd MMM yyyy').format(dueDate)} • OVERDUE'
                                : 'Due ${DateFormat('dd MMM yyyy').format(dueDate)}',
                            style: TextStyle(
                              fontSize: 12,
                              color: isOverdue ? marketRed : Colors.black54,
                              fontWeight: isOverdue
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                            ),
                          ),
                      ],
                    ),
                    trailing: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '₱${amount.toStringAsFixed(0)}',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            color: marketDark,
                          ),
                        ),
                        Text(
                          isOverdue ? 'Overdue' : status,
                          style: TextStyle(
                            fontSize: 11,
                            color: isPaid
                                ? marketGreen
                                : (isOverdue ? marketRed : marketOrange),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),

                  // UNPAID: reminder info + Send Reminder + Mark as Paid
                  if (canRemind)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 10, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            reminderCount == 0
                                ? 'No reminders sent yet'
                                : 'Reminders sent: $reminderCount'
                                    '${lastReminder is Timestamp ? ' • last ${DateFormat('dd MMM, h:mm a').format(lastReminder.toDate())}' : ''}',
                            style: const TextStyle(
                              fontSize: 11,
                              color: Colors.black54,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Align(
                            alignment: Alignment.centerRight,
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                TextButton.icon(
                                  onPressed: () => _sendReminder(
                                    paymentId: paymentId,
                                    payment: payment,
                                    dueDate: dueDate,
                                    overdue: isOverdue,
                                  ),
                                  icon: const Icon(
                                    Icons.notifications_active_outlined,
                                    size: 18,
                                  ),
                                  label: const Text('Send Reminder'),
                                  style: TextButton.styleFrom(
                                    foregroundColor: marketOrange,
                                  ),
                                ),
                                ElevatedButton.icon(
                                  onPressed: () => _showMarkPaidDialog(
                                    paymentId: paymentId,
                                    payment: payment,
                                  ),
                                  icon: const Icon(
                                    Icons.check_circle_outline,
                                    size: 18,
                                  ),
                                  label: const Text('Mark as Paid'),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: marketGreen,
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                  // PAID: details + Mark as Unpaid (undo)
                  if (isPaid)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 10, 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              paidDetails.isEmpty ? 'Paid' : paidDetails,
                              style: const TextStyle(
                                fontSize: 11,
                                color: marketGreen,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () => _markUnpaid(
                              paymentId: paymentId,
                              payment: payment,
                            ),
                            style: TextButton.styleFrom(
                              foregroundColor: marketRed,
                            ),
                            child: const Text(
                              'Mark as Unpaid',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  // ==========================================================
  // SEND PAYMENT REMINDER
  // ==========================================================
  //
  // - Confirms with the admin first.
  // - Updates the payment: reminderCount + 1, lastReminderAt = now.
  // - Writes a notification for the vendor in the `notifications`
  //   collection (the vendor app can read its own notifications).

  Future<void> _sendReminder({
    required String paymentId,
    required Map<String, dynamic> payment,
    required DateTime? dueDate,
    required bool overdue,
  }) async {
    final vendorUid = (payment['vendorUid'] ?? '').toString();
    final vendorName = (payment['vendorName'] ?? 'Vendor').toString();
    final stallId = (payment['stallId'] ?? '').toString();
    final month = (payment['month'] ?? '').toString();
    final amount = (payment['amount'] as num?)?.toDouble() ?? 0;

    if (vendorUid.isEmpty) {
      _showMessage('This payment has no vendor to remind.', error: true);
      return;
    }

    final monthLabel = _monthLabel(month);

    final dueText =
        dueDate == null ? '' : DateFormat('dd MMMM yyyy').format(dueDate);

    final message = overdue
        ? 'Your rent for Stall $stallId ($monthLabel) of '
            '₱${amount.toStringAsFixed(0)} was due on $dueText and is now '
            'overdue. Please pay as soon as possible.'
        : 'Reminder: your rent for Stall $stallId ($monthLabel) of '
            '₱${amount.toStringAsFixed(0)} is due'
            '${dueText.isEmpty ? '.' : ' on $dueText.'}';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFFF8E6DE),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
        ),
        title: const Text('Send payment reminder?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'To: $vendorName',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            Text(
              message,
              style: const TextStyle(fontSize: 13, color: Colors.black87),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text(
              'Cancel',
              style: TextStyle(color: marketOrange),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: marketOrange,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: const StadiumBorder(),
            ),
            child: const Text('Send'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      final currentUser = await _requireAdmin('send reminders');

      final batch = _db.batch();

      batch.update(_db.collection('payments').doc(paymentId), {
        'reminderCount': FieldValue.increment(1),
        'lastReminderAt': FieldValue.serverTimestamp(),
      });

      batch.set(_db.collection('notifications').doc(), {
        'vendorUid': vendorUid,
        'type': 'payment_reminder',
        'title': overdue ? 'Rent payment overdue' : 'Rent payment reminder',
        'message': message,
        'paymentId': paymentId,
        'stallId': stallId,
        'month': month,
        'amount': amount,
        'read': false,
        'createdBy': currentUser.uid,
        'createdAt': FieldValue.serverTimestamp(),
      });

      await batch.commit();

      _showMessage('Reminder sent to $vendorName.');
    } catch (e) {
      _showMessage(
        e.toString().replaceFirst('Exception: ', ''),
        error: true,
      );
    }
  }

  // ==========================================================
  // MESSAGE
  // ==========================================================

  void _showMessage(
    String message, {
    bool error = false,
  }) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? marketRed : marketGreen,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // ==========================================================
  // MAIN SCREEN
  // ==========================================================

  @override
  Widget build(BuildContext context) {
    // Embedded section: AdminDashboard already provides the page header,
    // scrolling and background, so this returns a plain Column
    // (no Scaffold / AppBar / ListView).
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'Payment History',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.bold,
            color: marketDark,
          ),
        ),

        const SizedBox(height: 10),

        _filterChips(),

        const SizedBox(height: 12),

        _paymentHistory(),
      ],
    );
  }
}