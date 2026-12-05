import 'dart:async';

import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import 'admin_payments_page.dart';
import 'move_out.dart';
import 'admin_vendor_applications_page.dart';

const _orange = Color(0xFFE8752A);
const _orangeDark = Color(0xFFBD5519);
const _cream = Color(0xFFFFF9F0);
const _creamDeep = Color(0xFFFFF1DE);
const _charcoal = Color(0xFF263238);
const _ink = Color(0xFF1F292D);
const _muted = Color(0xFF788187);
const _line = Color(0xFFEADFD3);
const _green = Color(0xFF2E8B62);
const _red = Color(0xFFC94F49);

class _Stall {
  _Stall({
    required this.id,
    required this.section,
    required this.type,
    required this.size,
    required this.price,
    this.status = 'Open',
    this.vendor = '',
  });

  String id, section, type, size, status, vendor;
  int price;
}

class _Request {
  _Request({
    required this.id,
    required this.vendorName,
    required this.email,
    required this.business,
    required this.businessType,
    required this.stallId,
    required this.date,
    this.status = 'Waiting for Admin',
    this.note = '',
    this.rejectReason = '',
  });

  String id, vendorName, email, business, businessType, stallId, date;
  String status, note, rejectReason;
}

// Default market layout: 15 stalls in 3 sections.
List<_Stall> _defaultStallList() => [
      _Stall(id: 'A1', section: 'Fish & Seafood', type: 'Standard Stall', size: '2m × 2m', price: 500),
      _Stall(id: 'A2', section: 'Fish & Seafood', type: 'Corner Stall', size: '2.5m × 2.5m', price: 650),
      _Stall(id: 'A3', section: 'Fish & Seafood', type: 'Food Stall', size: '3m × 3m', price: 700),
      _Stall(id: 'A4', section: 'Fish & Seafood', type: 'Wide Stall', size: '3m × 2.5m', price: 750),
      _Stall(id: 'A5', section: 'Fish & Seafood', type: 'Standard Stall', size: '2m × 2m', price: 500),
      _Stall(id: 'A6', section: 'Fish & Seafood', type: 'Standard Stall', size: '2m × 2m', price: 500),
      _Stall(id: 'A7', section: 'Fish & Seafood', type: 'Corner Stall', size: '2.5m × 2.5m', price: 650),
      _Stall(id: 'A8', section: 'Fish & Seafood', type: 'Wide Stall', size: '3m × 2.5m', price: 750),
      _Stall(id: 'A9', section: 'Fish & Seafood', type: 'Standard Stall', size: '2m × 2m', price: 500),
      _Stall(id: 'A10', section: 'Fish & Seafood', type: 'Corner Stall', size: '2.5m × 2.5m', price: 650),
      _Stall(id: 'B1', section: 'Meat & Poultry', type: 'Standard Stall', size: '2m × 2m', price: 500),
      _Stall(id: 'B2', section: 'Meat & Poultry', type: 'Corner Stall', size: '2.5m × 2.5m', price: 650),
      _Stall(id: 'B3', section: 'Meat & Poultry', type: 'Wide Stall', size: '3m × 2.5m', price: 750),
      _Stall(id: 'C1', section: 'Vegetables, Spices & Condiments', type: 'Food Stall', size: '3m × 3m', price: 700),
      _Stall(id: 'C2', section: 'Vegetables, Spices & Condiments', type: 'Standard Stall', size: '2m × 2m', price: 500),
    ];

class AdminDashboard extends StatefulWidget {
  const AdminDashboard({super.key});

  @override
  State<AdminDashboard> createState() => _AdminDashboardState();
}

class _AdminDashboardState extends State<AdminDashboard> {
  int _tab = 0;
  String _search = '';
  String _filter = 'All statuses';

  static const _titles = [
    'Dashboard',
    'See the Market',
    'Stalls',
    'Vendor Requests',
    'Payments',
    'Reports',
  ];

  static const _navIcons = [
    Icons.home_outlined,
    Icons.map_outlined,
    Icons.storefront_outlined,
    Icons.assignment_outlined,
    Icons.payments_outlined,
    Icons.show_chart_rounded,
  ];

  final List<_Stall> _stalls = _defaultStallList();

  final List<_Request> _requests = [];
  final List<Map<String, String>> _access = [];
  bool _loading = true;
  String? _loadError;
  int _firstSnapshots = 0;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _stallSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _requestSub;

  CollectionReference<Map<String, dynamic>> get _stallCollection =>
      FirebaseFirestore.instance.collection('stalls');
  CollectionReference<Map<String, dynamic>> get _requestCollection =>
      FirebaseFirestore.instance.collection('requests');

  int get _open => _stalls.where((s) => s.status == 'Open').length;
  int get _taken => _stalls.where((s) => s.status == 'Taken').length;
  int get _waiting => _stalls.where((s) => s.status == 'Waiting').length;
  int get _newRequests =>
      _requests.where((r) => r.status == 'Waiting for Admin').length;

  // Mobile app: always use the phone layout with the bottom menu.
  bool get _isWide => false;

  @override
  void initState() {
    super.initState();

    final user = FirebaseAuth.instance.currentUser;

    if (user != null) {
      _access.add({
        'name': user.displayName ?? 'Market Admin',
        'email': user.email ?? '',
        'role': 'Admin',
        'date': _today(),
      });
    }
    _prepareAndListen();
  }

  Future<void> _prepareAndListen() async {
    try {
      final existing = await _stallCollection.get();
      if (existing.docs.isEmpty) {
        final batch = FirebaseFirestore.instance.batch();
        for (final stall in _stalls) {
          batch.set(_stallCollection.doc(stall.id), _stallData(stall));
        }
        batch.set(_layoutMarker, {'appliedAt': FieldValue.serverTimestamp()});
        await batch.commit();
      } else {
        await _applyStallLayout(existing);
      }
    } catch (e) {
      if (mounted) setState(() => _loadError = 'Could not prepare stalls. Check Firestore permissions.');
    }
    if (mounted) _listenToMarketData();
  }

  DocumentReference<Map<String, dynamic>> get _layoutMarker =>
      FirebaseFirestore.instance.collection('settings').doc('stall_layout_v2');

  Map<String, dynamic> _stallData(_Stall stall) => {
        'stallId': stall.id,
        'section': stall.section,
        'type': stall.type,
        'size': stall.size,
        'price': stall.price,
        'status': stall.status,
        'vendorName': stall.vendor,
      };

