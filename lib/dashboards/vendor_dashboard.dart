import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import 'move_out.dart';

// ============================================================
// MARKET DESIGN
// ============================================================

const Color marketCream = Color(0xFFFFF8EF);
const Color marketOrange = Color(0xFFF97316);
const Color marketDark = Color(0xFF263238);
const Color marketText = Color(0xFF292524);
const Color marketGreen = Color(0xFF2F7556);
const Color marketRed = Color(0xFFDC2626);
const Color marketGray = Color(0xFF858585);

class MarketStall {
  final String id;
  final String section;
  final String type;
  final String size;
  final int price;

  const MarketStall({
    required this.id,
    required this.section,
    required this.type,
    required this.size,
    required this.price,
  });

  Map<String, dynamic> toMap() => {
        'section': section,
        'type': type,
        'size': size,
        'price': price,
        'status': 'Open',
      };
}

const List<MarketStall> initialStalls = [
  MarketStall(id: 'A1', section: 'Fish & Seafood', type: 'Standard Stall', size: '2m × 2m', price: 500),
  MarketStall(id: 'A2', section: 'Fish & Seafood', type: 'Corner Stall', size: '2.5m × 2.5m', price: 650),
  MarketStall(id: 'A3', section: 'Fish & Seafood', type: 'Food Stall', size: '3m × 3m', price: 700),
  MarketStall(id: 'A4', section: 'Fish & Seafood', type: 'Wide Stall', size: '3m × 2.5m', price: 750),
  MarketStall(id: 'A5', section: 'Fish & Seafood', type: 'Standard Stall', size: '2m × 2m', price: 500),
  MarketStall(id: 'A6', section: 'Fish & Seafood', type: 'Standard Stall', size: '2m × 2m', price: 500),
  MarketStall(id: 'A7', section: 'Fish & Seafood', type: 'Corner Stall', size: '2.5m × 2.5m', price: 650),
  MarketStall(id: 'A8', section: 'Fish & Seafood', type: 'Wide Stall', size: '3m × 2.5m', price: 750),
  MarketStall(id: 'A9', section: 'Fish & Seafood', type: 'Standard Stall', size: '2m × 2m', price: 500),
  MarketStall(id: 'A10', section: 'Fish & Seafood', type: 'Corner Stall', size: '2.5m × 2.5m', price: 650),
  MarketStall(id: 'B1', section: 'Meat & Poultry', type: 'Standard Stall', size: '2m × 2m', price: 500),
  MarketStall(id: 'B2', section: 'Meat & Poultry', type: 'Corner Stall', size: '2.5m × 2.5m', price: 650),
  MarketStall(id: 'B3', section: 'Meat & Poultry', type: 'Wide Stall', size: '3m × 2.5m', price: 750),
  MarketStall(id: 'C1', section: 'Vegetables, Spices & Condiments', type: 'Food Stall', size: '3m × 3m', price: 700),
  MarketStall(id: 'C2', section: 'Vegetables, Spices & Condiments', type: 'Standard Stall', size: '2m × 2m', price: 500),
];

// Matches the Business Type list on the Vendor Registration page.
const List<String> businessTypes = [
  'Fish & Seafood',
  'Meat & Poultry',
  'Vegetables, Spices & Condiments',
  'Other',
];

// Natural order: A1, A2 ... A10, B1 ... C1, C2, C3
int compareStallIds(String a, String b) {
  final la = a.isEmpty ? '' : a[0];
  final lb = b.isEmpty ? '' : b[0];
  if (la != lb) return la.compareTo(lb);
  final na = int.tryParse(a.length > 1 ? a.substring(1) : '') ?? 0;
  final nb = int.tryParse(b.length > 1 ? b.substring(1) : '') ?? 0;
  return na.compareTo(nb);
}

// ============================================================
// VENDOR DASHBOARD
// ============================================================

class VendorDashboard extends StatefulWidget {
  const VendorDashboard({super.key});

  @override
  State<VendorDashboard> createState() => _VendorDashboardState();
}

class _VendorDashboardState extends State<VendorDashboard> {
  final FirebaseFirestore db = FirebaseFirestore.instance;

  int selectedPage = 0;
  Map<String, dynamic>? selectedStall;
  bool submitting = false;
  bool uploadingPhoto = false;

  String? selectedBusinessType;

  final businessController = TextEditingController();
  final noteController = TextEditingController();
  final productsController = TextEditingController();
  bool agreedToRules = false;

  final List<String> pageNames = [
    'Dashboard',
    'Open Stalls',
    'My Requests',
    'My Stall',
    'Payments',
    'Profile',
  ];

  final List<IconData> pageIcons = [
    Icons.home_rounded,
    Icons.map_outlined,
    Icons.receipt_long_outlined,
    Icons.store_outlined,
    Icons.payments_outlined,
    Icons.person_outline_rounded,
  ];

  User? get currentUser => FirebaseAuth.instance.currentUser;

  DocumentReference<Map<String, dynamic>> get userRef =>
      db.collection('users').doc(currentUser!.uid);

  CollectionReference<Map<String, dynamic>> get stallsRef =>
      db.collection('stalls');

  CollectionReference<Map<String, dynamic>> get requestsRef =>
      db.collection('requests');

  CollectionReference<Map<String, dynamic>> get paymentsRef =>
      db.collection('payments');

  CollectionReference<Map<String, dynamic>> get notificationsRef =>
      db.collection('notifications');

  @override
  void initState() {
    super.initState();
    seedStallsIfNeeded();
  }

  @override
  void dispose() {
    businessController.dispose();
    noteController.dispose();
    productsController.dispose();
    super.dispose();
  }

  // ============================================================
  // INITIAL STALL RECORDS
  // ============================================================

  Future<void> seedStallsIfNeeded() async {
    try {
      for (final stall in initialStalls) {
        final ref = stallsRef.doc(stall.id);

        await db.runTransaction((transaction) async {
          final existing = await transaction.get(ref);
          if (!existing.exists) {
            transaction.set(ref, stall.toMap());
          }
        });
      }
    } catch (e) {
      debugPrint('Stall initialization error: $e');
    }
  }

  Future<void> changePage(int index) async {
    if (!mounted) return;

    setState(() {
      selectedPage = index;
      selectedStall = null;
    });
  }

  Future<void> logout() async {
    try {
      await FirebaseAuth.instance.signOut();
    } catch (e) {
      showMessage('Unable to log out. Please try again.', error: true);
    }
  }

