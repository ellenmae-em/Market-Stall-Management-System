import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'vendor_register_page.dart';
import '../auth_gate_state.dart';

const _orange = Color(0xFFF97316);
const _buttonOrange = Color(0xFFE8742A);
const _cream = Color(0xFFFFF8EF);
const _charcoal = Color(0xFF292524);
const _panelDark = Color(0xFF263238);
const _fieldBorder = Color(0xFFE7DED4);

class VendorLoginPage extends StatefulWidget {
  const VendorLoginPage({super.key});

  @override
  State<VendorLoginPage> createState() => _VendorLoginPageState();
}

class _VendorLoginPageState extends State<VendorLoginPage> {
  final email = TextEditingController();
  final password = TextEditingController();
  final formKey = GlobalKey<FormState>();

  bool obscure = true;
  bool loading = false;
  bool rememberMe = false;

  @override
  void initState() {
    super.initState();
    loadRememberedEmail();
  }

  // ============================================================
  // REMEMBER ME (separate keys from the Admin login page)
  // ============================================================

  Future<void> loadRememberedEmail() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      if (!mounted) return;

      setState(() {
        rememberMe = prefs.getBool('vendor_remember_me') ?? false;

        if (rememberMe) {
          email.text = prefs.getString('vendor_remembered_email') ?? '';
        }
      });
    } catch (e) {
      debugPrint('VENDOR LOGIN: remember me load error: $e');
    }
  }

  Future<void> saveRememberedEmail() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      await prefs.setBool('vendor_remember_me', rememberMe);

      if (rememberMe) {
        await prefs.setString('vendor_remembered_email', email.text.trim());
      } else {
        await prefs.remove('vendor_remembered_email');
      }
    } catch (e) {
      debugPrint('VENDOR LOGIN: remember me save error: $e');
    }
  }

  // ============================================================
  // VENDOR LOGIN
  // ============================================================

  Future<void> login() async {
    if (loading) return;
    if (!formKey.currentState!.validate()) return;

    setState(() => loading = true);

    // Pause AuthGate routing while the account role is checked.
    adminLoginInProgress.value = true;

    try {
      // 1. Sign in with Firebase Authentication.
      final result = await FirebaseAuth.instance
          .signInWithEmailAndPassword(
        email: email.text.trim(),
        password: password.text,
      );

      final user = result.user;

      if (user == null) {
        await FirebaseAuth.instance.signOut();

        if (mounted) {
          showMessage('Unable to verify your account.');
        }
        return;
      }

      // 2. Get the user's Firestore profile.
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();

      // 3. Make sure the profile exists.
      if (!doc.exists) {
        await FirebaseAuth.instance.signOut();

        if (mounted) {
          showMessage(
            'Account profile not found. Please contact the administrator.',
          );
        }
        return;
      }

      // 4. Read the account role.
      final role = doc.data()?['role']
          ?.toString()
          .trim()
          .toLowerCase();

      // 5. Only vendors can use this login page.
      if (role != 'vendor') {
        await FirebaseAuth.instance.signOut();

        if (mounted) {
          showMessage(
            'Access denied. Please use the Admin Login page.',
          );
        }
        return;
      }

      // 6. New accounts must verify their email first.
      //    (Older vendors have no flag, so they can still sign in.)
      if (doc.data()?['emailVerificationRequired'] == true) {
        await user.reload();
        final fresh = FirebaseAuth.instance.currentUser;

        if (fresh != null && !fresh.emailVerified) {
          if (mounted) await askToVerifyEmail(fresh);
          await FirebaseAuth.instance.signOut();
          return;
        }
      }

      // 7. Successful vendor login.
      await saveRememberedEmail();

      // Pop this page. AuthGate will open VendorDashboard.
      if (mounted) {
        Navigator.of(context).pop();
      }
    } on FirebaseAuthException catch (e) {
      String message = 'Unable to sign in.';

      if (e.code == 'invalid-credential' ||
          e.code == 'user-not-found' ||
          e.code == 'wrong-password') {
        message = 'Incorrect email or password.';
      } else if (e.code == 'invalid-email') {
        message = 'Please enter a valid email.';
      } else if (e.code == 'too-many-requests') {
        message = 'Too many attempts. Try again later.';
      } else if (e.code == 'network-request-failed') {
        message = 'Network error. Check your internet connection.';
      }

      if (mounted) {
        showMessage(message);
      }
    } on FirebaseException catch (e) {
      // If profile verification fails, do not leave the user signed in.
      await FirebaseAuth.instance.signOut();

      if (mounted) {
        showMessage(
          'Unable to verify account: ${e.message ?? e.code}',
        );
      }
    } catch (e) {
      await FirebaseAuth.instance.signOut();

      if (mounted) {
        showMessage('Login error. Please try again.');
      }

      debugPrint('VENDOR LOGIN ERROR: $e');
    } finally {
      // Allow AuthGate to continue routing.
      adminLoginInProgress.value = false;

      if (mounted) {
        setState(() => loading = false);
      }
    }
  }

  // ============================================================
  // EMAIL NOT VERIFIED YET
  // ============================================================

  Future<void> askToVerifyEmail(User user) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
        ),
        title: const Row(
          children: [
            Icon(Icons.mark_email_unread_outlined, color: _orange),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Verify your email',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Text(
          'Please open the verification link we sent to ${user.email}, '
          'then sign in again. Check your Spam folder too.',
          style: const TextStyle(fontSize: 14, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              try {
                await user.sendEmailVerification();
                showMessage('Verification email sent again.');
              } on FirebaseAuthException catch (e) {
                showMessage(
                  e.code == 'too-many-requests'
                      ? 'Please wait a few minutes before trying again.'
                      : 'Unable to send the email. Please try again.',
                );
              }
            },
            style: TextButton.styleFrom(foregroundColor: _orange),
            child: const Text('Resend email'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            style: ElevatedButton.styleFrom(
              backgroundColor: _orange,
              foregroundColor: Colors.white,
            ),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // MESSAGE
  // ============================================================

  // ============================================================
  // FORGOT PASSWORD
  // ============================================================

  Future<void> forgotPassword() async {
    // Not disposed on purpose: the dialog is still animating closed.
    final resetEmail = TextEditingController(text: email.text.trim());

    final sent = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        var sending = false;
        String? error;

        return StatefulBuilder(
          builder: (context, setDialog) {
            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
              title: const Text(
                'Reset your password',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Enter your email and we will send you a link to '
                    'choose a new password.',
                    style: TextStyle(fontSize: 13, height: 1.4),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: resetEmail,
                    enabled: !sending,
                    keyboardType: TextInputType.emailAddress,
                    decoration: InputDecoration(
                      labelText: 'Email',
                      errorText: error,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed:
                      sending ? null : () => Navigator.pop(dialogContext, false),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: sending
                      ? null
                      : () async {
                          final value = resetEmail.text.trim();

                          if (!RegExp(r'^[^@]+@[^@]+\.[^@]+$')
                              .hasMatch(value)) {
                            setDialog(() => error = 'Enter a valid email.');
                            return;
                          }

                          setDialog(() {
                            sending = true;
                            error = null;
                          });

                          try {
                            await FirebaseAuth.instance
                                .sendPasswordResetEmail(email: value);

                            if (dialogContext.mounted) {
                              Navigator.pop(dialogContext, true);
                            }
                          } on FirebaseAuthException catch (e) {
                            // Same answer whether or not the email exists.
                            if (e.code == 'user-not-found') {
                              if (dialogContext.mounted) {
                                Navigator.pop(dialogContext, true);
                              }
                              return;
                            }

                            setDialog(() {
                              sending = false;
                              error = e.code == 'too-many-requests'
                                  ? 'Too many attempts. Try again later.'
                                  : e.code == 'network-request-failed'
                                      ? 'Network error. Check your internet.'
                                      : 'Unable to send the email. Try again.';
                            });
                          }
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _orange,
                    foregroundColor: Colors.white,
                  ),
                  child: sending
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text('Send link'),
                ),
              ],
            );
          },
        );
      },
    );

    if (sent == true) {
      showMessage(
        'If this email is registered, a reset link was sent. '
        'Check your Spam folder too.',
      );
    }
  }

  void showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: _charcoal,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 4),
      ),
    );
  }

  // ============================================================
  // DISPOSE
  // ============================================================

  @override
  void dispose() {
    email.dispose();
    password.dispose();
    super.dispose();
  }

  // ============================================================
  // HEADER: system name + welcome card
  // ============================================================

  Widget systemHeader() {
    return Row(
      children: [
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: _buttonOrange,
            borderRadius: BorderRadius.circular(15),
          ),
          child: const Icon(
            Icons.bar_chart_rounded,
            color: Colors.white,
            size: 30,
          ),
        ),
        const SizedBox(width: 14),
        const Expanded(
          child: Text(
            'Market Stall\nManagement System',
            style: TextStyle(
              color: _panelDark,
              fontSize: 23,
              height: 1.15,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.2,
            ),
          ),
        ),
      ],
    );
  }

  Widget welcomeCard() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: Container(
        width: double.infinity,
        color: _panelDark,
        child: Stack(
          children: [
            Positioned(
              top: -40,
              right: -30,
              child: Container(
                width: 130,
                height: 130,
                decoration: BoxDecoration(
                  color: _buttonOrange.withValues(alpha: 0.25),
                  shape: BoxShape.circle,
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(22, 22, 22, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'WELCOME',
                    style: TextStyle(
                      color: Color(0xFFFFB77F),
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.3,
                    ),
                  ),
                  SizedBox(height: 8),
                  Text(
                    'Welcome to Market! \u{1F44B}',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 30,
                      height: 1.15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  SizedBox(height: 8),
                  Text(
                    'We’re glad you’re here. Sign in to manage '
                    'your stall and requests.',
                    style: TextStyle(
                      color: Color(0xFFCFD8DC),
                      fontSize: 14,
                      height: 1.45,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ============================================================
  // FORM PIECES
  // ============================================================

  Widget fieldLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: const TextStyle(
          color: _charcoal,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  InputDecoration fieldDecoration({
    required String hint,
    Widget? suffix,
  }) {
    OutlineInputBorder border(Color color, [double width = 1]) {
      return OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: color, width: width),
      );
    }

    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(
        color: Color(0xFF9E9E9E),
        fontSize: 14,
      ),
      suffixIcon: suffix,
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: 16,
        vertical: 16,
      ),
      border: border(_fieldBorder),
      enabledBorder: border(_fieldBorder),
      focusedBorder: border(_orange, 1.5),
    );
  }

  // ============================================================
  // UI
  // ============================================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _cream,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(
                horizontal: 22,
                vertical: 24,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  systemHeader(),
                  const SizedBox(height: 26),
                  welcomeCard(),
                  const SizedBox(height: 30),

                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFEBD9),
                      borderRadius: BorderRadius.circular(30),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.storefront_outlined,
                          color: Color(0xFFC2410C),
                          size: 20,
                        ),
                        SizedBox(width: 8),
                        Text(
                          'VENDOR SIGN IN',
                          style: TextStyle(
                            color: Color(0xFFC2410C),
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.2,
                            fontSize: 16,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Sign in to check your stall and your requests.',
                    style: TextStyle(
                      fontSize: 30,
                      height: 1.1,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -1,
                      color: _charcoal,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Use your email and password to continue.',
                    style: TextStyle(fontSize: 13, color: Colors.grey),
                  ),
                  const SizedBox(height: 26),

                  Form(
                    key: formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // EMAIL
                        fieldLabel('Email'),
                        TextFormField(
                          controller: email,
                          keyboardType: TextInputType.emailAddress,
                          textInputAction: TextInputAction.next,
                          decoration: fieldDecoration(
                            hint: 'you@example.com',
                          ),
                          validator: (value) {
                            if (value == null || value.trim().isEmpty) {
                              return 'Email is required.';
                            }

                            if (!RegExp(r'^[^@]+@[^@]+\.[^@]+$')
                                .hasMatch(value.trim())) {
                              return 'Enter a valid email.';
                            }

                            return null;
                          },
                        ),
                        const SizedBox(height: 18),

                        // PASSWORD
                        fieldLabel('Password'),
                        TextFormField(
                          controller: password,
                          obscureText: obscure,
                          textInputAction: TextInputAction.done,
                          decoration: fieldDecoration(
                            hint: 'Enter your password',
                            suffix: IconButton(
                              icon: Icon(
                                obscure
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                                size: 20,
                                color: Colors.grey,
                              ),
                              onPressed: () {
                                setState(() => obscure = !obscure);
                              },
                            ),
                          ),
                          validator: (value) {
                            if (value == null || value.isEmpty) {
                              return 'Password is required.';
                            }

                            return null;
                          },
                          onFieldSubmitted: (_) {
                            if (!loading) login();
                          },
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: loading ? null : forgotPassword,
                            style: TextButton.styleFrom(
                              foregroundColor: const Color(0xFFC2410C),
                              padding: EdgeInsets.zero,
                              minimumSize: const Size(0, 32),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Text(
                              'Forgot password?',
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),

                        // REMEMBER ME
                        Row(
                          children: [
                            SizedBox(
                              width: 24,
                              height: 24,
                              child: Checkbox(
                                value: rememberMe,
                                activeColor: _orange,
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                                onChanged: (value) {
                                  setState(() {
                                    rememberMe = value ?? false;
                                  });
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            const Text(
                              'Remember me on this device',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),

                        // SIGN IN BUTTON
                        SizedBox(
                          width: double.infinity,
                          height: 50,
                          child: ElevatedButton(
                            onPressed: loading ? null : login,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _buttonOrange,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: loading
                                ? const SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      color: Colors.white,
                                      strokeWidth: 2.5,
                                    ),
                                  )
                                : const Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        'Sign in',
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      SizedBox(width: 8),
                                      Icon(
                                        Icons.arrow_forward_rounded,
                                        size: 16,
                                      ),
                                    ],
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),

                  // SMALL ADMIN LINK (goes back to the Admin sign in page)
                  Center(
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      children: [
                        const Text(
                          'Are you an admin? ',
                          style: TextStyle(
                            color: Colors.grey,
                            fontSize: 12,
                          ),
                        ),
                        MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            onTap: () => Navigator.of(context).pop(),
                            child: const Text(
                              'Sign in as Admin',
                              style: TextStyle(
                                color: Color(0xFFC2410C),
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),

                  const Row(
                    children: [
                      Expanded(child: Divider(color: _fieldBorder)),
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          'New to the market?',
                          style: TextStyle(
                            color: Colors.grey,
                            fontSize: 11,
                          ),
                        ),
                      ),
                      Expanded(child: Divider(color: _fieldBorder)),
                    ],
                  ),
                  const SizedBox(height: 16),

                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: OutlinedButton(
                      onPressed: () {
                        Navigator.pushReplacement(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const VendorRegisterPage(),
                          ),
                        );
                      },
                      style: OutlinedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: _charcoal,
                        side: const BorderSide(color: _fieldBorder),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        'Create a Vendor account',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}