  // Runs ONCE: puts the stalls into the new layout
  // (10 Fish & Seafood, 3 Meat & Poultry, 2 Vegetables, Spices & Condiments).
  // Existing stalls keep their status and vendor; only the section changes.
  // Missing stalls are added. The old extra stall C3 is removed only if it
  // is still open with no vendor.
  Future<void> _applyStallLayout(
    QuerySnapshot<Map<String, dynamic>> existing,
  ) async {
    try {
      final done = await _layoutMarker.get();
      if (done.exists) return;

      final byId = {for (final d in existing.docs) d.id: d};
      final batch = FirebaseFirestore.instance.batch();

      for (final stall in _defaultStallList()) {
        final doc = byId[stall.id];
        if (doc == null) {
          batch.set(_stallCollection.doc(stall.id), _stallData(stall));
        } else {
          batch.update(doc.reference, {'section': stall.section});
        }
      }

      final extra = byId['C3'];
      if (extra != null) {
        final d = extra.data();
        final status = (d['status'] ?? 'Open').toString().toLowerCase();
        final hasVendor =
            (d['vendorUid'] ?? '').toString().isNotEmpty ||
                (d['pendingVendorUid'] ?? '').toString().isNotEmpty;
        if (status == 'open' && !hasVendor) {
          batch.delete(extra.reference);
        }
      }

      batch.set(_layoutMarker, {'appliedAt': FieldValue.serverTimestamp()});
      await batch.commit();
    } catch (e) {
      debugPrint('Stall layout update skipped: $e');
    }
  }

  // Sort stall numbers naturally: A1, A2 ... A10, B1 ...
  int _compareStallIds(String a, String b) {
    final la = a.isEmpty ? '' : a[0];
    final lb = b.isEmpty ? '' : b[0];
    if (la != lb) return la.compareTo(lb);
    final na = int.tryParse(a.length > 1 ? a.substring(1) : '') ?? 0;
    final nb = int.tryParse(b.length > 1 ? b.substring(1) : '') ?? 0;
    return na.compareTo(nb);
  }

  @override
  void dispose() {
    _stallSub?.cancel();
    _requestSub?.cancel();
    super.dispose();
  }

  void _listenToMarketData() {
    _stallSub = _stallCollection.snapshots().listen((snapshot) {
      if (!mounted) return;
      final loaded = snapshot.docs.map((doc) {
        final d = doc.data();
        final rawStallStatus = (d['status'] ?? 'Open').toString();
        final normalizedStallStatus = rawStallStatus.toLowerCase() == 'pending'
            ? 'Waiting'
            : rawStallStatus;
        return _Stall(
          id: (d['stallId'] ?? d['id'] ?? doc.id).toString(),
          section: (d['section'] ?? '').toString(),
          type: (d['type'] ?? d['stallType'] ?? 'Standard Stall').toString(),
          size: (d['size'] ?? '').toString(),
          price: (d['price'] is num) ? (d['price'] as num).toInt() :
              int.tryParse('${d['price'] ?? 0}') ?? 0,
          status: normalizedStallStatus,
          vendor: (d['vendorName'] ?? d['vendor'] ?? '').toString(),
        );
      }).toList();
      loaded.sort((a, b) => _compareStallIds(a.id, b.id));
      setState(() {
        _stalls
          ..clear()
          ..addAll(loaded);
        _snapshotLoaded();
      });
    }, onError: (Object error) {
      if (!mounted) return;
      setState(() {
        _loadError = 'Could not load stalls. Check your internet and Firestore rules.';
        _snapshotLoaded();
      });
    });

    _requestSub = _requestCollection.snapshots().listen((snapshot) {
      if (!mounted) return;
      final loaded = snapshot.docs.map((doc) {
        final d = doc.data();
        final rawDate = d['date'] ?? d['createdAt'];
        DateTime? dateTime;
        if (rawDate is Timestamp) dateTime = rawDate.toDate();
        if (rawDate is DateTime) dateTime = rawDate;
        final statusRaw = (d['status'] ?? 'Pending').toString();
        final status = statusRaw.toLowerCase() == 'pending' ||
                statusRaw.toLowerCase() == 'waiting'
            ? 'Waiting for Admin'
            : statusRaw;
        return _Request(
          id: doc.id,
          vendorName: (d['vendorName'] ?? d['fullName'] ?? 'Vendor').toString(),
          email: (d['email'] ?? '').toString(),
          business: (d['business'] ?? d['businessName'] ?? '').toString(),
          businessType: (d['businessType'] ?? '').toString(),
          stallId: (d['stallId'] ?? '').toString(),
          date: dateTime == null ? _today() :
              '${dateTime.month}/${dateTime.day}/${dateTime.year}',
          status: status,
          note: (d['note'] ?? '').toString(),
          rejectReason: (d['rejectReason'] ?? '').toString(),
        );
      }).toList();
      loaded.sort((a, b) => b.date.compareTo(a.date));
      setState(() {
        _requests
          ..clear()
          ..addAll(loaded);
        _snapshotLoaded();
      });
    }, onError: (Object error) {
      if (!mounted) return;
      setState(() {
        _loadError = 'Could not load vendor requests. Check your internet and Firestore rules.';
        _snapshotLoaded();
      });
    });
  }

  void _snapshotLoaded() {
    _firstSnapshots++;
    if (_firstSnapshots >= 2) _loading = false;
  }

  String _today() {
    final d = DateTime.now();
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    return '${months[d.month - 1]} ${d.day}, ${d.year}';
  }

