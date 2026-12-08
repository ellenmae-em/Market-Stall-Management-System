import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import 'firebase_options.dart';
import 'auth_gate_state.dart';

import 'pages/login_page.dart';
import 'dashboards/admin_dashboard.dart' as admin;
import 'dashboards/vendor_dashboard.dart' as vendor;

// ============================================================
// MARKET THEME
// ============================================================

const Color marketCream = Color(0xFFFFF8EF);
const Color marketOrange = Color(0xFFF97316);
const Color marketDark = Color(0xFF263238);

// ============================================================
// MAIN
// ============================================================

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
    debugPrint('FLUTTER ERROR: ${details.exception}');
    debugPrintStack(stackTrace: details.stack);
  };

  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );

    debugPrint('FIREBASE INITIALIZED SUCCESSFULLY');

    runApp(const MarketApp());
  } catch (e, stack) {
    debugPrint('FIREBASE INITIALIZATION ERROR: $e');
    debugPrintStack(stackTrace: stack);

    runApp(FirebaseErrorApp(error: e.toString()));
  }
}

// ============================================================
// FIREBASE ERROR SCREEN
// ============================================================

class FirebaseErrorApp extends StatelessWidget {
  final String error;

  const FirebaseErrorApp({
    super.key,
    required this.error,
  });

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: marketCream,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.error_outline,
                  color: Colors.red,
                  size: 55,
                ),
                const SizedBox(height: 16),
                const Text(
                  'Firebase Connection Failed',
                  style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  error,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ============================================================
// MARKET APP
// ============================================================

class MarketApp extends StatelessWidget {
  const MarketApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: rootNavigatorKey,
      title: 'MarketStall',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: marketCream,
        colorScheme: ColorScheme.fromSeed(
          seedColor: marketOrange,
          primary: marketOrange,
        ),
        fontFamily: 'Roboto',
      ),
      home: const AuthGate(),
    );
  }
}

