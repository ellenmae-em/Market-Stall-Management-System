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
// ADMIN PAYMENTS PAGE
// ============================================================

class AdminPaymentsPage extends StatefulWidget {
  const AdminPaymentsPage({super.key});

  @override
  State<AdminPaymentsPage> createState() => _AdminPaymentsPageState();
}

class _AdminPaymentsPageState extends State<AdminPaymentsPage> {
  final FirebaseFirestore _db = FirebaseFirestore.instance;

  bool _loading = false;

  // Starts on the current month (e.g. "2026-12").
  String _selectedMonth = DateFormat('yyyy-MM').format(DateTime.now());

  // Day of the month that rent is due for automatically created payments.
  // Change this number if your rent is due on a different day.
  static const int _defaultDueDay = 5;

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
    // Every time the admin opens Payments, make sure every assigned
    // stall has a payment record for the current month.
    _ensureMonthlyPayments(DateFormat('yyyy-MM').format(DateTime.now()));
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
        return true;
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
  // LOAD VENDORS (EACH WITH THEIR OWN ASSIGNED STALLS)
  // ==========================================================
  //
  // Returns:
  // [
  //   {
  //     'vendorUid': ...,
  //     'vendorName': ...,
  //     'businessName': ...,
  //     'stalls': [ {'stallId', 'stallType', 'amount'}, ... ],
  //   },
  // ]
  //
  // Only vendors that have at least one assigned stall are listed.
  // Users are fetched once per vendor (not once per stall).

  Future<List<Map<String, dynamic>>> _loadVendors() async {
    final stallSnapshot = await _db.collection('stalls').get();

    final Map<String, List<Map<String, dynamic>>> stallsByVendor = {};
    final Map<String, String> fallbackNames = {};

    for (final stallDoc in stallSnapshot.docs) {
      final stall = stallDoc.data();

      final vendorUid = (stall['vendorUid'] ?? '').toString();
      if (vendorUid.isEmpty) continue;

      fallbackNames[vendorUid] = (stall['vendorName'] ?? '').toString();

      stallsByVendor.putIfAbsent(vendorUid, () => []).add({
        'stallId': stallDoc.id,
        'stallType': (stall['type'] ?? stall['stallType'] ?? 'Market Stall')
            .toString(),
        'amount': (stall['price'] as num?)?.toDouble() ?? 0.0,
      });
    }

    final vendorUids = stallsByVendor.keys.toList();

    final userDocs = await Future.wait(
      vendorUids.map((uid) => _db.collection('users').doc(uid).get()),
    );

    final List<Map<String, dynamic>> vendors = [];

    for (var i = 0; i < vendorUids.length; i++) {
      final uid = vendorUids[i];
      final user = userDocs[i].data() ?? {};

      final fallback = fallbackNames[uid] ?? '';

      final vendorName = (user['fullName'] ??
              user['name'] ??
              (fallback.isNotEmpty ? fallback : null) ??
              'Unknown Vendor')
          .toString();

      final stalls = stallsByVendor[uid]!
        ..sort((a, b) =>
            a['stallId'].toString().compareTo(b['stallId'].toString()));

      vendors.add({
        'vendorUid': uid,
        'vendorName': vendorName,
        'businessName': (user['businessName'] ?? '').toString(),
        'stalls': stalls,
      });
    }

    vendors.sort((a, b) => a['vendorName']
        .toString()
        .toLowerCase()
        .compareTo(b['vendorName'].toString().toLowerCase()));

    return vendors;
  }

  // ==========================================================
  // PAYMENTS THAT ALREADY EXIST FOR A MONTH (ignores voided ones)
  // ==========================================================

  Future<Set<String>> _existingPaymentIds(String month) async {
    final snap = await _db
        .collection('payments')
        .where('month', isEqualTo: month)
        .get();

    return snap.docs
        .where((d) =>
            (d.data()['status'] ?? '').toString().toLowerCase() != 'voided')
        .map((d) => d.id)
        .toSet();
  }