  void _toast(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // LOGOUT

  Future<void> _logout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFFF9E7DF),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
        ),
        titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
        contentPadding: const EdgeInsets.symmetric(horizontal: 24),
        actionsPadding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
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
            onPressed: () => Navigator.of(ctx).pop(false),
            style: TextButton.styleFrom(foregroundColor: _orange),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFFFF5F0),
              foregroundColor: _orange,
              elevation: 1,
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(
                horizontal: 24,
                vertical: 12,
              ),
            ),
            child: const Text('Log out'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      await FirebaseAuth.instance.signOut();
      // AuthGate listens to authStateChanges() and returns to the login page.
    } catch (e) {
      _toast('Unable to log out. Please try again.');
    }
  }

  // Saved value stays 'Taken'; only the label on screen changes.
  String _label(String status) => status == 'Taken' ? 'Occupied' : status;

  Color _statusColor(String status) {
    if (status == 'Open' ||
        status == 'Approved' ||
        status == 'Stall Assigned') {
      return _green;
    }

    if (status == 'Taken' || status == 'Rejected') {
      return _red;
    }

    return _orange;
  }

  String _money(int amount) => '₱$amount/month';

  void _go(int index) {
    if (!mounted) return;
    setState(() => _tab = index);
  }

  // ------------------------------------------------------------------
  // MAIN BUILD
  // Wide screens (>= 840px): left sidebar.
  // Phones: bottom navigation menu.
  // ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // Mobile app: always use the phone layout with the bottom menu.
        const wide = false;

        // Only build the page currently selected.
        final Widget content = _loading
            ? const Center(child: CircularProgressIndicator(color: _orange))
            : (_loadError != null && _stalls.isEmpty && _requests.isEmpty)
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.cloud_off_outlined, size: 42, color: _muted),
                          const SizedBox(height: 12),
                          Text(_loadError!, textAlign: TextAlign.center),
                          const SizedBox(height: 12),
                          ElevatedButton(onPressed: () {
                            setState(() { _loading = true; _loadError = null; _firstSnapshots = 0; });
                            _stallSub?.cancel(); _requestSub?.cancel(); _prepareAndListen();
                          }, child: const Text('Try again')),
                        ],
                      ),
                    ),
                  )
                : _currentPage();

        if (wide) {
          return Scaffold(
            backgroundColor: _cream,
            body: Row(
              children: [
                _sidebar(),
                Expanded(
                  child: Column(
                    children: [
                      _topBar(),
                      Expanded(child: content),
                    ],
                  ),
                ),
              ],
            ),
          );
        }

        // PHONE LAYOUT: top bar + page + bottom menu
        return Scaffold(
          backgroundColor: _cream,
          appBar: AppBar(
            automaticallyImplyLeading: false,
            backgroundColor: _cream,
            elevation: 0,
            titleSpacing: 20,
            title: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: _orange,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: const Icon(
                    Icons.bar_chart_rounded,
                    color: Colors.white,
                    size: 23,
                  ),
                ),
                const SizedBox(width: 10),
                const Text(
                  'Market',
                  style: TextStyle(
                    color: _ink,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            actions: [
              _adminBell(),
              IconButton(
                tooltip: 'Log out',
                onPressed: _logout,
                icon: const Icon(
                  Icons.logout_rounded,
                  color: _charcoal,
                ),
              ),
              const SizedBox(width: 8),
            ],
          ),
          body: SafeArea(
            top: false,
            child: content,
          ),
          bottomNavigationBar: _bottomNav(),
        );
      },
    );
  }

  // ------------------------------------------------------------------
  // ADMIN BELL: pending stall requests and move-out requests
  // ------------------------------------------------------------------

  late final Stream<QuerySnapshot<Map<String, dynamic>>> _moveOutStream =
      FirebaseFirestore.instance
          .collection('move_out_requests')
          .where('status', isEqualTo: 'pending')
          .snapshots();

  // Vendors waiting for admin approval (shown in More > Vendor Applications).
  late final Stream<QuerySnapshot<Map<String, dynamic>>>
      _pendingVendorsStream = FirebaseFirestore.instance
          .collection('users')
          .where('role', isEqualTo: 'vendor')
          .where('status', isEqualTo: 'pending')
          .snapshots();

  Widget _adminBell() {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _moveOutStream,
      builder: (context, snapshot) {
        final moveOuts = snapshot.data?.docs ?? [];
        final count = _newRequests + moveOuts.length;

        return IconButton(
          tooltip: 'Notifications',
          onPressed: () => _showNotifications(moveOuts),
          icon: Badge(
            isLabelVisible: count > 0,
            label: Text('$count'),
            child: const Icon(
              Icons.notifications_none_rounded,
              color: _charcoal,
            ),
          ),
        );
      },
    );
  }

  void _showNotifications(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> moveOuts,
  ) {
    final pending =
        _requests.where((r) => r.status == 'Waiting for Admin').toList();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _cream,
      showDragHandle: true,
      builder: (ctx) => SizedBox(
        height: MediaQuery.of(ctx).size.height * 0.7,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Notifications',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: _ink,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.close_rounded, color: _charcoal),
                ),
              ],
            ),
            if (pending.isEmpty && moveOuts.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 30),
                child: Center(
                  child: Text(
                    'No new notifications',
                    style: TextStyle(color: _muted),
                  ),
                ),
              ),
            ...pending.map(
              (r) => Card(
                child: ListTile(
                  leading: const Icon(Icons.assignment_outlined,
                      color: _orange),
                  title: const Text('New stall request'),
                  subtitle: Text('${r.vendorName} · Stall ${r.stallId}'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _showRequest(r);
                  },
                ),
              ),
            ),
            ...moveOuts.map(
              (d) => Card(
                child: ListTile(
                  leading: const Icon(Icons.exit_to_app_rounded, color: _red),
                  title: const Text('New move-out request'),
                  subtitle: Text('${d.data()['stallName'] ?? ''}'),
                  onTap: () {
                    Navigator.pop(ctx);
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const AdminMoveOutPage(),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Builds only the selected page.
  Widget _currentPage() {
    switch (_tab) {
      case 0:
        return _dashboardPage();
      case 1:
        return _marketPage();
      case 2:
        return _stallsPage();
      case 3:
        return _requestsPage();
      case 4:
        return _page(
          'Payments',
          'Create rent records, mark payments, and send reminders.',
          const AdminPaymentsPage(),
        );
      case 5:
        return _reportsPage();
      default:
        return _dashboardPage();
    }
  }

  // ------------------------------------------------------------------
  // BOTTOM MENU (phone)
  // ------------------------------------------------------------------

  // Bottom tabs -> page index. 'More' holds See the Market, Reports, Log out.
  static const _bottomTabs = [0, 2, 3, 4];

  Widget _bottomNav() {
    final pos = _bottomTabs.indexOf(_tab);
    final selected = pos == -1 ? 4 : pos; // See the Market / Reports -> More

    return NavigationBar(
      height: 68,
      selectedIndex: selected,
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      indicatorColor: _orange.withValues(alpha: .18),
      onDestinationSelected: (i) {
        if (i == 4) {
          _showMore();
        } else {
          _go(_bottomTabs[i]);
        }
      },
      destinations: [
        const NavigationDestination(
          icon: Icon(Icons.home_outlined, color: _muted),
          selectedIcon: Icon(Icons.home_rounded, color: _orangeDark),
          label: 'Home',
        ),
        const NavigationDestination(
          icon: Icon(Icons.storefront_outlined, color: _muted),
          selectedIcon: Icon(Icons.storefront, color: _orangeDark),
          label: 'Stalls',
        ),
        NavigationDestination(
          // Red number = stall requests waiting for Admin.
          icon: Badge(
            isLabelVisible: _newRequests > 0,
            label: Text('$_newRequests'),
            child: const Icon(Icons.assignment_outlined, color: _muted),
          ),
          selectedIcon: Badge(
            isLabelVisible: _newRequests > 0,
            label: Text('$_newRequests'),
            child: const Icon(Icons.assignment, color: _orangeDark),
          ),
          label: 'Requests',
        ),
        const NavigationDestination(
          icon: Icon(Icons.payments_outlined, color: _muted),
          selectedIcon: Icon(Icons.payments, color: _orangeDark),
          label: 'Payments',
        ),
        const NavigationDestination(
          icon: Icon(Icons.more_horiz_rounded, color: _muted),
          selectedIcon: Icon(Icons.more_horiz_rounded, color: _orangeDark),
          label: 'More',
        ),
      ],
    );
  }

  void _showMore() {
    showModalBottomSheet(
      context: context,
      backgroundColor: _cream,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _moreTile(ctx, Icons.map_outlined, 'See the Market', 1),
            _moreTile(ctx, Icons.show_chart_rounded, 'Reports', 5),
            ListTile(
              leading: const Icon(Icons.exit_to_app_rounded, color: _charcoal),
              title: const Text(
                'Move-out Requests',
                style: TextStyle(color: _ink, fontWeight: FontWeight.w700),
              ),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const AdminMoveOutPage(),
                  ),
                );
              },
            ),
            // NEW: vendor approval page (red number = vendors waiting).
            StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: _pendingVendorsStream,
              builder: (context, snap) {
                final pendingCount = snap.data?.docs.length ?? 0;
                return ListTile(
                  leading: Badge(
                    isLabelVisible: pendingCount > 0,
                    label: Text('$pendingCount'),
                    child: const Icon(Icons.verified_user_outlined,
                        color: _charcoal),
                  ),
                  title: const Text(
                    'Vendor Applications',
                    style:
                        TextStyle(color: _ink, fontWeight: FontWeight.w700),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const AdminVendorApplicationsPage(),
                      ),
                    );
                  },
                );
              },
            ),
            const Divider(color: _line, height: 8),
            ListTile(
              leading: const Icon(Icons.logout_rounded, color: _red),
              title: const Text(
                'Log out',
                style: TextStyle(color: _red, fontWeight: FontWeight.w700),
              ),
              onTap: () {
                Navigator.pop(ctx);
                _logout();
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _moreTile(BuildContext ctx, IconData icon, String label, int page) {
    final active = _tab == page;
    return ListTile(
      leading: Icon(icon, color: active ? _orangeDark : _charcoal),
      title: Text(
        label,
        style: TextStyle(
          color: active ? _orangeDark : _ink,
          fontWeight: FontWeight.w700,
        ),
      ),
      trailing: active
          ? const Icon(Icons.check_rounded, color: _orangeDark)
          : null,
      onTap: () {
        Navigator.pop(ctx);
        _go(page);
      },
    );
  }

  // ------------------------------------------------------------------
  // SIDEBAR (wide screens)
  // ------------------------------------------------------------------

  Widget _sidebar() {
    return Container(
      width: 258,
      color: _charcoal,
      padding: const EdgeInsets.fromLTRB(16, 22, 16, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: _orange,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.bar_chart_rounded,
                    color: Colors.white,
                    size: 25,
                  ),
                ),
                const SizedBox(width: 12),
                const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Market',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      'Stall management',
                      style: TextStyle(
                        color: Color(0xFF9FB0B8),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 34),

          const Padding(
            padding: EdgeInsets.only(left: 12, bottom: 12),
            child: Text(
              'ADMIN WORKSPACE',
              style: TextStyle(
                color: Color(0xFF8CA0A9),
                fontSize: 11,
                letterSpacing: 1.3,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),

          for (var i = 0; i < _titles.length; i++)
            _navItem(i),

          const Spacer(),

          _navAction(Icons.logout_rounded, 'Log out', _logout),
        ],
      ),
    );
  }

  Widget _navItem(int i) {
    final active = _tab == i;

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _go(i),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 14,
            ),
            decoration: BoxDecoration(
              color: active ? _orange : Colors.transparent,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Icon(
                  _navIcons[i],
                  size: 20,
                  color: active
                      ? Colors.white
                      : const Color(0xFFB4C0C6),
                ),
                const SizedBox(width: 12),
                Text(
                  _titles[i],
                  style: TextStyle(
                    color: active
                        ? Colors.white
                        : const Color(0xFFB4C0C6),
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _navAction(
    IconData icon,
    String label,
    VoidCallback onTap,
  ) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 14,
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: const Color(0xFFB4C0C6),
              ),
              const SizedBox(width: 12),
              Text(
                label,
                style: const TextStyle(
                  color: Color(0xFFB4C0C6),
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _topBar() {
    return Container(
      height: 62,
      padding: const EdgeInsets.symmetric(horizontal: 28),
      decoration: BoxDecoration(
        color: _cream,
        border: Border(
          bottom: BorderSide(color: _line.withValues(alpha: .7)),
        ),
      ),
      child: Row(
        children: [
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'ADMIN',
                style: TextStyle(
                  color: _orangeDark,
                  fontSize: 10,
                  letterSpacing: 1.2,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                _titles[_tab],
                style: const TextStyle(
                  color: _ink,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 6,
            ),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: _line),
            ),
            child: const Text(
              'Admin',
              style: TextStyle(
                color: _muted,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 12),
          PopupMenuButton<String>(
            tooltip: 'Account',
            onSelected: (_) => _logout(),
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'logout',
                child: Text('Log out'),
              ),
            ],
            child: const CircleAvatar(
              radius: 19,
              backgroundColor: _creamDeep,
              child: Icon(
                Icons.person_outline,
                color: _ink,
                size: 20,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------------
  // SHARED BUILDING BLOCKS
  // ------------------------------------------------------------------

  Widget _page(String title, String subtitle, Widget child) {
    final wide = _isWide;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        wide ? 32 : 20,
        wide ? 40 : 14,
        wide ? 32 : 20,
        28,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'MARKET WORKSPACE',
                style: TextStyle(
                  color: _orangeDark,
                  fontSize: 11,
                  letterSpacing: 1.4,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 7),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        fontSize: wide ? 40 : 30,
                        height: 1.1,
                        letterSpacing: -1,
                        fontWeight: FontWeight.w800,
                        color: _ink,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close page and return to Dashboard',
                    onPressed: () => _go(0),
                    icon: const Icon(Icons.close_rounded, color: _charcoal),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                subtitle,
                style: const TextStyle(
                  color: _muted,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 26),
              if (_loadError != null) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(color: const Color(0xFFFFECEE), borderRadius: BorderRadius.circular(12)),
                  child: Text(_loadError!, style: const TextStyle(color: _red)),
                ),
              ],
              child,
            ],
          ),
        ),
      ),
    );
  }

  Widget _card({
    required Widget child,
    EdgeInsets padding = const EdgeInsets.all(17),
  }) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _line.withValues(alpha: .65)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF372D23).withValues(alpha: .04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: child,
    );
  }

  Widget _sectionTitle(
    String title, {
    String? subtitle,
    Widget? trailing,
  }) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: _ink,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 12,
                    color: _muted,
                  ),
                ),
              ],
            ],
          ),
        ),
        ?trailing,
      ],
    );
  }

  Widget _badge(String status) {
    final color = _statusColor(status);

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: 10,
        vertical: 6,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(30),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            _label(status),
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Widget _stat(
    String title,
    String value,
    String caption,
    IconData icon,
    Color color,
  ) {
    Color bg = Colors.white;
    Color border = _line;
    Color chipBg = const Color(0xFFFFEBD9);
    Color iconColor = _orange;
    Color valueColor = _ink;

    if (color == _green) {
      bg = const Color(0xFFE9F6EE);
      border = const Color(0xFFCDE8D8);
      chipBg = Colors.white;
      iconColor = _green;
      valueColor = _green;
    } else if (color == _red) {
      bg = const Color(0xFFFFECEE);
      border = const Color(0xFFF6D0D3);
      chipBg = Colors.white;
      iconColor = _red;
      valueColor = _red;
    } else if (color == _orange) {
      bg = const Color(0xFFFFEFE1);
      border = const Color(0xFFF5D9BE);
      chipBg = Colors.white;
      iconColor = _orange;
      valueColor = _orangeDark;
    }

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: _muted,
                    fontSize: 13,
                  ),
                ),
              ),
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: chipBg,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: iconColor, size: 18),
              ),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                value,
                style: TextStyle(
                  fontSize: 38,
                  height: 1,
                  letterSpacing: -1,
                  fontWeight: FontWeight.w800,
                  color: valueColor,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                caption,
                style: const TextStyle(
                  fontSize: 12,
                  color: _muted,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statGrid(List<Widget> children) {
    final wide = _isWide;

    return GridView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: wide ? 4 : 2,
        crossAxisSpacing: 14,
        mainAxisSpacing: 14,
        mainAxisExtent: 144,
      ),
      children: children,
    );
  }

  // ------------------------------------------------------------------
  // DASHBOARD
  // ------------------------------------------------------------------

  Widget _dashboardPage() {
    final openStalls =
        _stalls.where((s) => s.status == 'Open').take(4).toList();

    final pending = _requests
        .where((r) => r.status == 'Waiting for Admin')
        .take(3)
        .toList();

    return _page(
      'Dashboard',
      'See the stalls and requests that need your attention.',
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _statGrid([
            _stat('Total Stalls', '${_stalls.length}',
                'Across the market', Icons.map_outlined, _charcoal),
            _stat('Open Stalls', '$_open',
                'Ready to choose', Icons.check_rounded, _green),
            _stat('Occupied Stalls', '$_taken',
                'Already assigned', Icons.storefront_outlined, _red),
            _stat('New Requests', '$_newRequests',
                'Waiting for you', Icons.assignment_outlined, _orange),
          ]),
          const SizedBox(height: 18),
          _startHereCard(),
          const SizedBox(height: 17),

          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionTitle(
                  'Access Records',
                  subtitle: 'People using Market',
                ),
                const SizedBox(height: 5),
                const Text(
                  'Every successful Admin and Vendor sign-in is kept here.',
                  style: TextStyle(color: _muted, fontSize: 12),
                ),
                const SizedBox(height: 13),
                if (_access.isEmpty)
                  const Text(
                    'No sign-ins recorded yet\nSuccessful dashboard sign-ins will appear here.',
                    style: TextStyle(color: _muted, height: 1.6),
                  )
                else
                  ..._access.take(8).map(
                    (a) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        backgroundColor: _creamDeep,
                        child: Text(
                          (a['name'] ?? 'M').isNotEmpty
                              ? (a['name'] ?? 'M')[0].toUpperCase()
                              : 'M',
                          style: const TextStyle(
                            color: _orangeDark,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      title: Text(
                        a['name'] ?? 'User',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text('${a['email']} · ${a['role']}'),
                      trailing: Text(
                        a['date'] ?? '',
                        style: const TextStyle(
                          fontSize: 10,
                          color: _muted,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),

          const SizedBox(height: 17),

          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionTitle(
                  'Open Stalls',
                  subtitle: 'Spaces that can be chosen now.',
                  trailing: TextButton(
                    onPressed: () => _go(1),
                    child: const Text('See the Market'),
                  ),
                ),
                const SizedBox(height: 8),
                if (openStalls.isEmpty)
                  const Text(
                    'All stalls are occupied',
                    style: TextStyle(color: _muted),
                  )
                else
                  ...openStalls.map((s) => _compactStall(s)),
              ],
            ),
          ),

          const SizedBox(height: 17),

          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionTitle(
                  'New Requests',
                  subtitle: 'The latest vendor requests.',
                  trailing: TextButton(
                    onPressed: () => _go(3),
                    child: const Text('View all'),
                  ),
                ),
                const SizedBox(height: 8),
                if (pending.isEmpty)
                  const Text(
                    'No new requests\nVendor requests will appear here when someone chooses a stall.',
                    style: TextStyle(color: _muted, height: 1.6),
                  )
                else
                  ...pending.map(
                    (r) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        backgroundColor: _creamDeep,
                        child: Text(_initials(r.vendorName)),
                      ),
                      title: Text(
                        r.business,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text(
                        '${r.vendorName} · Stall ${r.stallId}',
                      ),
                      trailing: _badge(r.status),
                      onTap: () => _showRequest(r),
                    ),
                  ),
              ],
            ),
          ),

          const SizedBox(height: 17),
          _mapCard(compact: true),
        ],
      ),
    );
  }

  Widget _startHereCard() {
    return _card(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'A SIMPLE START',
            style: TextStyle(
              color: _orangeDark,
              fontSize: 11,
              letterSpacing: 1.4,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Start Here',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: _ink,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Three small steps keep the market moving.',
            style: TextStyle(color: _muted, fontSize: 13),
          ),
          const SizedBox(height: 18),

          LayoutBuilder(
            builder: (context, c) {
              final cards = [
                _actionCard(
                  Icons.add_rounded,
                  'Add a Stall',
                  'Add a space that Vendors can choose.',
                  _orange,
                  const Color(0xFFFFEBD9),
                  () => _go(2),
                ),
                _actionCard(
                  Icons.assignment_outlined,
                  'Check Requests',
                  'See who wants a stall.',
                  _orangeDark,
                  const Color(0xFFFFEBD9),
                  () => _go(3),
                ),
                _actionCard(
                  Icons.check_rounded,
                  'Choose a Vendor',
                  'Approve a request and assign a stall.',
                  _green,
                  const Color(0xFFE3F3EA),
                  () => _go(3),
                ),
              ];

              if (c.maxWidth >= 640) {
                // IntrinsicHeight is required: a Row with "stretch" inside
                // a scrolling page has unbounded height and would crash the
                // layout (blank screen) on wide / full-screen windows.
                return IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < cards.length; i++) ...[
                        Expanded(child: cards[i]),
                        if (i != cards.length - 1)
                          const SizedBox(width: 12),
                      ],
                    ],
                  ),
                );
              }

              return Column(
                children: [
                  for (var i = 0; i < cards.length; i++) ...[
                    cards[i],
                    if (i != cards.length - 1)
                      const SizedBox(height: 10),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _actionCard(
    IconData icon,
    String title,
    String desc,
    Color iconColor,
    Color iconBg,
    VoidCallback onTap,
  ) {
    return Material(
      color: const Color(0xFFFFF8EE),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _line),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: iconBg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: iconColor, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: _ink,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      desc,
                      style: const TextStyle(
                        color: _muted,
                        fontSize: 11.5,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              const Icon(
                Icons.arrow_forward_rounded,
                color: _muted,
                size: 18,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _compactStall(_Stall s) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Container(
        width: 42,
        height: 42,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: _green.withValues(alpha: .10),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Text(
          s.id,
          style: const TextStyle(
            color: _green,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      title: Text(
        'Stall ${s.id}',
        style: const TextStyle(fontWeight: FontWeight.bold),
      ),
      subtitle: Text(
        '${s.section} · ${s.type} · ${s.size} · ${_money(s.price)}',
      ),
      trailing: TextButton(
        onPressed: () => _showStall(s),
        child: const Text('View'),
      ),
    );
  }

  Widget _mapCard({bool compact = false}) {
    final sections = [
      'Fish & Seafood',
      'Meat & Poultry',
      'Vegetables, Spices & Condiments',
    ];

    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'LOCATION VIEW',
            style: TextStyle(
              color: _orange,
              fontSize: 10,
              letterSpacing: 1.3,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 5),
          _sectionTitle(
            'Stall Map',
            subtitle: 'Tap a stall to see what is happening there.',
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              _legend('Open', _green),
              _legend('Occupied', _red),
              _legend('Waiting', _orange),
            ],
          ),
          const SizedBox(height: 15),

          ...sections.map((section) {
            final list =
                _stalls.where((s) => s.section == section).toList();

            return Padding(
              padding: const EdgeInsets.only(bottom: 13),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$section (${list.length} stalls)',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: _ink,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 9,
                    runSpacing: 9,
                    children: list.map((s) {
                      return InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => _showStall(s),
                        child: Container(
                          width: compact ? 55 : 65,
                          height: compact ? 48 : 58,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: _statusColor(s.status),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            s.id,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            );
          }),

          const Divider(color: _line),
          Text(
            'Stall Summary  ·  Total ${_stalls.length}  ·  Open $_open  ·  Occupied $_taken  ·  Waiting $_waiting',
            style: const TextStyle(
              color: _muted,
              fontSize: 12,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _legend(String label, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: const TextStyle(color: _muted, fontSize: 11),
        ),
      ],
    );
  }

  // ------------------------------------------------------------------
  // SEE THE MARKET
  // ------------------------------------------------------------------

  Widget _marketPage() {
    return _page(
      'See the Market',
      'Know the market in one look.',
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _mapCard(),
          const SizedBox(height: 17),

          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionTitle(
                  'Occupancy Summary',
                  subtitle: 'Understand each stall status.',
                ),
                const SizedBox(height: 12),
                _summaryRow(
                  'Open',
                  _open,
                  'Green means the stall is open for a new vendor.',
                  _green,
                ),
                _summaryRow(
                  'Waiting',
                  _waiting,
                  'Orange means a stall is waiting for review.',
                  _orange,
                ),
                _summaryRow(
                  'Occupied',
                  _taken,
                  'Red means a vendor has been assigned.',
                  _red,
                ),
              ],
            ),
          ),

          const SizedBox(height: 17),

          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionTitle('Monthly price list'),
                const SizedBox(height: 12),
                _priceRow('Standard Stall', 500),
                _priceRow('Corner Stall', 650),
                _priceRow('Food Stall', 700),
                _priceRow('Wide Stall', 750),
              ],
            ),
          ),

          const SizedBox(height: 17),

          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionTitle(
                  'Full stall details',
                  subtitle: 'Use this list when you need the full detail.',
                ),
                const SizedBox(height: 10),
                ..._stalls.map((s) => _compactStall(s)),
                const SizedBox(height: 8),
                _primaryButton(
                  'Manage Stalls',
                  () => _go(2),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _summaryRow(
    String label,
    int count,
    String desc,
    Color color,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 13),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 10,
            height: 10,
            margin: const EdgeInsets.only(top: 4),
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$label · $count',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                Text(
                  desc,
                  style: const TextStyle(
                    color: _muted,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _priceRow(String name, int price) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              name,
              style: const TextStyle(color: _ink),
            ),
          ),
          Text(
            _money(price),
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              color: _charcoal,
            ),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------------
  // STALLS
  // ------------------------------------------------------------------

  List<_Stall> get _filteredStalls {
    return _stalls.where((s) {
      final q = _search.toLowerCase();

      final matches =
          s.id.toLowerCase().contains(q) ||
          s.section.toLowerCase().contains(q) ||
          s.type.toLowerCase().contains(q) ||
          s.vendor.toLowerCase().contains(q);

      return matches &&
          (_filter == 'All statuses' || s.status == _filter);
    }).toList();
  }

  Widget _stallsPage() {
    final list = _filteredStalls;

    return _page(
      'Stalls',
      'View and manage all market stalls.',
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _primaryButton('+ Add a Stall', () => _stallForm()),
          const SizedBox(height: 15),

          _card(
            child: Column(
              children: [
                TextField(
                  decoration: InputDecoration(
                    hintText: 'Search by stall, section, or vendor',
                    prefixIcon: const Icon(Icons.search),
                    filled: true,
                    fillColor: _cream,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(13),
                      borderSide: BorderSide.none,
                    ),
                  ),
                  onChanged: (v) => setState(() => _search = v),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _filter,
                  decoration: InputDecoration(
                    labelText: 'Status',
                    filled: true,
                    fillColor: _cream,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(13),
                      borderSide: BorderSide.none,
                    ),
                  ),
                  items: [
                    'All statuses',
                    'Open',
                    'Taken',
                    'Waiting',
                  ].map(
                    (v) => DropdownMenuItem(
                      value: v,
                      child: Text(_label(v)),
                    ),
                  ).toList(),
                  onChanged: (v) {
                    setState(() => _filter = v ?? 'All statuses');
                  },
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '${list.length} stalls shown',
                    style: const TextStyle(
                      color: _muted,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),

          if (list.isEmpty)
            _card(
              child: const Text(
                'No stalls found\nTry another search or clear the filter.',
                style: TextStyle(color: _muted, height: 1.6),
              ),
            )
          else
            ...list.map(
              (s) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _card(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: _creamDeep,
                              borderRadius: BorderRadius.circular(11),
                            ),
                            child: Text(
                              s.id.substring(0, 1),
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                color: _orangeDark,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Stall ${s.id}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 16,
                                  ),
                                ),
                                Text(
                                  s.section,
                                  style: const TextStyle(
                                    color: _muted,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          _badge(s.status),
                        ],
                      ),
                      const Divider(height: 22, color: _line),
                      Text(
                        '${s.type} · ${s.size}',
                        style: const TextStyle(color: _ink),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        _money(s.price),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        s.vendor.isEmpty
                            ? 'No vendor yet'
                            : 'Vendor: ${s.vendor}',
                        style: const TextStyle(
                          color: _muted,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => _showStall(s),
                              child: const Text('View'),
                            ),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: ElevatedButton(
                              onPressed: () => _stallForm(stall: s),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _orange,
                                foregroundColor: Colors.white,
                              ),
                              child: const Text('Edit'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _stallForm({_Stall? stall}) async {
    final id = TextEditingController(text: stall?.id ?? '');
    final size = TextEditingController(
      text: stall?.size ?? '2m × 2m',
    );
    final price = TextEditingController(
      text: '${stall?.price ?? 500}',
    );

    String section = stall?.section ?? 'Fish & Seafood';
    String type = stall?.type ?? 'Standard Stall';
    String status = stall?.status ?? 'Open';

    const sections = [
      'Fish & Seafood',
      'Meat & Poultry',
      'Vegetables, Spices & Condiments',
    ];

    const types = [
      'Standard Stall',
      'Corner Stall',
      'Food Stall',
      'Wide Stall',
    ];

    const statuses = ['Open', 'Waiting', 'Taken'];

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _cream,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(24),
        ),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            20,
            20,
            MediaQuery.of(ctx).viewInsets.bottom + 22,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sheetHeader(
                  ctx,
                  stall == null ? 'Add a Stall' : 'Edit Stall',
                ),
                const SizedBox(height: 15),
                TextField(
                  controller: id,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: 'Stall number',
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: section,
                  decoration: const InputDecoration(labelText: 'Section'),
                  items: sections.map(
                    (v) => DropdownMenuItem(value: v, child: Text(v)),
                  ).toList(),
                  onChanged: (v) {
                    setSheet(() => section = v ?? section);
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: type,
                  decoration: const InputDecoration(labelText: 'Stall type'),
                  items: types.map(
                    (v) => DropdownMenuItem(value: v, child: Text(v)),
                  ).toList(),
                  onChanged: (v) {
                    setSheet(() => type = v ?? type);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: size,
                  decoration: const InputDecoration(labelText: 'Size'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: price,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Monthly price (PHP)',
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: status,
                  decoration: const InputDecoration(labelText: 'Status'),
                  items: statuses.map(
                    (v) => DropdownMenuItem(value: v, child: Text(_label(v))),
                  ).toList(),
                  onChanged: (v) {
                    setSheet(() => status = v ?? status);
                  },
                ),
                const SizedBox(height: 18),

                _primaryButton(
                  stall == null ? 'Add Stall' : 'Save Changes',
                  () {
                    final newId = id.text.trim().toUpperCase();
                    final amount = int.tryParse(price.text.trim());

                    if (newId.isEmpty ||
                        size.text.trim().isEmpty ||
                        amount == null ||
                        amount < 0) {
                      _toast('Please complete all stall details.');
                      return;
                    }

                    if (_stalls.any(
                      (s) => s.id == newId && !identical(s, stall),
                    )) {
                      _toast('That stall number already exists.');
                      return;
                    }

                    final data = <String, dynamic>{
                      'stallId': newId,
                      'section': section,
                      'type': type,
                      'size': size.text.trim(),
                      'price': amount,
                      'status': status,
                    };
                    () async {
                      try {
                        if (stall == null) {
                          await _stallCollection.doc(newId).set(data);
                        } else {
                          final oldId = stall.id;
                          if (oldId != newId) {
                            await _stallCollection.doc(newId).set(data);
                            await _stallCollection.doc(oldId).delete();
                          } else {
                            await _stallCollection.doc(oldId).set(data, SetOptions(merge: true));
                          }
                        }
                        if (ctx.mounted) Navigator.pop(ctx);
                        _toast(stall == null ? 'Stall $newId added.' : 'Stall $newId updated.');
                      } catch (e) {
                        _toast('Could not save stall. Check Firestore permissions and try again.');
                      }
                    }();
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );

    id.dispose();
    size.dispose();
    price.dispose();
  }

  // Title row with an X (close) button, used by every pop-up sheet.
  Widget _sheetHeader(BuildContext ctx, String title) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        IconButton(
          tooltip: 'Close',
          onPressed: () => Navigator.of(ctx).pop(),
          icon: const Icon(Icons.close_rounded, color: _charcoal),
        ),
      ],
    );
  }

  void _showStall(_Stall s) {
    showModalBottomSheet(
      context: context,
      backgroundColor: _cream,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(22),
        ),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sheetHeader(ctx, 'Stall ${s.id}'),
            const SizedBox(height: 12),
            _detail('Section', s.section),
            _detail('Type', s.type),
            _detail('Size', s.size),
            _detail('Monthly price', _money(s.price)),
            _detail('Status', _label(s.status)),
            _detail(
              'Vendor',
              s.vendor.isEmpty ? 'No vendor yet' : s.vendor,
            ),
            const SizedBox(height: 15),
            _primaryButton(
              'Edit Stall',
              () {
                Navigator.pop(ctx);
                _stallForm(stall: s);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _detail(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(color: _muted),
            ),
          ),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------------
  // VENDOR REQUESTS
  // ------------------------------------------------------------------

  Widget _requestsPage() {
    final list = [..._requests]
      ..sort((a, b) => b.date.compareTo(a.date));

    return _page(
      'Vendor Requests',
      'See who wants to choose a stall.',
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _primaryButton('See the Market', () => _go(1)),
          const SizedBox(height: 15),

          if (list.isEmpty)
            _card(
              child: const Column(
                children: [
                  Icon(
                    Icons.inbox_outlined,
                    color: _muted,
                    size: 42,
                  ),
                  SizedBox(height: 10),
                  Text(
                    'No vendor requests yet',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                  SizedBox(height: 5),
                  Text(
                    'Requests will show up here after a Vendor chooses an open stall.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: _muted),
                  ),
                ],
              ),
            )
          else
            ...list.map(
              (r) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _card(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          CircleAvatar(
                            backgroundColor: _creamDeep,
                            child: Text(_initials(r.vendorName)),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  r.vendorName,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                Text(
                                  '${r.business} · ${r.businessType}',
                                  style: const TextStyle(
                                    color: _muted,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          _badge(r.status),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Requested stall: Stall ${r.stallId} · ${_stallById(r.stallId)?.section ?? 'Unknown section'}',
                      ),
                      Text(
                        'Request date: ${r.date}',
                        style: const TextStyle(
                          color: _muted,
                          fontSize: 12,
                        ),
                      ),
                      if (r.note.isNotEmpty)
                        Text(
                          'Note: ${r.note}',
                          style: const TextStyle(color: _muted),
                        ),
                      const SizedBox(height: 12),

                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton(
                            onPressed: () => _showRequest(r),
                            child: const Text('View Request'),
                          ),
                          if (r.status == 'Waiting for Admin') ...[
                            ElevatedButton(
                              onPressed: () => _approve(r),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _green,
                                foregroundColor: Colors.white,
                              ),
                              child: const Text('Approve'),
                            ),
                            OutlinedButton(
                              onPressed: () => _reject(r),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: _red,
                              ),
                              child: const Text('Reject'),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  _Stall? _stallById(String id) {
    for (final s in _stalls) {
      if (s.id == id) return s;
    }
    return null;
  }

  String _initials(String name) {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();

    if (parts.isEmpty) return '?';

    return parts.length == 1
        ? parts.first.substring(0, 1).toUpperCase()
        : '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  void _showRequest(_Request r) {
    showModalBottomSheet(
      context: context,
      backgroundColor: _cream,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(22),
        ),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sheetHeader(ctx, 'Vendor Request'),
            const SizedBox(height: 12),
            _detail('Vendor', r.vendorName),
            _detail('Email', r.email),
            _detail('Business', r.business),
            _detail('Business type', r.businessType),
            _detail('Requested stall', r.stallId),
            _detail('Request date', r.date),
            _detail(
              'Note',
              r.note.isEmpty ? 'No note added' : r.note,
            ),
            _detail('Status', r.status),
            if (r.rejectReason.isNotEmpty)
              _detail('Reason', r.rejectReason),

            if (r.status == 'Waiting for Admin') ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _approve(r);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _green,
                        foregroundColor: Colors.white,
                      ),
                      child: const Text('Approve'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _reject(r);
                      },
                      child: const Text('Reject'),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  // Approve: assign the stall to the vendor and clear the vendor's
  // pending-request flag so they can send new requests later.
  Future<void> _approve(_Request r) async {
    final stall = _stallById(r.stallId);
    if (stall == null || (stall.status != 'Open' && stall.status != 'Waiting')) {
      _toast('This stall is no longer available.');
      return;
    }
    try {
      final requestSnap = await _requestCollection.doc(r.id).get();
      final vendorUid =
          (requestSnap.data()?['vendorUid'] ?? '').toString();

      final batch = FirebaseFirestore.instance.batch();
      batch.update(_requestCollection.doc(r.id), {
        'status': 'Approved',
        'approvedAt': FieldValue.serverTimestamp(),
      });
      batch.set(_stallCollection.doc(r.stallId), {
        'stallId': r.stallId,
        'status': 'Taken',
        'vendorUid': vendorUid,
        'vendorName': r.vendorName,
        'pendingVendorUid': FieldValue.delete(),
        'pendingVendorName': FieldValue.delete(),
        'pendingRequestId': FieldValue.delete(),
      }, SetOptions(merge: true));

      // Let the vendor send new requests later.
      if (vendorUid.isNotEmpty) {
        batch.update(
          FirebaseFirestore.instance.collection('users').doc(vendorUid),
          {'activePendingRequestId': FieldValue.delete()},
        );
      }

      if (vendorUid.isNotEmpty) {
        batch.set(
          FirebaseFirestore.instance.collection('notifications').doc(),
          {
            'vendorUid': vendorUid,
            'title': 'Request approved',
            'message': 'Your stall request has been approved. (Stall ${r.stallId})',
            'read': false,
            'createdAt': FieldValue.serverTimestamp(),
          },
        );
      }

      await batch.commit();
      _toast('Stall ${r.stallId} approved and assigned.');
    } catch (e) {
      _toast('Could not approve this request. Please try again.');
    }
  }

  Future<void> _assign(_Request r) async => _approve(r);

  // Reject: keep the stall open and clear the vendor's pending-request
  // flag so they can choose another stall.
  Future<void> _reject(_Request r) async {
    final reason = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Expanded(
              child: Text('Why is this request not ready?'),
            ),
            IconButton(
              tooltip: 'Close',
              onPressed: () => Navigator.pop(ctx, false),
              icon: const Icon(Icons.close_rounded, color: _charcoal),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'The stall will stay open. A short reason helps the Vendor understand what to do next.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: reason,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Reason',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              if (reason.text.trim().isEmpty) return;
              Navigator.pop(ctx, true);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: _red,
              foregroundColor: Colors.white,
            ),
            child: const Text('Reject Request'),
          ),
        ],
      ),
    );

    if (ok == true && reason.text.trim().isNotEmpty) {
      try {
        final requestSnap = await _requestCollection.doc(r.id).get();
        final vendorUid =
            (requestSnap.data()?['vendorUid'] ?? '').toString();

        final batch = FirebaseFirestore.instance.batch();
        batch.update(_requestCollection.doc(r.id), {
          'status': 'Rejected',
          'rejectReason': reason.text.trim(),
          'rejectedAt': FieldValue.serverTimestamp(),
        });
        batch.set(_stallCollection.doc(r.stallId), {
          'status': 'Open',
          'pendingVendorUid': FieldValue.delete(),
          'pendingVendorName': FieldValue.delete(),
          'pendingRequestId': FieldValue.delete(),
        }, SetOptions(merge: true));

        if (vendorUid.isNotEmpty) {
          batch.update(
            FirebaseFirestore.instance.collection('users').doc(vendorUid),
            {'activePendingRequestId': FieldValue.delete()},
          );
        }

        if (vendorUid.isNotEmpty) {
          batch.set(
            FirebaseFirestore.instance.collection('notifications').doc(),
            {
              'vendorUid': vendorUid,
              'title': 'Request rejected',
              'message': 'Your stall request has been rejected. Reason: ${reason.text.trim()}',
              'read': false,
              'createdAt': FieldValue.serverTimestamp(),
            },
          );
        }

        await batch.commit();
        _toast('Request rejected. The stall is still open.');
      } catch (e) {
        _toast('Could not reject this request. Please try again.');
      }
    }

    reason.dispose();
  }

  // ------------------------------------------------------------------
  // REPORTS
  // ------------------------------------------------------------------

  Widget _reportsPage() {
    final total = _stalls.length;

    final approved = _requests
        .where(
          (r) =>
              r.status == 'Approved' ||
              r.status == 'Stall Assigned',
        )
        .length;

    final rejected =
        _requests.where((r) => r.status == 'Rejected').length;

    final waiting = _requests
        .where((r) => r.status == 'Waiting for Admin')
        .length;

    return _page(
      'Reports',
      'Simple numbers to help you understand the market.',
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _statGrid([
            _stat(
              'Total Stalls',
              '$total',
              'Across the market',
              Icons.map_outlined,
              _charcoal,
            ),
            _stat(
              'Open Stalls',
              '$_open',
              'Ready to choose',
              Icons.check_rounded,
              _green,
            ),
            _stat(
              'Occupied Stalls',
              '$_taken',
              'Already assigned',
              Icons.storefront_outlined,
              _red,
            ),
            _stat(
              'New Requests',
              '$_newRequests',
              'Waiting for you',
              Icons.assignment_outlined,
              _orange,
            ),
          ]),

          const SizedBox(height: 17),

          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionTitle(
                  'Stall summary',
                  subtitle: 'How the market is filled',
                ),
                const SizedBox(height: 15),
                _progress('Open and ready', _open, total, _green),
                _progress('Occupied by vendors', _taken, total, _red),
                _progress('Waiting', _waiting, total, _orange),
              ],
            ),
          ),

          const SizedBox(height: 17),

          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionTitle('Request summary'),
                const SizedBox(height: 12),
                _countRow('Total requests', _requests.length),
                _countRow('Waiting for admin', waiting),
                _countRow('Approved / Stall Assigned', approved),
                _countRow('Rejected', rejected),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _countRow(String label, int value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(color: _ink),
            ),
          ),
          Text(
            '$value',
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              color: _charcoal,
            ),
          ),
        ],
      ),
    );
  }

  Widget _progress(
    String label,
    int value,
    int total,
    Color color,
  ) {
    final fraction =
        total == 0 ? 0.0 : (value / total).clamp(0.0, 1.0);

    return Padding(
      padding: const EdgeInsets.only(bottom: 15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              Text(
                '$value / $total',
                style: const TextStyle(
                  color: _muted,
                  fontSize: 12,
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: LinearProgressIndicator(
              value: fraction,
              minHeight: 9,
              backgroundColor: _creamDeep,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _primaryButton(String label, VoidCallback onTap) {
    return SizedBox(
      width: double.infinity,
      height: 50,
      child: ElevatedButton(
        onPressed: onTap,
        style: ElevatedButton.styleFrom(
          backgroundColor: _orange,
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        child: Text(
          label,
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
    );
  }
}