// ============================================================
// AUTH GATE
// ============================================================

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  String? cachedUid;
  Future<Widget>? destinationFuture;

  // Created ONCE. If this were created inside build(), every rebuild
  // (such as a failed login) would restart the stream, flash the loading
  // screen, and reset the login page.
  final Stream<User?> authStream = FirebaseAuth.instance.authStateChanges();

  // ============================================================
  // CHECK USER ROLE + VENDOR APPROVAL STATUS
  // ============================================================

  Future<Widget> getDestination(User user) async {
    debugPrint('========== MARKET AUTH GATE ==========');
    debugPrint('UID: ${user.uid}');
    debugPrint('EMAIL: ${user.email}');

    try {
      final userDocument = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();

      if (!userDocument.exists) {
        debugPrint('USER DOCUMENT NOT FOUND');

        await FirebaseAuth.instance.signOut();

        return const LoginPage();
      }

      final userData = userDocument.data()!;

      final role = userData['role']
          ?.toString()
          .trim()
          .toLowerCase();

      debugPrint('USER ROLE: $role');

      // ADMIN
      if (role == 'admin') {
        debugPrint('OPENING ADMIN DASHBOARD');

        return const admin.AdminDashboard();
      }

      // VENDOR
      if (role == 'vendor') {
        // Vendors created before the approval system have no status
        // field. They are treated as approved so they are not locked out.
        final status = userData['status']
                ?.toString()
                .trim()
                .toLowerCase() ??
            'approved';

        debugPrint('VENDOR STATUS: $status');

        if (status == 'approved') {
          debugPrint('OPENING VENDOR DASHBOARD');

          return const vendor.VendorDashboard();
        }

        if (status == 'pending') {
          return statusScreen(
            icon: Icons.hourglass_top,
            color: marketOrange,
            title: 'Application Under Review',
            message: 'Your vendor account is waiting for admin approval. '
                'You will be able to use the app once it is approved.',
            showRefresh: true,
          );
        }

        if (status == 'rejected') {
          final reason = (userData['statusReason'] ?? '').toString();

          return statusScreen(
            icon: Icons.cancel_outlined,
            color: Colors.red,
            title: 'Application Declined',
            message: reason.isEmpty
                ? 'Your vendor application was not approved.'
                : 'Your vendor application was not approved.\n\nReason: $reason',
          );
        }

        // suspended or any other value
        final reason = (userData['statusReason'] ?? '').toString();

        return statusScreen(
          icon: Icons.block,
          color: Colors.red,
          title: 'Account Suspended',
          message: reason.isEmpty
              ? 'Your account is not active. Please contact the admin.'
              : 'Your account is not active.\n\nReason: $reason',
        );
      }

      // INVALID ROLE
      debugPrint('INVALID USER ROLE');

      await FirebaseAuth.instance.signOut();

      return const LoginPage();
    } catch (e, stack) {
      debugPrint('AUTH GATE ERROR: $e');
      debugPrintStack(stackTrace: stack);

      rethrow;
    }
  }

  // ============================================================
  // CACHE DESTINATION
  // ============================================================

  Future<Widget> destinationFor(User user) {
    if (cachedUid != user.uid || destinationFuture == null) {
      cachedUid = user.uid;
      destinationFuture = getDestination(user);
    }

    return destinationFuture!;
  }

  // ============================================================
  // STATUS SCREEN (pending / rejected / suspended vendors)
  // ============================================================

  Widget statusScreen({
    required IconData icon,
    required Color color,
    required String title,
    required String message,
    bool showRefresh = false,
  }) {
    return Scaffold(
      backgroundColor: marketCream,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color, size: 60),
              const SizedBox(height: 16),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                message,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              if (showRefresh)
                ElevatedButton.icon(
                  onPressed: () {
                    setState(() {
                      cachedUid = null;
                      destinationFuture = null;
                    });
                  },
                  icon: const Icon(Icons.refresh),
                  label: const Text('Check Again'),
                ),
              TextButton(
                onPressed: () async {
                  await FirebaseAuth.instance.signOut();
                },
                child: const Text('Log Out'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ============================================================
  // LOADING SCREEN
  // ============================================================

  Widget loadingScreen() {
    return const Scaffold(
      backgroundColor: marketCream,
      body: Center(
        child: CircularProgressIndicator(
          color: marketOrange,
        ),
      ),
    );
  }

  // ============================================================
  // ERROR SCREEN
  // ============================================================

  Widget errorScreen(Object error) {
    return Scaffold(
      backgroundColor: marketCream,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.error_outline,
                color: Colors.red,
                size: 50,
              ),
              const SizedBox(height: 16),
              const Text(
                'Unable to Load Your Account',
                style: TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Something went wrong while loading your dashboard.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              Text(
                error.toString(),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 12,
                  color: Colors.red,
                ),
              ),
              const SizedBox(height: 20),

              ElevatedButton.icon(
                onPressed: () {
                  setState(() {
                    cachedUid = null;
                    destinationFuture = null;
                  });
                },
                icon: const Icon(Icons.refresh),
                label: const Text('Try Again'),
              ),

              TextButton(
                onPressed: () async {
                  await FirebaseAuth.instance.signOut();
                },
                child: const Text('Back to Login'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ============================================================
  // BUILD AUTH GATE
  // ============================================================

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: adminLoginInProgress,
      builder: (context, checkingAdminLogin, child) {
        return StreamBuilder<User?>(
          stream: authStream,
          builder: (context, snapshot) {
            // Admin login is still being processed.
            if (checkingAdminLogin) {
              return const LoginPage();
            }

            // Firebase is checking the current session.
            if (snapshot.connectionState == ConnectionState.waiting) {
              return loadingScreen();
            }

            // Authentication error.
            if (snapshot.hasError) {
              return errorScreen(snapshot.error!);
            }

            final user = snapshot.data;

            // No signed-in user.
            if (user == null) {
              cachedUid = null;
              destinationFuture = null;

              return const LoginPage();
            }

            // Signed-in user: check Firestore role and status.
            return FutureBuilder<Widget>(
              key: ValueKey(user.uid),
              future: destinationFor(user),
              builder: (context, result) {
                if (result.connectionState ==
                    ConnectionState.waiting) {
                  return loadingScreen();
                }

                if (result.hasError) {
                  return errorScreen(result.error!);
                }

                return result.data ?? const LoginPage();
              },
            );
          },
        );
      },
    );
  }
}