  // ==========================================================
  // AUTO-CREATE MONTHLY PAYMENTS
  //   Runs when the Payments page opens. Creates an Unpaid record
  //   (stallId_month) for every assigned stall that does not have
  //   one yet for [month]. Existing records are never changed.
  // ==========================================================

  Future<void> _ensureMonthlyPayments(String month) async {
    try {
      final admin = await _requireAdmin('create payments');
      final vendors = await _loadVendors();

      // Include VOIDED records too, so a payment the admin voided
      // is never brought back automatically.
      final snap = await _db
          .collection('payments')
          .where('month', isEqualTo: month)
          .get();
      final existingIds = snap.docs.map((d) => d.id).toSet();

      final p = month.split('-');
      final dueDate =
          DateTime(int.parse(p[0]), int.parse(p[1]), _defaultDueDay);

      final batch = _db.batch();
      var created = 0;

      for (final v in vendors) {
        for (final s in (v['stalls'] as List)) {
          final stallId = (s as Map)['stallId'].toString();
          final amount = (s['amount'] as num).toDouble();
          final id = '${stallId}_$month';

          if (amount <= 0 || existingIds.contains(id)) continue;

          batch.set(_db.collection('payments').doc(id), {
            'vendorUid': v['vendorUid'],
            'vendorName': v['vendorName'],
            'businessName': v['businessName'],
            'stallId': stallId,
            'month': month,
            'amount': amount,
            'status': 'Unpaid',
            'dueDate': Timestamp.fromDate(dueDate),
            'createdAt': FieldValue.serverTimestamp(),
            'paidAt': null,
            'method': '',
            'reference': '',
            'reminderCount': 0,
            'lastReminderAt': null,
            'markedPaidBy': null,
            'autoCreatedBy': admin.uid,
          });
          created++;
        }
      }

      if (created > 0) await batch.commit();
    } catch (_) {
      // Silent: the admin can still use "Create Monthly Rent".
    }
  }

  // ==========================================================
  // CREATE MONTHLY RENT DIALOG
  //   Step 0: choose vendor  -> Next
  //   Step 1: choose one of that vendor's stalls + month -> Create
  // ==========================================================