  // Asks "Log out?" first, then signs out.
  Future<void> confirmLogout() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFFF9E7DF),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
        ),
        title: const Text(
          'Log out?',
          style: TextStyle(fontSize: 24, color: Color(0xFF2B1B14)),
        ),
        content: const Text(
          'Are you sure you want to log out?',
          style: TextStyle(fontSize: 14, color: Color(0xFF2B1B14)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            style: TextButton.styleFrom(foregroundColor: marketOrange),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFFFF5F0),
              foregroundColor: marketOrange,
              elevation: 1,
              shape: const StadiumBorder(),
            ),
            child: const Text('Log out'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      await logout();
    }
  }

  void showMessage(String message, {bool error = false}) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? marketRed : marketDark,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // ============================================================
  // SHARED UI
  // ============================================================

  // Page title with an optional X (close) button on the top right.
  // If onClose is null, no X is shown (menu pages have no X).
  Widget heading(
    String title,
    String description, {
    VoidCallback? onClose,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'MARKET WORKSPACE',
                  style: TextStyle(
                    color: marketOrange,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.3,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  title,
                  style: const TextStyle(
                    color: marketText,
                    fontSize: 34,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 7),
                Text(
                  description,
                  style: const TextStyle(color: marketGray, fontSize: 14),
                ),
              ],
            ),
          ),
          if (onClose != null)
            IconButton(
              onPressed: onClose,
              tooltip: 'Close',
              icon: const Icon(Icons.close_rounded, color: marketDark),
              style: IconButton.styleFrom(
                backgroundColor: Colors.white,
                side: const BorderSide(color: Color(0xFFE9DDD1)),
              ),
            ),
        ],
      ),
    );
  }

  Widget whiteCard({
    required Widget child,
    EdgeInsets padding = const EdgeInsets.all(20),
  }) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(19),
        border: Border.all(color: const Color(0xFFEDE2D7)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.035),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: child,
    );
  }

  Widget badge(String status) {
    final value = status.toLowerCase();

    Color foreground = marketOrange;
    Color background = const Color(0xFFFFF0DF);

    if (value == 'open' || value == 'approved' || value == 'paid') {
      foreground = marketGreen;
      background = const Color(0xFFE7F6EC);
    } else if (value == 'rejected' || value == 'taken' || value == 'overdue') {
      foreground = marketRed;
      background = const Color(0xFFFEECEC);
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        '● ${value == 'taken' ? 'Occupied' : status}',
        style: TextStyle(
          color: foreground,
          fontWeight: FontWeight.bold,
          fontSize: 11,
        ),
      ),
    );
  }

  Widget primaryButton({
    required String label,
    required VoidCallback? onPressed,
    IconData icon = Icons.arrow_forward_rounded,
  }) {
    return SizedBox(
      height: 46,
      child: ElevatedButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 17),
        label: Text(
          label,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor: marketOrange,
          foregroundColor: Colors.white,
          disabledBackgroundColor: Colors.grey.shade300,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
    );
  }

  Widget detailLine(String label, dynamic value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 95,
            child: Text(
              label,
              style: const TextStyle(color: marketGray, fontSize: 12),
            ),
          ),
          Expanded(
            child: Text(
              value?.toString().isNotEmpty == true
                  ? value.toString()
                  : 'Not provided',
              style: const TextStyle(
                color: marketText,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  String formatDate(dynamic value) {
    DateTime? date;
    if (value is Timestamp) date = value.toDate();
    if (value is DateTime) date = value;
    if (date == null) return 'Date not available';

    return '${date.day.toString().padLeft(2, '0')}/'
        '${date.month.toString().padLeft(2, '0')}/'
        '${date.year}';
  }

  Widget emptyState({
    required String title,
    required String description,
    required VoidCallback onPressed,
  }) {
    return whiteCard(
      child: SizedBox(
        width: double.infinity,
        child: Column(
          children: [
            const Icon(
              Icons.storefront_outlined,
              color: marketOrange,
              size: 48,
            ),
            const SizedBox(height: 14),
            Text(
              title,
              style: const TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              description,
              textAlign: TextAlign.center,
              style: const TextStyle(color: marketGray),
            ),
            const SizedBox(height: 20),
            primaryButton(
              label: 'See Open Stalls',
              onPressed: onPressed,
            ),
          ],
        ),
      ),
    );
  }

  // ============================================================
  // DASHBOARD PAGE  (no X button)
  // ============================================================

  Widget dashboardPage() {
    final user = currentUser;
    if (user == null) return const SizedBox();

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: userRef.snapshots(),
      builder: (context, userSnapshot) {
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: requestsRef
              .where('vendorUid', isEqualTo: user.uid)
              .snapshots(),
          builder: (context, requestSnapshot) {
            final requests = requestSnapshot.data?.docs.toList() ?? [];

            requests.sort((a, b) {
              final aDate = a.data()['createdAt'];
              final bDate = b.data()['createdAt'];
              final aTime =
                  aDate is Timestamp ? aDate.millisecondsSinceEpoch : 0;
              final bTime =
                  bDate is Timestamp ? bDate.millisecondsSinceEpoch : 0;
              return bTime.compareTo(aTime);
            });

            final latest = requests.isNotEmpty
                ? requests.first.data()
                : <String, dynamic>{};

            final requestStatus =
                latest['status']?.toString() ?? 'Not Started';

            return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: stallsRef.snapshots(),
              builder: (context, stallSnapshot) {
                final stalls = stallSnapshot.data?.docs ?? [];

                final openCount = stalls.isEmpty
                    ? 10
                    : stalls.where((doc) {
                        return (doc.data()['status'] ?? 'Open')
                                .toString()
                                .toLowerCase() ==
                            'open';
                      }).length;

                final assigned = stalls.where((doc) {
                  return doc.data()['vendorUid'] == user.uid;
                }).toList();

                final stallNumber =
                    assigned.isNotEmpty ? assigned.first.id : '—';

                final monthlyPrice = assigned.isNotEmpty
                    ? '₱${assigned.first.data()['price'] ?? 0}'
                    : '—';

                return ListView(
                  padding: const EdgeInsets.all(22),
                  children: [
                    // No onClose here: Dashboard has no X button.
                    heading(
                      'Dashboard',
                      'Choose a stall and keep track of what happens next.',
                    ),
                    paymentReminderBanner(),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final columns = constraints.maxWidth > 650 ? 2 : 1;
                        final width =
                            (constraints.maxWidth - (columns - 1) * 14) /
                                columns;

                        return Wrap(
                          spacing: 14,
                          runSpacing: 14,
                          children: [
                            summaryCard(
                              width,
                              'My Request',
                              requestStatus,
                              requestStatus == 'Not Started'
                                  ? 'Choose a stall to begin'
                                  : 'Your latest request status',
                              Icons.receipt_long_outlined,
                              Colors.white,
                            ),
                            summaryCard(
                              width,
                              'Open Stalls',
                              '$openCount',
                              'Ready to choose',
                              Icons.check_rounded,
                              const Color(0xFFE8F6ED),
                              valueColor: marketGreen,
                            ),
                            summaryCard(
                              width,
                              'My Stall',
                              stallNumber,
                              assigned.isNotEmpty
                                  ? 'Your assigned stall'
                                  : 'Not assigned yet',
                              Icons.store_outlined,
                              Colors.white,
                            ),
                            summaryCard(
                              width,
                              'Monthly Price',
                              monthlyPrice,
                              assigned.isNotEmpty
                                  ? 'Monthly rental price'
                                  : 'After assignment',
                              Icons.payments_outlined,
                              const Color(0xFFFFF0E3),
                              valueColor: marketOrange,
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 22),
                    whiteCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'YOUR SIMPLE PATH',
                            style: TextStyle(
                              color: marketOrange,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1.3,
                            ),
                          ),
                          const SizedBox(height: 10),
                          const Text(
                            'What happens next?',
                            style: TextStyle(
                              fontSize: 23,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 20),
                          progressStep(1, 'Create Account', true),
                          progressStep(
                              2, 'Choose a Stall', requests.isNotEmpty),
                          progressStep(
                              3, 'Send Request', requests.isNotEmpty),
                          progressStep(
                            4,
                            'Admin Checks',
                            requestStatus == 'Approved' ||
                                requestStatus == 'Rejected',
                          ),
                          progressStep(
                            5,
                            'Stall Assigned',
                            assigned.isNotEmpty,
                            last: true,
                          ),
                          const SizedBox(height: 12),
                          primaryButton(
                            label: 'Browse Open Stalls',
                            icon: Icons.storefront_outlined,
                            onPressed: () => changePage(1),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  Widget summaryCard(
    double width,
    String title,
    String value,
    String description,
    IconData icon,
    Color background, {
    Color valueColor = marketText,
  }) {
    return Container(
      width: width,
      padding: const EdgeInsets.all(19),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE9DDD1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    color: marketGray,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Icon(icon, color: marketDark, size: 19),
            ],
          ),
          const SizedBox(height: 18),
          Text(
            value,
            style: TextStyle(
              color: valueColor,
              fontSize: 27,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            description,
            style: const TextStyle(color: marketGray, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget progressStep(
    int number,
    String label,
    bool completed, {
    bool last = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        children: [
          CircleAvatar(
            radius: 16,
            backgroundColor:
                completed ? marketGreen : const Color(0xFFFFF0DF),
            child: completed
                ? const Icon(Icons.check, color: Colors.white, size: 17)
                : Text(
                    '$number',
                    style: const TextStyle(
                      color: marketOrange,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                color: marketText,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (completed)
            const Text(
              'Completed',
              style: TextStyle(
                color: marketGreen,
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
            ),
        ],
      ),
    );
  }

  // ============================================================
  // OPEN STALLS  (X → Dashboard)
  // ============================================================

  Widget openStallsPage() {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: stallsRef.snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return errorPanel('Unable to load stalls.');
        }

        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(
            child: CircularProgressIndicator(color: marketOrange),
          );
        }

        final docs = snapshot.data?.docs ?? [];

        // A vendor can only have ONE stall.
        final myUid = currentUser?.uid;
        final myStalls = docs
            .where((d) => d.data()['vendorUid'] == myUid)
            .toList();
        final hasStall = myStalls.isNotEmpty;

        // Sort by stall number, including stalls added by the admin.
        final sorted = [...docs]..sort((a, b) => compareStallIds(a.id, b.id));

        return ListView(
          padding: const EdgeInsets.all(22),
          children: [
            heading(
              'Open Stalls',
              'Choose a space that fits your business.',
            ),
            if (hasStall)
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE8F6ED),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFCDE8D8)),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.check_circle_rounded,
                        color: marketGreen,
                        size: 28,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'You already have Stall ${myStalls.first.id}. '
                          'Each vendor can only have one stall, so you '
                          'cannot choose another one.',
                          style: const TextStyle(
                            color: marketGreen,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (sorted.isEmpty)
              emptyState(
                title: 'No stalls found',
                description: 'Please try loading the stalls again.',
                onPressed: seedStallsIfNeeded,
              ),
            LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth > 850
                    ? 3
                    : constraints.maxWidth > 520
                        ? 2
                        : 1;

                // GridView gives every stall card the SAME height, so all
                // the boxes line up in neat rows and columns.
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: sorted.length,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: 14,
                    mainAxisSpacing: 14,
                    mainAxisExtent: 285, // raise if a card gets cut off
                  ),
                  itemBuilder: (context, index) {
                    final doc = sorted[index];
                    final stall = doc.data();
                    stall['id'] = doc.id;
                    final status = stall['status']?.toString() ?? 'Open';

                    return stallCard(
                      stall,
                      status,
                      status.toLowerCase() == 'open',
                      locked: hasStall,
                    );
                  },
                );
              },
            ),
          ],
        );
      },
    );
  }

  Widget stallCard(
    Map<String, dynamic> stall,
    String status,
    bool isOpen, {
    bool locked = false,
  }) {
    final id = stall['id']?.toString() ?? '';

    return whiteCard(
      padding: const EdgeInsets.all(17),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF0E3),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Text(
                  id.isNotEmpty ? id[0] : '?',
                  style: const TextStyle(
                    color: marketOrange,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Stall $id',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        color: marketText,
                      ),
                    ),
                    Text(
                      stall['section']?.toString() ?? '',
                      style: const TextStyle(
                        fontSize: 11,
                        color: marketGray,
                      ),
                    ),
                  ],
                ),
              ),
              badge(status),
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              infoChip(stall['section']?.toString() ?? ''),
              infoChip(stall['type']?.toString() ?? ''),
              infoChip(stall['size']?.toString() ?? ''),
            ],
          ),
          // Pushes the price and button to the bottom of every card,
          // so they line up even when the tags wrap to two lines.
          const Spacer(),
          const Divider(height: 27, color: Color(0xFFF0E4D9)),
          Row(
            children: [
              Expanded(
                child: Text(
                  '₱${stall['price'] ?? 0}/month',
                  style: const TextStyle(
                    color: marketText,
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
              ),
              Text(
                isOpen ? 'No vendor yet' : status == 'Taken' ? 'Occupied' : status,
                style: const TextStyle(color: marketGray, fontSize: 10),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: (isOpen && !locked) ? () => selectStall(stall) : null,
              icon: const Icon(Icons.arrow_forward_rounded, size: 17),
              label: Text(
                locked && isOpen
                    ? 'You Already Have a Stall'
                    : isOpen
                        ? 'Choose This Stall'
                        : 'Not Available',
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: marketDark,
                foregroundColor: Colors.white,
                disabledBackgroundColor: Colors.grey.shade300,
                disabledForegroundColor: Colors.grey.shade600,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                minimumSize: const Size.fromHeight(44),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget infoChip(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      decoration: BoxDecoration(
        color: marketCream,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: const TextStyle(color: marketGray, fontSize: 10),
      ),
    );
  }

  // ============================================================
  // REQUEST FORM  (X → Open Stalls)
  // ============================================================

  Future<void> selectStall(Map<String, dynamic> stall) async {
    final user = currentUser;
    if (user == null) return;

    try {
      final owned =
          await stallsRef.where('vendorUid', isEqualTo: user.uid).limit(1).get();
      if (owned.docs.isNotEmpty) {
        showMessage(
          'You already have Stall ${owned.docs.first.id}. '
          'Each vendor can only have one stall.',
          error: true,
        );
        return;
      }

      final profile = await userRef.get();
      final data = profile.data() ?? {};

      businessController.text = data['businessName']?.toString() ?? '';

      final savedType = data['businessType']?.toString() ?? '';

      selectedBusinessType =
          businessTypes.contains(savedType) ? savedType : null;

      noteController.clear();
      productsController.clear();
      agreedToRules = false;

      if (!mounted) return;

      setState(() {
        selectedStall = stall;
      });
    } catch (e) {
      showMessage('Unable to open the request form.', error: true);
    }
  }

  Widget requestFormPage() {
    final stall = selectedStall!;

    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 22, 22, 30),
      children: [
        heading(
          'Choose a Stall',
          'Check the details, then send your request.',
          onClose: () => setState(() => selectedStall = null),
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth > 750;
            final choice = selectedStallCard(stall);
            final form = requestFormCard(stall);

            if (wide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 4, child: choice),
                  const SizedBox(width: 18),
                  Expanded(flex: 7, child: form),
                ],
              );
            }

            return Column(
              children: [
                choice,
                const SizedBox(height: 18),
                form,
              ],
            );
          },
        ),
      ],
    );
  }

  Widget selectedStallCard(Map<String, dynamic> stall) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: marketDark,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'YOUR CHOICE',
            style: TextStyle(
              color: Color(0xFFFFB77F),
              fontWeight: FontWeight.bold,
              fontSize: 11,
              letterSpacing: 1,
            ),
          ),
          const SizedBox(height: 25),
          Container(
            width: 73,
            height: 73,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: marketOrange,
              borderRadius: BorderRadius.circular(19),
            ),
            child: Text(
              stall['id'].toString(),
              style: const TextStyle(
                color: marketDark,
                fontSize: 25,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(height: 17),
          Text(
            'Stall ${stall['id']}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 25,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 7),
          Text(
            '${stall['section']} · ${stall['type']}',
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
          const SizedBox(height: 28),
          Text(
            '₱${stall['price']}/month',
            style: const TextStyle(
              color: Color(0xFFFFB77F),
              fontSize: 22,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            children: [
              infoChip(stall['size'].toString()),
              badge('Open'),
            ],
          ),
        ],
      ),
    );
  }

  // A vendor can only request a stall in the section that matches the
  // business type. "Other" can request any stall; the admin reviews it.
  bool typeMatchesStall(String type, Map<String, dynamic> stall) {
    final section = stall['section']?.toString() ?? '';
    return type.isEmpty ||
        type == 'Other' ||
        section.isEmpty ||
        type == section;
  }

  String mismatchMessage(Map<String, dynamic> stall) =>
      'Stall ${stall['id']} is for ${stall['section']}. '
      'Please choose a stall that matches your business type.';

  Widget requestFormCard(Map<String, dynamic> stall) {
    return whiteCard(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'REQUEST FORM',
            style: TextStyle(
              color: marketOrange,
              fontSize: 11,
              fontWeight: FontWeight.bold,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Tell Admin about your choice',
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.bold,
              color: marketText,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'They will review your request and assign the stall.',
            style: TextStyle(color: marketGray, fontSize: 12),
          ),
          const SizedBox(height: 20),
          const Text(
            'Business name',
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
          ),
          const SizedBox(height: 7),
          TextField(
            controller: businessController,
            decoration: formDecoration('Enter your business name'),
          ),
          const SizedBox(height: 15),
          const Text(
            'Business type',
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
          ),
          const SizedBox(height: 7),

          // BUSINESS TYPE DROPDOWN
          DropdownButtonFormField<String>(
            initialValue: selectedBusinessType,
            isExpanded: true,
            decoration: formDecoration('Select your business type'),
            hint: const Text(
              'Select your business type',
              style: TextStyle(fontSize: 13),
            ),
            items: businessTypes.map((type) {
              return DropdownMenuItem<String>(
                value: type,
                child: Text(
                  type,
                  style: const TextStyle(
                    fontSize: 14,
                    color: marketText,
                  ),
                ),
              );
            }).toList(),
            onChanged: submitting
                ? null
                : (value) {
                    setState(() {
                      selectedBusinessType = value;
                    });
                  },
          ),

          // SECTION MISMATCH WARNING
          if (!typeMatchesStall(selectedBusinessType ?? '', stall)) ...[
            const SizedBox(height: 8),
            Text(
              mismatchMessage(stall),
              style: const TextStyle(color: marketRed, fontSize: 12),
            ),
          ],

          const SizedBox(height: 15),
          const Text(
            'Products to sell',
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
          ),
          const SizedBox(height: 7),
          TextField(
            controller: productsController,
            decoration: formDecoration(''),
          ),

          const SizedBox(height: 15),
          const Text(
            'Optional note',
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
          ),
          const SizedBox(height: 7),
          TextField(
            controller: noteController,
            maxLines: 4,
            decoration: formDecoration(
              'Tell Admin anything helpful about your stall choice.',
            ),
          ),
          const SizedBox(height: 16),

          // PAYMENT NOTICE
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF0DF),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                const Icon(Icons.payments_outlined, color: marketOrange),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '₱${stall['price'] ?? 0}/month. First payment is due one '
                    'month after your request is approved.',
                    style: const TextStyle(
                      color: marketText,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),

          // AGREEMENT
          CheckboxListTile(
            value: agreedToRules,
            onChanged: submitting
                ? null
                : (value) => setState(() => agreedToRules = value ?? false),
            activeColor: marketOrange,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text(
              'I agree to pay monthly and follow market rules.',
              style: TextStyle(fontSize: 13, color: marketText),
            ),
          ),
          const SizedBox(height: 12),

          // BUTTONS (full width)
          if (submitting)
            const Center(
              child: CircularProgressIndicator(color: marketOrange),
            )
          else ...[
            SizedBox(
              width: double.infinity,
              child: primaryButton(
                label: 'Send Request',
                icon: Icons.arrow_forward_rounded,
                onPressed: (agreedToRules &&
                        typeMatchesStall(selectedBusinessType ?? '', stall))
                    ? () => confirmStallRequest(stall)
                    : null,
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: TextButton(
                onPressed: () {
                  setState(() => selectedStall = null);
                },
                child: const Text(
                  'Go back',
                  style: TextStyle(
                    color: marketDark,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  InputDecoration formDecoration(String hint) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(color: marketGray, fontSize: 13),
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.all(14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFE9DDD1)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFE9DDD1)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: marketOrange, width: 1.5),
      ),
    );
  }

  // ============================================================
  // CHECK THE FORM, THEN ASK BEFORE SENDING
  // ============================================================

  Future<void> confirmStallRequest(Map<String, dynamic> stall) async {
    final type = selectedBusinessType ?? '';

    if (businessController.text.trim().isEmpty) {
      showMessage('Please enter your business name.', error: true);
      return;
    }

    if (type.isEmpty) {
      showMessage('Please select your business type.', error: true);
      return;
    }

    if (!typeMatchesStall(type, stall)) {
      showMessage(mismatchMessage(stall), error: true);
      return;
    }

    if (productsController.text.trim().isEmpty) {
      showMessage('Please enter the products you will sell.', error: true);
      return;
    }

    if (!agreedToRules) {
      showMessage('Please agree to the market rules.', error: true);
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Send request for Stall ${stall['id']}?'),
        content: Text(
          '₱${stall['price'] ?? 0}/month. First payment is due one month '
          'after your request is approved.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            style: TextButton.styleFrom(foregroundColor: marketOrange),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: marketOrange,
              foregroundColor: Colors.white,
            ),
            child: const Text('Send'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await submitStallRequest(stall);
    }
  }

  // ============================================================
  // SUBMIT STALL REQUEST
  // ============================================================

  Future<void> submitStallRequest(Map<String, dynamic> stall) async {
    final user = currentUser;
    if (user == null || submitting) return;

    final business = businessController.text.trim();
    final businessType = selectedBusinessType ?? '';

    if (business.isEmpty) {
      showMessage('Please enter your business name.', error: true);
      return;
    }

    if (businessType.isEmpty) {
      showMessage('Please select your business type.', error: true);
      return;
    }

    setState(() => submitting = true);

    try {
      // RULE 1: a vendor who already has a stall cannot request another.
      final owned =
          await stallsRef.where('vendorUid', isEqualTo: user.uid).limit(1).get();
      if (owned.docs.isNotEmpty) {
        throw Exception(
          'You already have Stall ${owned.docs.first.id}. '
          'Each vendor can only have one stall.',
        );
      }

      // RULE 2: only one request can wait for Admin at a time.
      final myRequests =
          await requestsRef.where('vendorUid', isEqualTo: user.uid).get();
      final hasWaiting = myRequests.docs.any((d) {
        final st = (d.data()['status'] ?? '').toString().toLowerCase();
        return st == 'pending' || st == 'waiting' || st == 'waiting for admin';
      });
      if (hasWaiting) {
        throw Exception(
          'You already have a pending request. Wait for Admin to review it.',
        );
      }

      final profileSnapshot = await userRef.get();

      if (!profileSnapshot.exists) {
        throw Exception('Vendor profile was not found.');
      }

      final profile = profileSnapshot.data() ?? {};
      final vendorName = profile['fullName']?.toString() ?? 'Vendor';

      final stallId = stall['id'].toString();
      final stallRef = stallsRef.doc(stallId);
      final requestRef = requestsRef.doc();

      await db.runTransaction((transaction) async {
        final latestStall = await transaction.get(stallRef);
        final latestUser = await transaction.get(userRef);

        if (!latestStall.exists) {
          throw Exception('This stall does not exist.');
        }

        if (!latestUser.exists) {
          throw Exception('Your vendor profile was not found.');
        }

        final stallData = latestStall.data() ?? {};

        final status =
            stallData['status']?.toString().toLowerCase() ?? 'open';

        if (status != 'open') {
          throw Exception('This stall is no longer available.');
        }

        final now = Timestamp.now();

        transaction.set(requestRef, {
          'vendorUid': user.uid,
          'vendorName': vendorName,
          'email': user.email ?? '',
          'business': business,
          'businessType': businessType,
          'products': productsController.text.trim(),
          'agreedToRules': true,
          'stallId': stallId,
          'section': stallData['section'] ?? '',
          'date': now,
          'createdAt': now,
          'status': 'Pending',
          'note': noteController.text.trim(),
          'rejectReason': '',
        });

        transaction.update(stallRef, {
          'status': 'Pending',
          'pendingVendorUid': user.uid,
          'pendingVendorName': vendorName,
          'pendingRequestId': requestRef.id,
        });

        transaction.update(userRef, {
          'businessName': business,
          'businessType': businessType,
          'activePendingRequestId': requestRef.id,
        });
      });

      if (!mounted) return;

      setState(() {
        selectedStall = null;
        selectedPage = 2;
        submitting = false;
      });

      showMessage('Your stall request has been submitted successfully!');
    } catch (e) {
      if (!mounted) return;
      setState(() => submitting = false);

      showMessage(
        e.toString().replaceFirst('Exception: ', ''),
        error: true,
      );
    }
  }

  // ============================================================
  // MY REQUESTS  (X → Dashboard)
  // ============================================================

  Widget myRequestsPage() {
    final user = currentUser;
    if (user == null) return const SizedBox();

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: requestsRef.where('vendorUid', isEqualTo: user.uid).snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return errorPanel('Unable to load your requests.');
        }

        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(
            child: CircularProgressIndicator(color: marketOrange),
          );
        }

        final requests = snapshot.data?.docs.toList() ?? [];

        requests.sort((a, b) {
          final ad = a.data()['createdAt'];
          final bd = b.data()['createdAt'];
          final at = ad is Timestamp ? ad.millisecondsSinceEpoch : 0;
          final bt = bd is Timestamp ? bd.millisecondsSinceEpoch : 0;
          return bt.compareTo(at);
        });

        return ListView(
          padding: const EdgeInsets.all(22),
          children: [
            heading(
              'My Requests',
              'See the stalls you have asked for.',
            ),
            if (requests.isEmpty)
              emptyState(
                title: 'No requests yet',
                description: 'Choose an open stall to send your first request.',
                onPressed: () => changePage(1),
              ),
            ...requests.map((doc) {
              final data = doc.data();

              return Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: whiteCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Stall ${data['stallId'] ?? '—'}',
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          badge(data['status']?.toString() ?? 'Pending'),
                        ],
                      ),
                      const SizedBox(height: 15),
                      detailLine('Section', data['section']),
                      detailLine(
                        'Request Date',
                        formatDate(data['date'] ?? data['createdAt']),
                      ),
                      detailLine('Business', data['business']),
                      detailLine('Business Type', data['businessType']),
                      detailLine('Products', data['products']),
                      if ((data['note'] ?? '').toString().isNotEmpty)
                        detailLine('Your Note', data['note']),
                      if ((data['rejectReason'] ?? '').toString().isNotEmpty)
                        detailLine('Admin Note', data['rejectReason']),
                    ],
                  ),
                ),
              );
            }),
          ],
        );
      },
    );
  }

  // ============================================================
  // MY STALL  (X → Dashboard)
  // ============================================================

  Widget myStallPage() {
    final user = currentUser;
    if (user == null) return const SizedBox();

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: stallsRef.where('vendorUid', isEqualTo: user.uid).snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return errorPanel('Unable to load your assigned stall.');
        }

        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(
            child: CircularProgressIndicator(color: marketOrange),
          );
        }

        final assigned = snapshot.data?.docs ?? [];

        if (assigned.isEmpty) {
          return ListView(
            padding: const EdgeInsets.all(22),
            children: [
              heading(
                'My Stall',
                'Your assigned market space will appear here.',
              ),
              emptyState(
                title: 'No stall yet',
                description:
                    'Your stall will appear here when Admin approves your request.',
                onPressed: () => changePage(1),
              ),
            ],
          );
        }

        final doc = assigned.first;
        final stall = doc.data();

        return ListView(
          padding: const EdgeInsets.all(22),
          children: [
            heading(
              'My Stall',
              'Your assigned market space.',
            ),
            whiteCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.storefront_rounded,
                    color: marketOrange,
                    size: 44,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Stall ${doc.id}',
                    style: const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 10),
                  badge('Taken'),
                  const Divider(height: 30),
                  detailLine('Section', stall['section']),
                  detailLine('Stall Type', stall['type']),
                  detailLine('Stall Size', stall['size']),
                  detailLine('Monthly Price', '₱${stall['price'] ?? 0}'),
                ],
              ),
            ),
            const SizedBox(height: 14),
            MoveOutSection(stallId: doc.id, stallName: 'Stall ${doc.id}'),
          ],
        );
      },
    );
  }

  // ============================================================
  // PROFILE  (X → Dashboard)
  // ============================================================

  Widget profilePage() {
    final user = currentUser;
    if (user == null) return const SizedBox();

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: userRef.snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return errorPanel('Unable to load your profile.');
        }

        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(
            child: CircularProgressIndicator(color: marketOrange),
          );
        }

        final data = snapshot.data?.data() ?? {};

        String field(String key) {
          final value = data[key]?.toString().trim() ?? '';
          return value.isEmpty ? 'Not provided' : value;
        }

        final email = field('email') == 'Not provided'
            ? (user.email ?? 'Not provided')
            : field('email');

        // Registration saves the number as 'phone'. Older accounts may
        // have used 'phoneNumber', so fall back to that key.
        final phoneText = field('phone') != 'Not provided'
            ? field('phone')
            : field('phoneNumber');

        return ListView(
          padding: const EdgeInsets.all(22),
          children: [
            heading(
              'Profile',
              'Keep your contact and business details available.',
            ),
            whiteCard(
              child: Column(
                children: [
                  profileAvatarPicker(data['photoBase64']?.toString() ?? ''),
                  const SizedBox(height: 6),
                  TextButton(
                    onPressed: uploadingPhoto
                        ? null
                        : () => showPhotoOptions(
                              (data['photoBase64']?.toString() ?? '')
                                  .isNotEmpty,
                            ),
                    child: const Text(
                      'Change profile photo',
                      style: TextStyle(
                        color: marketOrange,
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    field('fullName'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 5),
                  const Text(
                    'Vendor Account',
                    style: TextStyle(color: marketGray),
                  ),
                  const Divider(height: 30),
                  profileField(
                      Icons.person_outline, 'Full Name', field('fullName')),
                  profileField(Icons.email_outlined, 'Email Address', email),
                  profileField(
                      Icons.phone_outlined, 'Phone Number', phoneText),
                  profileField(
                      Icons.location_on_outlined, 'Address', field('address')),
                  profileField(Icons.store_outlined, 'Business Name',
                      field('businessName')),
                  profileField(
                    Icons.category_outlined,
                    'Business Type',
                    field('businessType'),
                    last: true,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget profileField(
    IconData icon,
    String label,
    String value, {
    bool last = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 13),
      decoration: BoxDecoration(
        border: last
            ? null
            : const Border(
                bottom: BorderSide(color: Color(0xFFF0E9E2)),
              ),
      ),
      child: Row(
        children: [
          Icon(icon, color: marketOrange, size: 20),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    color: marketGray,
                    fontSize: 11,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  value,
                  style: const TextStyle(
                    color: marketText,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // PAYMENTS  (X → Dashboard)
  // ============================================================

  static const List<String> _monthNames = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  // "2026-11" -> "November 2026"
  String formatMonth(dynamic value) {
    final text = value?.toString() ?? '';
    final parts = text.split('-');
    if (parts.length != 2) return text.isEmpty ? 'Monthly rent' : text;

    final month = int.tryParse(parts[1]);
    if (month == null || month < 1 || month > 12) return text;

    return '${_monthNames[month - 1]} ${parts[0]}';
  }

  DateTime? paymentDueDate(Map<String, dynamic> payment) {
    final value = payment['dueDate'];
    return value is Timestamp ? value.toDate() : null;
  }

  // An "Unpaid" record automatically shows as "Overdue" after its due date.
  String paymentStatus(Map<String, dynamic> payment) {
    final status = (payment['status'] ?? 'Unpaid').toString();
    final due = paymentDueDate(payment);

    if (status.toLowerCase() == 'unpaid' && due != null) {
      final lastMoment = DateTime(due.year, due.month, due.day, 23, 59, 59);
      if (DateTime.now().isAfter(lastMoment)) return 'Overdue';
    }

    return status;
  }

  bool paymentNeedsAction(Map<String, dynamic> payment) {
    final status = paymentStatus(payment).toLowerCase();
    return status == 'unpaid' || status == 'overdue';
  }

  int daysUntil(DateTime due) {
    final now = DateTime.now();
    return DateTime(due.year, due.month, due.day)
        .difference(DateTime(now.year, now.month, now.day))
        .inDays;
  }

  int _dueMillis(Map<String, dynamic> payment) =>
      paymentDueDate(payment)?.millisecondsSinceEpoch ?? 0;

  // Reminder card shown on the Dashboard when rent is overdue,
  // due within 7 days, or when Admin sent a reminder.
  Widget paymentReminderBanner() {
    final user = currentUser;
    if (user == null) return const SizedBox.shrink();

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: paymentsRef.where('vendorUid', isEqualTo: user.uid).snapshots(),
      builder: (context, snapshot) {
        final unpaid = (snapshot.data?.docs ?? [])
            .map((doc) => doc.data())
            .where(paymentNeedsAction)
            .toList()
          ..sort((a, b) => _dueMillis(a).compareTo(_dueMillis(b)));

        if (unpaid.isEmpty) return const SizedBox.shrink();

        final next = unpaid.first;
        final due = paymentDueDate(next);
        final overdue = paymentStatus(next).toLowerCase() == 'overdue';
        final days = due == null ? null : daysUntil(due);
        final reminded = next['lastReminderAt'] is Timestamp;

        if (!overdue && !reminded && (days == null || days > 7)) {
          return const SizedBox.shrink();
        }

        final color = overdue ? marketRed : marketOrange;
        final background =
            overdue ? const Color(0xFFFEECEC) : const Color(0xFFFFF0DF);

        final remaining = days ?? 0;
        final unit = remaining == 1 ? 'day' : 'days';
        final title = overdue
            ? 'Payment overdue'
            : reminded
                ? 'Reminder from Admin'
                : remaining == 0
                    ? 'Rent is due today'
                    : 'Rent due in $remaining $unit';

        final details = [
          if ((next['stallId'] ?? '').toString().isNotEmpty)
            'Stall ${next['stallId']}',
          formatMonth(next['month']),
          '₱${next['amount'] ?? 0}',
          if (due != null) 'due ${formatDate(due)}',
        ].join(' · ');

        return Padding(
          padding: const EdgeInsets.only(bottom: 22),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => changePage(4),
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: background,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: color.withValues(alpha: 0.35)),
              ),
              child: Row(
                children: [
                  Icon(
                    overdue
                        ? Icons.warning_amber_rounded
                        : Icons.notifications_active_outlined,
                    color: color,
                    size: 28,
                  ),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            color: color,
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          details,
                          style: const TextStyle(
                            color: marketText,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, color: color),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget paymentsPage() {
    final user = currentUser;
    if (user == null) return const SizedBox();

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: paymentsRef.where('vendorUid', isEqualTo: user.uid).snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return errorPanel('Unable to load your payments.');
        }

        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(
            child: CircularProgressIndicator(color: marketOrange),
          );
        }

        final payments = (snapshot.data?.docs ?? [])
            .map((doc) => doc.data())
            .where((p) =>
                (p['status'] ?? '').toString().toLowerCase() != 'voided')
            .toList()
          ..sort((a, b) => _dueMillis(b).compareTo(_dueMillis(a)));

        final unpaid = payments.where(paymentNeedsAction).toList()
          ..sort((a, b) => _dueMillis(a).compareTo(_dueMillis(b)));

        return ListView(
          padding: const EdgeInsets.all(22),
          children: [
            heading(
              'Payments',
              'Your monthly rent and payment history.',
            ),
            StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream:
                  stallsRef.where('vendorUid', isEqualTo: user.uid).snapshots(),
              builder: (context, stallSnap) {
                final hasStall = (stallSnap.data?.docs ?? []).isNotEmpty;

                return nextPaymentCard(
                  unpaid.isNotEmpty ? unpaid.first : null,
                  hasStall: hasStall,
                  hasHistory: payments.isNotEmpty,
                );
              },
            ),
            const SizedBox(height: 24),
            const Text(
              'PAYMENT HISTORY',
              style: TextStyle(
                color: marketOrange,
                fontSize: 11,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.3,
              ),
            ),
            const SizedBox(height: 12),
            if (payments.isEmpty)
              whiteCard(
                child: const SizedBox(
                  width: double.infinity,
                  child: Column(
                    children: [
                      Icon(
                        Icons.receipt_long_outlined,
                        color: marketOrange,
                        size: 44,
                      ),
                      SizedBox(height: 12),
                      Text(
                        'No payment records yet',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      SizedBox(height: 6),
                      Text(
                        'Your rent payments will appear here once Admin records them.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: marketGray, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              )
            else
              ...payments.map(paymentCard),
          ],
        );
      },
    );
  }

  Widget nextPaymentCard(
    Map<String, dynamic>? payment, {
    required bool hasStall,
    required bool hasHistory,
  }) {
    if (payment == null) {
      IconData icon;
      Color color;
      String title;
      String text;

      if (!hasStall && !hasHistory) {
        icon = Icons.storefront_outlined;
        color = marketOrange;
        title = 'No stall yet';
        text = 'Payments start after Admin approves your stall request.';
      } else if (!hasHistory) {
        icon = Icons.hourglass_empty_rounded;
        color = marketOrange;
        title = 'No payment due yet';
        text = 'Admin has not recorded your rent yet.';
      } else {
        icon = Icons.check_circle_rounded;
        color = marketGreen;
        title = 'You are all paid up';
        text = 'No payment is due right now.';
      }

      return whiteCard(
        child: Row(
          children: [
            Icon(icon, color: color, size: 34),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                      color: color,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    text,
                    style: const TextStyle(color: marketGray, fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final status = paymentStatus(payment);
    final overdue = status.toLowerCase() == 'overdue';
    final due = paymentDueDate(payment);

    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: overdue ? const Color(0xFFFEECEC) : marketDark,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'NEXT PAYMENT',
                  style: TextStyle(
                    color: overdue ? marketRed : const Color(0xFFFFB77F),
                    fontWeight: FontWeight.bold,
                    fontSize: 11,
                    letterSpacing: 1,
                  ),
                ),
              ),
              badge(status),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            '₱${payment['amount'] ?? 0}',
            style: TextStyle(
              color: overdue ? marketRed : Colors.white,
              fontSize: 32,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${formatMonth(payment['month'])}'
            '${(payment['stallId'] ?? '').toString().isNotEmpty ? ' · Stall ${payment['stallId']}' : ''}',
            style: TextStyle(
              color: overdue ? marketText : Colors.white70,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            due == null ? 'Due date not set' : 'Due on ${formatDate(due)}',
            style: TextStyle(
              color: overdue ? marketRed : const Color(0xFFFFB77F),
              fontWeight: FontWeight.bold,
              fontSize: 13,
            ),
          ),
        ],
      ),
    );
  }

  Widget paymentCard(Map<String, dynamic> payment) {
    final status = paymentStatus(payment);
    final due = paymentDueDate(payment);
    final paid = status.toLowerCase() == 'paid';

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: whiteCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    formatMonth(payment['month']),
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                badge(status),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '₱${payment['amount'] ?? 0}',
              style: const TextStyle(
                color: marketOrange,
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 14),
            detailLine('Stall', payment['stallId']),
            detailLine('Due Date', due == null ? null : formatDate(due)),
            if (paid) ...[
              detailLine('Paid On', formatDate(payment['paidAt'])),
              detailLine('Method', payment['method']),
              if ((payment['reference'] ?? '').toString().isNotEmpty)
                detailLine('Reference', payment['reference']),
            ],
          ],
        ),
      ),
    );
  }

  // ============================================================
  // REMINDER BELL  (messages sent by Admin)
  // ============================================================

  Widget reminderBell() {
    final user = currentUser;
    if (user == null) return const SizedBox.shrink();

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream:
          notificationsRef.where('vendorUid', isEqualTo: user.uid).snapshots(),
      builder: (context, snapshot) {
        final unread = (snapshot.data?.docs ?? [])
            .where((d) => d.data()['read'] != true)
            .length;

        return IconButton(
          tooltip: 'Notifications',
          onPressed: showReminders,
          icon: Badge(
            isLabelVisible: unread > 0,
            label: Text('$unread'),
            child: const Icon(
              Icons.notifications_none_rounded,
              color: marketDark,
            ),
          ),
        );
      },
    );
  }

  void showReminders() {
    final user = currentUser;
    if (user == null) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: marketCream,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.of(sheetContext).size.height * 0.7,
        child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: notificationsRef
              .where('vendorUid', isEqualTo: user.uid)
              .snapshots(),
          builder: (context, snapshot) {
            final docs = (snapshot.data?.docs ?? []).toList()
              ..sort((a, b) {
                final at = a.data()['createdAt'];
                final bt = b.data()['createdAt'];
                final am = at is Timestamp ? at.millisecondsSinceEpoch : 0;
                final bm = bt is Timestamp ? bt.millisecondsSinceEpoch : 0;
                return bm.compareTo(am);
              });

            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 18, 10, 6),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Notifications',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                            color: marketText,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(sheetContext),
                        icon: const Icon(
                          Icons.close_rounded,
                          color: marketDark,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: docs.isEmpty
                      ? const Center(
                          child: Text(
                            'No notifications yet',
                            style: TextStyle(color: marketGray),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.all(18),
                          itemCount: docs.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 10),
                          itemBuilder: (context, index) {
                            final doc = docs[index];
                            final d = doc.data();
                            final unread = d['read'] != true;
                            final overdue = (d['title'] ?? '')
                                .toString()
                                .toLowerCase()
                                .contains('overdue');
                            final color = overdue ? marketRed : marketOrange;

                            return InkWell(
                              borderRadius: BorderRadius.circular(16),
                              onTap: unread
                                  ? () async {
                                      try {
                                        await doc.reference
                                            .update({'read': true});
                                      } catch (_) {}
                                    }
                                  : null,
                              child: Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: unread
                                      ? Colors.white
                                      : Colors.white.withValues(alpha: 0.6),
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: unread
                                        ? color.withValues(alpha: 0.5)
                                        : const Color(0xFFEDE2D7),
                                  ),
                                ),
                                child: Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                  children: [
                                    Icon(
                                      overdue
                                          ? Icons.warning_amber_rounded
                                          : Icons
                                              .notifications_active_outlined,
                                      color: color,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            (d['title'] ?? 'Reminder')
                                                .toString(),
                                            style: TextStyle(
                                              color: color,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            (d['message'] ?? '').toString(),
                                            style: const TextStyle(
                                              color: marketText,
                                              fontSize: 13,
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          Text(
                                            formatDate(d['createdAt']),
                                            style: const TextStyle(
                                              color: marketGray,
                                              fontSize: 11,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (unread)
                                      const Padding(
                                        padding:
                                            EdgeInsets.only(left: 8, top: 4),
                                        child: CircleAvatar(
                                          radius: 5,
                                          backgroundColor: marketOrange,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  // ============================================================
  // PROFILE PHOTO
  // The photo is shrunk (400 x 400, compressed) and saved as text
  // inside the vendor's own record in Firestore (users/<uid>).
  // ============================================================

  ImageProvider? photoProvider(String base64Text) {
    if (base64Text.isEmpty) return null;

    try {
      return MemoryImage(base64Decode(base64Text));
    } catch (_) {
      return null;
    }
  }

  Widget vendorAvatar(String base64Text, {double radius = 20}) {
    final image = photoProvider(base64Text);

    return CircleAvatar(
      radius: radius,
      backgroundColor: const Color(0xFFFFE8D3),
      backgroundImage: image,
      child: image == null
          ? Icon(
              Icons.person_rounded,
              color: marketOrange,
              size: radius * 1.1,
            )
          : null,
    );
  }

  Widget profileAvatarPicker(String base64Text) {
    return GestureDetector(
      onTap: uploadingPhoto
          ? null
          : () => showPhotoOptions(base64Text.isNotEmpty),
      child: Stack(
        children: [
          vendorAvatar(base64Text, radius: 48),
          if (uploadingPhoto)
            Positioned.fill(
              child: Container(
                decoration: const BoxDecoration(
                  color: Colors.black38,
                  shape: BoxShape.circle,
                ),
                child: const Center(
                  child: SizedBox(
                    width: 26,
                    height: 26,
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: marketOrange,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
              ),
              child: const Icon(
                Icons.camera_alt_rounded,
                color: Colors.white,
                size: 16,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void showPhotoOptions(bool hasPhoto) {
    showModalBottomSheet(
      context: context,
      backgroundColor: marketCream,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!kIsWeb)
              ListTile(
                leading: const Icon(Icons.photo_camera_outlined,
                    color: marketDark),
                title: const Text(
                  'Take a photo',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  pickPhoto(ImageSource.camera);
                },
              ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined,
                  color: marketDark),
              title: const Text(
                'Choose from gallery',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              onTap: () {
                Navigator.pop(sheetContext);
                pickPhoto(ImageSource.gallery);
              },
            ),
            if (hasPhoto)
              ListTile(
                leading:
                    const Icon(Icons.delete_outline, color: marketRed),
                title: const Text(
                  'Remove photo',
                  style: TextStyle(
                    color: marketRed,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  removePhoto();
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> pickPhoto(ImageSource source) async {
    final user = currentUser;
    if (user == null) return;

    try {
      final picked = await ImagePicker().pickImage(
        source: source,
        maxWidth: 400,
        maxHeight: 400,
        imageQuality: 70,
      );

      if (picked == null) return; // the vendor cancelled

      if (mounted) setState(() => uploadingPhoto = true);

      final bytes = await picked.readAsBytes();

      if (bytes.length > 700 * 1024) {
        showMessage(
          'That photo is too large. Please choose a smaller one.',
          error: true,
        );
        return;
      }

      await userRef.update({
        'photoBase64': base64Encode(bytes),
        'photoUpdatedAt': FieldValue.serverTimestamp(),
      });

      showMessage('Profile photo updated.');
    } catch (e) {
      debugPrint('Profile photo error: $e');
      showMessage(
        'Unable to update your photo. Please try again.',
        error: true,
      );
    } finally {
      if (mounted) setState(() => uploadingPhoto = false);
    }
  }

  Future<void> removePhoto() async {
    try {
      await userRef.update({
        'photoBase64': FieldValue.delete(),
        'photoUpdatedAt': FieldValue.delete(),
      });

      showMessage('Profile photo removed.');
    } catch (e) {
      showMessage('Unable to remove your photo. Please try again.',
          error: true);
    }
  }

  // ============================================================
  // ERROR PANEL
  // ============================================================

  Widget errorPanel(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.error_outline,
              color: marketRed,
              size: 42,
            ),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 15),
            ElevatedButton.icon(
              onPressed: () => setState(() {}),
              icon: const Icon(Icons.refresh),
              label: const Text('Try Again'),
            ),
          ],
        ),
      ),
    );
  }

  // ============================================================
  // BOTTOM MENU
  // Tabs: Home, Stalls, Requests, Payments, More
  // More holds: My Stall, Profile, Log out
  // ============================================================

  // Bottom tab position -> page index
  static const List<int> _bottomTabs = [0, 1, 2, 4];

  Widget vendorBottomNav() {
    final position = _bottomTabs.indexOf(selectedPage);
    final selected = position == -1 ? 4 : position; // My Stall / Profile -> More

    return NavigationBar(
      height: 68,
      selectedIndex: selected,
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      indicatorColor: marketOrange.withValues(alpha: 0.18),
      onDestinationSelected: (i) {
        if (i == 4) {
          showMoreMenu();
        } else {
          changePage(_bottomTabs[i]);
        }
      },
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.home_outlined, color: marketGray),
          selectedIcon: Icon(Icons.home_rounded, color: marketOrange),
          label: 'Home',
        ),
        NavigationDestination(
          icon: Icon(Icons.map_outlined, color: marketGray),
          selectedIcon: Icon(Icons.map_rounded, color: marketOrange),
          label: 'Stalls',
        ),
        NavigationDestination(
          icon: Icon(Icons.receipt_long_outlined, color: marketGray),
          selectedIcon: Icon(Icons.receipt_long, color: marketOrange),
          label: 'Requests',
        ),
        NavigationDestination(
          icon: Icon(Icons.payments_outlined, color: marketGray),
          selectedIcon: Icon(Icons.payments, color: marketOrange),
          label: 'Payments',
        ),
        NavigationDestination(
          icon: Icon(Icons.more_horiz_rounded, color: marketGray),
          selectedIcon: Icon(Icons.more_horiz_rounded, color: marketOrange),
          label: 'More',
        ),
      ],
    );
  }

  void showMoreMenu() {
    showModalBottomSheet(
      context: context,
      backgroundColor: marketCream,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            moreTile(sheetContext, Icons.store_outlined, 'My Stall', 3),
            moreTile(
              sheetContext,
              Icons.person_outline_rounded,
              'Profile',
              5,
            ),
            const Divider(color: Color(0xFFEDE2D7), height: 8),
            ListTile(
              leading: const Icon(Icons.logout_rounded, color: marketRed),
              title: const Text(
                'Log out',
                style: TextStyle(
                  color: marketRed,
                  fontWeight: FontWeight.w700,
                ),
              ),
              onTap: () {
                Navigator.pop(sheetContext);
                confirmLogout();
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget moreTile(
    BuildContext sheetContext,
    IconData icon,
    String label,
    int page,
  ) {
    final active = selectedPage == page;

    return ListTile(
      leading: Icon(icon, color: active ? marketOrange : marketDark),
      title: Text(
        label,
        style: TextStyle(
          color: active ? marketOrange : marketText,
          fontWeight: FontWeight.w700,
        ),
      ),
      trailing: active
          ? const Icon(Icons.check_rounded, color: marketOrange)
          : null,
      onTap: () {
        Navigator.pop(sheetContext);
        changePage(page);
      },
    );
  }

  // ============================================================
  // MAIN BUILD
  // ============================================================

  @override
  Widget build(BuildContext context) {
    if (currentUser == null) {
      return const Scaffold(
        backgroundColor: marketCream,
        body: Center(child: Text('Please sign in again.')),
      );
    }

    final Widget page = selectedStall != null
        ? requestFormPage()
        : switch (selectedPage) {
            0 => dashboardPage(),
            1 => openStallsPage(),
            2 => myRequestsPage(),
            3 => myStallPage(),
            4 => paymentsPage(),
            5 => profilePage(),
            _ => dashboardPage(),
          };

    return Scaffold(
      backgroundColor: marketCream,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        backgroundColor: marketCream,
        surfaceTintColor: marketCream,
        elevation: 0,
        titleSpacing: 20,
        title: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: marketOrange,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.bar_chart_rounded,
                color: Colors.white,
                size: 21,
              ),
            ),
            const SizedBox(width: 10),
            const Text(
              'Market',
              style: TextStyle(
                color: marketDark,
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        actions: [
          reminderBell(),
          Container(
            margin: const EdgeInsets.symmetric(vertical: 12),
            padding: const EdgeInsets.symmetric(horizontal: 13),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFFE9DDD1)),
            ),
            alignment: Alignment.center,
            child: const Text(
              'Vendor',
              style: TextStyle(
                color: marketGray,
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: userRef.snapshots(),
              builder: (context, snapshot) {
                final photo =
                    snapshot.data?.data()?['photoBase64']?.toString() ?? '';

                return GestureDetector(
                  onTap: () => changePage(5),
                  child: vendorAvatar(photo, radius: 20),
                );
              },
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: page,
      ),
      bottomNavigationBar: vendorBottomNav(),
    );
  }
}