  Future<void> _showCreateRentDialog() async {
    setState(() => _loading = true);

    try {
      final vendors = await _loadVendors();

      if (!mounted) return;

      setState(() => _loading = false);

      if (vendors.isEmpty) {
        _showMessage('No vendors with assigned stalls were found.',
            error: true);
        return;
      }

      int step = 0;
      bool creating = false;
      // Always start on the current month so it is always in the dropdown.
      String dialogMonth = DateFormat('yyyy-MM').format(DateTime.now());
      String? selectedVendorUid;
      String? selectedStallId;
      DateTime? dialogDueDate; // chosen by the admin, no default
      bool checking = false;
      Set<String> existingIds = await _existingPaymentIds(dialogMonth);

      if (!mounted) return;

      await showDialog(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) {
          return StatefulBuilder(
            builder: (context, dialogSetState) {
              // Currently selected vendor (null on step 0 until tapped)
              Map<String, dynamic>? vendor;
              if (selectedVendorUid != null) {
                vendor = vendors.firstWhere(
                  (v) => v['vendorUid'] == selectedVendorUid,
                );
              }

              final List<Map<String, dynamic>> vendorStalls = vendor == null
                  ? []
                  : List<Map<String, dynamic>>.from(vendor['stalls'] as List);

              Map<String, dynamic>? selectedStall;
              if (selectedStallId != null) {
                for (final s in vendorStalls) {
                  if (s['stallId'] == selectedStallId) selectedStall = s;
                }
              }

              final parts = dialogMonth.split('-');
              final monthDate =
                  DateTime(int.parse(parts[0]), int.parse(parts[1]));

              // A vendor is "done" when every stall already has a
              // payment for the chosen month.
              bool isDone(
                Map<String, dynamic> v,
                Set<String> ids,
                String m,
              ) =>
                  (v['stalls'] as List).every(
                    (s) => ids.contains('${(s as Map)['stallId']}_$m'),
                  );

              bool vendorDone(Map<String, dynamic> v) =>
                  isDone(v, existingIds, dialogMonth);

              Future<void> changeMonth(String value) async {
                dialogSetState(() {
                  dialogMonth = value;
                  dialogDueDate = null;
                  selectedStallId = null;
                  checking = true;
                });

                Set<String> ids = <String>{};
                try {
                  ids = await _existingPaymentIds(value);
                } catch (_) {}

                if (!context.mounted) return;

                dialogSetState(() {
                  existingIds = ids;
                  checking = false;

                  if (selectedVendorUid != null) {
                    final sel = vendors.firstWhere(
                      (v) => v['vendorUid'] == selectedVendorUid,
                    );
                    if (isDone(sel, ids, value)) {
                      selectedVendorUid = null;
                      step = 0;
                    }
                  }
                });
              }

              Widget monthDropdown() => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      DropdownButtonFormField<String>(
                        initialValue: dialogMonth,
                        decoration: InputDecoration(
                          labelText: 'Rent month',
                          filled: true,
                          fillColor: const Color(0xFFFFF8EF),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        // The next 24 months, starting from the current month.
                        items: List.generate(24, (index) {
                          final now = DateTime.now();
                          final date = DateTime(now.year, now.month + index, 1);
                          final value = DateFormat('yyyy-MM').format(date);

                          return DropdownMenuItem(
                            value: value,
                            child: Text(
                              DateFormat('MMMM yyyy').format(date),
                            ),
                          );
                        }),
                        onChanged: (creating || checking)
                            ? null
                            : (value) {
                                if (value != null && value != dialogMonth) {
                                  changeMonth(value);
                                }
                              },
                      ),
                      if (checking)
                        const Padding(
                          padding: EdgeInsets.only(top: 6),
                          child: LinearProgressIndicator(
                            minHeight: 2,
                            color: marketOrange,
                          ),
                        ),
                    ],
                  );

              return Dialog(
                backgroundColor: const Color(0xFFF8E6DE),
                insetPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 20,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(26),
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: 540,
                    maxHeight: 720,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // BACK (left, step 2 only) + CLOSE X (top right)
                        Row(
                          children: [
                            if (step == 1)
                              IconButton(
                                onPressed: creating
                                    ? null
                                    : () {
                                        dialogSetState(() {
                                          step = 0;
                                          selectedStallId = null;
                                        });
                                      },
                                icon: const Icon(
                                  Icons.arrow_back,
                                  size: 25,
                                  color: marketDark,
                                ),
                                tooltip: 'Back',
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                              ),
                            const Spacer(),
                            IconButton(
                              onPressed: creating
                                  ? null
                                  : () => Navigator.pop(dialogContext),
                              icon: const Icon(
                                Icons.close,
                                size: 25,
                                color: marketDark,
                              ),
                              tooltip: 'Close',
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                            ),
                          ],
                        ),

                        const SizedBox(height: 8),

                        const Text(
                          'Create Monthly Rent',
                          style: TextStyle(
                            fontSize: 23,
                            fontWeight: FontWeight.w500,
                            color: Color(0xFF302923),
                          ),
                        ),

                        const SizedBox(height: 8),

                        Text(
                          step == 0
                              ? 'Step 1 of 2 • Select a vendor.'
                              : 'Step 2 of 2 • Select a stall for ${vendor!['vendorName']}.',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.black54,
                          ),
                        ),

                        const SizedBox(height: 16),

                        // ======================================
                        // STEP 0: VENDOR LIST
                        // ======================================
                        if (step == 0) ...[
                          monthDropdown(),
                          const SizedBox(height: 16),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'Vendors',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                  color: marketDark,
                                ),
                              ),
                              Text(
                                '${vendors.length} total',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Colors.black54,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Flexible(
                            child: ListView.separated(
                              shrinkWrap: true,
                              itemCount: vendors.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 9),
                              itemBuilder: (context, index) {
                                final v = vendors[index];
                                final uid = v['vendorUid'].toString();
                                final isSelected = uid == selectedVendorUid;
                                final stallCount = (v['stalls'] as List).length;
                                final businessName =
                                    v['businessName'].toString();
                                final done = vendorDone(v);

                                return InkWell(
                                  borderRadius: BorderRadius.circular(13),
                                  onTap: (creating || checking || done)
                                      ? null
                                      : () => dialogSetState(() {
                                            selectedVendorUid = uid;
                                            selectedStallId = null;
                                          }),
                                  child: Container(
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: isSelected
                                          ? const Color(0xFFFFF0DF)
                                          : const Color(0xFFFFFAF2),
                                      borderRadius: BorderRadius.circular(13),
                                      border: Border.all(
                                        color: isSelected
                                            ? marketOrange
                                            : const Color(0xFFEADDD2),
                                        width: isSelected ? 1.6 : 1,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(
                                          Icons.person,
                                          color: marketOrange,
                                          size: 22,
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                v['vendorName'].toString(),
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                  fontSize: 13,
                                                  color: marketDark,
                                                ),
                                              ),
                                              if (businessName.isNotEmpty)
                                                Text(
                                                  businessName,
                                                  style: const TextStyle(
                                                    fontSize: 11,
                                                    color: Colors.black54,
                                                  ),
                                                ),
                                              Text(
                                                done
                                                    ? 'Payment already created for ${DateFormat('MMMM yyyy').format(monthDate)}'
                                                    : '$stallCount ${stallCount == 1 ? 'stall' : 'stalls'}',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: done
                                                      ? marketGreen
                                                      : Colors.black54,
                                                  fontWeight: done
                                                      ? FontWeight.w600
                                                      : FontWeight.normal,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        Icon(
                                          done
                                              ? Icons.check_circle
                                              : (isSelected
                                                  ? Icons.check_circle
                                                  : Icons.circle_outlined),
                                          color: done
                                              ? marketGreen
                                              : (isSelected
                                                  ? marketOrange
                                                  : Colors.black26),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                          const SizedBox(height: 20),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              TextButton(
                                onPressed: () => Navigator.pop(dialogContext),
                                child: const Text(
                                  'Cancel',
                                  style: TextStyle(color: marketOrange),
                                ),
                              ),
                              const SizedBox(width: 8),
                              ElevatedButton(
                                onPressed: (selectedVendorUid == null || checking)
                                    ? null
                                    : () => dialogSetState(() {
                                          step = 1;
                                          selectedStallId = null;
                                        }),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: marketOrange,
                                  foregroundColor: Colors.white,
                                  elevation: 0,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 22,
                                    vertical: 13,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(30),
                                  ),
                                ),
                                child: const Text(
                                  'Next',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],

                        // ======================================
                        // STEP 1: THIS VENDOR'S STALLS ONLY
                        // ======================================
                        if (step == 1) ...[
                          // RENT MONTH
                          monthDropdown(),

                          const SizedBox(height: 12),

                          // DUE DATE (set by the admin)
                          InkWell(
                            borderRadius: BorderRadius.circular(30),
                            onTap: creating
                                ? null
                                : () async {
                                    final now = DateTime.now();
                                    final today =
                                        DateTime(now.year, now.month, now.day);
                                    final monthStart = DateTime(
                                      int.parse(parts[0]),
                                      int.parse(parts[1]),
                                      1,
                                    );

                                    var initial = dialogDueDate ?? monthStart;
                                    if (initial.isBefore(today)) {
                                      initial = today;
                                    }

                                    final picked = await showDatePicker(
                                      context: context,
                                      initialDate: initial,
                                      firstDate: today,
                                      lastDate: DateTime(2035, 12, 31),
                                      helpText: 'Select due date',
                                    );

                                    if (picked != null) {
                                      dialogSetState(() {
                                        dialogDueDate = picked;
                                      });
                                    }
                                  },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                border:
                                    Border.all(color: Colors.brown.shade300),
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
                                    dialogDueDate == null
                                        ? 'Tap to set due date'
                                        : 'Due date: ${DateFormat('dd MMMM yyyy').format(dialogDueDate!)}',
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

                          const SizedBox(height: 22),

                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                '${vendor!['vendorName']}\'s stalls',
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                  color: marketDark,
                                ),
                              ),
                              Text(
                                '${vendorStalls.length} total',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Colors.black54,
                                ),
                              ),
                            ],
                          ),

                          const SizedBox(height: 10),

                          Flexible(
                            child: ListView.separated(
                              shrinkWrap: true,
                              itemCount: vendorStalls.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 9),
                              itemBuilder: (context, index) {
                                final stall = vendorStalls[index];
                                final stallId = stall['stallId'].toString();
                                final stallType = stall['stallType'].toString();
                                final amount = stall['amount'] as double;
                                final isSelected = stallId == selectedStallId;
                                final created = existingIds
                                    .contains('${stallId}_$dialogMonth');

                                return InkWell(
                                  borderRadius: BorderRadius.circular(13),
                                  onTap: (creating || created)
                                      ? null
                                      : () => dialogSetState(() {
                                            selectedStallId = stallId;
                                          }),
                                  child: Container(
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: isSelected
                                          ? const Color(0xFFFFF0DF)
                                          : const Color(0xFFFFFAF2),
                                      borderRadius: BorderRadius.circular(13),
                                      border: Border.all(
                                        color: isSelected
                                            ? marketOrange
                                            : const Color(0xFFEADDD2),
                                        width: isSelected ? 1.6 : 1,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Container(
                                          width: 38,
                                          height: 38,
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFFFF0DF),
                                            borderRadius:
                                                BorderRadius.circular(10),
                                          ),
                                          child: const Icon(
                                            Icons.storefront,
                                            color: marketOrange,
                                            size: 20,
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                'Stall $stallId',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                  fontSize: 13,
                                                  color: marketDark,
                                                ),
                                              ),
                                              Text(
                                                created
                                                    ? '$stallType • Payment already created'
                                                    : stallType,
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: created
                                                      ? marketGreen
                                                      : Colors.black54,
                                                  fontWeight: created
                                                      ? FontWeight.w600
                                                      : FontWeight.normal,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          '₱${amount.toStringAsFixed(0)}',
                                          style: const TextStyle(
                                            color: marketOrange,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 14,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Icon(
                                          created
                                              ? Icons.check_circle
                                              : (isSelected
                                                  ? Icons.check_circle
                                                  : Icons.circle_outlined),
                                          color: created
                                              ? marketGreen
                                              : (isSelected
                                                  ? marketOrange
                                                  : Colors.black26),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),

                          const SizedBox(height: 16),

                          const Divider(color: Color(0xFFE3CFC3)),

                          Text(
                            selectedStall == null
                                ? 'Select a stall to continue.'
                                : '1 payment record will be created: ${selectedStall['stallId']}_$dialogMonth',
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                              color: marketDark,
                            ),
                          ),

                          if (selectedStall != null) ...[
                            const SizedBox(height: 5),
                            Text(
                              'Amount: ₱${(selectedStall['amount'] as double).toStringAsFixed(0)} • ${DateFormat('MMMM yyyy').format(monthDate)}',
                              style: const TextStyle(
                                color: marketOrange,
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                          ],

                          const SizedBox(height: 20),

                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              TextButton(
                                onPressed: creating
                                    ? null
                                    : () => Navigator.pop(dialogContext),
                                child: const Text(
                                  'Cancel',
                                  style: TextStyle(color: marketOrange),
                                ),
                              ),
                              const SizedBox(width: 8),
                              ElevatedButton(
                                onPressed: (creating ||
                                        checking ||
                                        selectedStall == null ||
                                        dialogDueDate == null)
                                    ? null
                                    : () async {
                                        // Copy values first so Dart keeps
                                        // them non-null after the await.
                                        final chosenVendor = vendor!;
                                        final chosenStall = selectedStall!;
                                        final chosenMonth = dialogMonth;
                                        final chosenDueDate = dialogDueDate!;
                                        final chosenStallId =
                                            chosenStall['stallId'].toString();

                                        dialogSetState(() {
                                          creating = true;
                                        });

                                        try {
                                          await _createPayment(
                                            vendorUid: chosenVendor['vendorUid']
                                                .toString(),
                                            vendorName:
                                                chosenVendor['vendorName']
                                                    .toString(),
                                            businessName:
                                                chosenVendor['businessName']
                                                    .toString(),
                                            stallId: chosenStallId,
                                            month: chosenMonth,
                                            dueDate: chosenDueDate,
                                          );

                                          if (!mounted) return;

                                          setState(() {
                                            _selectedMonth = chosenMonth;
                                          });

                                          Navigator.pop(dialogContext);

                                          _showMessage(
                                            'Payment ${chosenStallId}_$chosenMonth created successfully!',
                                          );
                                        } catch (e) {
                                          dialogSetState(() {
                                            creating = false;
                                          });

                                          _showMessage(
                                            e
                                                .toString()
                                                .replaceFirst(
                                                    'Exception: ', ''),
                                            error: true,
                                          );
                                        }
                                      },
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: marketOrange,
                                  foregroundColor: Colors.white,
                                  elevation: 0,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 22,
                                    vertical: 13,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(30),
                                  ),
                                ),
                                child: creating
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Text(
                                        'Create Payment',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12,
                                        ),
                                      ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      );
    } catch (e) {
      if (!mounted) return;

      setState(() => _loading = false);

      _showMessage(
        'Unable to load vendors and stalls: $e',
        error: true,
      );
    }
  }

  // ==========================================================
  // CREATE ONE PAYMENT DOCUMENT (e.g. A1_2026-12)
  // ==========================================================

  Future<void> _createPayment({
    required String vendorUid,
    required String vendorName,
    required String businessName,
    required String stallId,
    required String month,
    required DateTime dueDate, // chosen by the admin
  }) async {
    // Verify that the signed-in account is an admin.
    await _requireAdmin('create payments');

    // Re-read the stall so the amount and assignment are current.
    final stallDoc = await _db.collection('stalls').doc(stallId).get();

    if (!stallDoc.exists) {
      throw Exception('Stall $stallId no longer exists.');
    }

    final stallData = stallDoc.data()!;

    if ((stallData['vendorUid'] ?? '').toString() != vendorUid) {
      throw Exception(
        'Stall $stallId is no longer assigned to this vendor.',
      );
    }

    final amount = (stallData['price'] as num?)?.toDouble() ?? 0;

    if (amount <= 0) {
      throw Exception('Invalid rental price for Stall $stallId.');
    }

    final paymentRef = _db.collection('payments').doc('${stallId}_$month');

    // Transaction: check + write together so two taps / two admins
    // can't create a duplicate.
    await _db.runTransaction((tx) async {
      final existing = await tx.get(paymentRef);

      if (existing.exists) {
        final existingStatus =
            (existing.data()?['status'] ?? '').toString().toLowerCase();

        if (existingStatus != 'voided') {
          throw Exception(
            'Payment for Stall $stallId for $month already exists.',
          );
        }
      }

      tx.set(paymentRef, {
        'vendorUid': vendorUid,
        'vendorName': vendorName,
        'businessName': businessName,
        'stallId': stallId,
        'month': month,
        'amount': amount,
        'status': 'Unpaid',
        'dueDate': Timestamp.fromDate(
          DateTime(dueDate.year, dueDate.month, dueDate.day),
        ),
        'createdAt': FieldValue.serverTimestamp(),
        'paidAt': null,
        'method': '',
        'reference': '',
        'reminderCount': 0,
        'lastReminderAt': null,
        'markedPaidBy': null,
      });
    });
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
                              final now = DateTime.now();
                              final picked = await showDatePicker(
                                context: context,
                                initialDate: paidDate,
                                firstDate: DateTime(2025, 1, 1),
                                lastDate: DateTime(now.year, now.month, now.day),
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
                        Text('Stall $stallId • $month'),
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
        SizedBox(
          width: double.infinity,
          height: 54,
          child: ElevatedButton.icon(
            onPressed: _loading ? null : _showCreateRentDialog,
            icon: _loading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.add),
            label: Text(
              _loading ? 'Loading vendors...' : 'Create Monthly Rent',
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 15,
              ),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: marketOrange,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(13),
              ),
            ),
          ),
        ),

        const SizedBox(height: 25),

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