import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:image_picker/image_picker.dart';

class VendorRegisterPage extends StatefulWidget {
  const VendorRegisterPage({super.key});

  @override
  State<VendorRegisterPage> createState() => _VendorRegisterPageState();
}

class _VendorRegisterPageState extends State<VendorRegisterPage> {
  final formKey = GlobalKey<FormState>();

  final name = TextEditingController();
  final email = TextEditingController();
  final phone = TextEditingController();
  final address = TextEditingController();
  final business = TextEditingController();
  final password = TextEditingController();
  final confirmPassword = TextEditingController();

  // Keep this list in sync with the sections in admin_dashboard.dart.
  static const List<String> businessTypes = [
    'Fish & Seafood',
    'Meat & Poultry',
    'Vegetables, Spices & Condiments',
    'Other',
  ];

  // The default always comes from the list, so it can never go out of sync.
  String businessType = businessTypes.first;

  // Separate flags so each eye icon controls only its own field.
  bool obscurePassword = true;
  bool obscureConfirmPassword = true;
  bool loading = false;

  // ------------------------------------------------------------------
  // VERIFICATION PHOTOS
  // The ID photo is required. The business permit is optional.
  // Photos are kept small so both fit inside one Firestore document.
  // ------------------------------------------------------------------

  static const int maxPhotoBytes = 300 * 1024; // 300 KB per photo

  final ImagePicker picker = ImagePicker();

  Uint8List? idBytes;
  Uint8List? permitBytes;

  Future<void> pickPhoto({required bool isId}) async {
    try {
      final file = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1000,
        imageQuality: 60,
      );

      if (file == null) return;

      final bytes = await file.readAsBytes();

      if (bytes.length > maxPhotoBytes) {
        showMessage(
          'That photo is too large. Please choose a smaller photo.',
        );
        return;
      }

      if (!mounted) return;

      setState(() {
        if (isId) {
          idBytes = bytes;
        } else {
          permitBytes = bytes;
        }
      });
    } catch (e) {
      showMessage('Unable to open the photo. Please try again.');
    }
  }

  // ------------------------------------------------------------------
  // PROFILE PICTURE (required)
  // Saved as 'photoBase64', the same field the vendor Profile page uses.
  // ------------------------------------------------------------------

  Uint8List? profileBytes;

  Future<void> pickProfilePhoto() async {
    try {
      final file = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 400,
        maxHeight: 400,
        imageQuality: 70,
      );

      if (file == null) return;

      final bytes = await file.readAsBytes();

      if (bytes.length > maxPhotoBytes) {
        showMessage(
          'That photo is too large. Please choose a smaller photo.',
        );
        return;
      }

      if (!mounted) return;

      setState(() => profileBytes = bytes);
    } catch (e) {
      showMessage('Unable to open the photo. Please try again.');
    }
  }

  Widget profilePicker() {
    final photo = profileBytes;

    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        children: [
          GestureDetector(
            onTap: loading ? null : pickProfilePhoto,
            child: Stack(
              children: [
                CircleAvatar(
                  radius: 55,
                  backgroundColor: const Color(0xFFFFF0E3),
                  backgroundImage: photo == null ? null : MemoryImage(photo),
                  child: photo == null
                      ? const Icon(
                          Icons.person_rounded,
                          size: 60,
                          color: Color(0xFFF97316),
                        )
                      : null,
                ),
                const Positioned(
                  right: 0,
                  bottom: 0,
                  child: CircleAvatar(
                    radius: 18,
                    backgroundColor: Color(0xFFF97316),
                    child: Icon(
                      Icons.camera_alt_rounded,
                      size: 18,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: loading ? null : pickProfilePhoto,
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFFF97316),
            ),
            child: Text(
              photo == null
                  ? 'Add profile picture *'
                  : 'Change profile picture',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> register() async {
    if (!formKey.currentState!.validate()) return;

    if (profileBytes == null) {
      showMessage('Please add your profile picture.');
      return;
    }

    // The ID photo is required so the admin can verify the vendor.
    if (idBytes == null) {
      showMessage('Please upload a photo of your valid ID.');
      return;
    }

    final profileImage = profileBytes!;
    final idImage = idBytes!;
    final permitImage = permitBytes;

    setState(() => loading = true);

    User? user;

    try {
      final credential = await FirebaseAuth.instance
          .createUserWithEmailAndPassword(
        email: email.text.trim(),
        password: password.text,
      );

      user = credential.user;

      await FirebaseFirestore.instance
          .collection('users')
          .doc(user!.uid)
          .set({
        'uid': user.uid,
        'fullName': name.text.trim(),
        'email': email.text.trim(),
        'phone': phone.text.trim(),
        'address': address.text.trim(),
        'businessName': business.text.trim(),
        'businessType': businessType,
        'photoBase64': base64Encode(profileImage),
        'role': 'vendor',
        // New vendors must be approved by an admin before they can
        // use the app.
        'status': 'pending',
        // The vendor must verify this email before logging in.
        'emailVerificationRequired': true,
        'hasIdPhoto': true,
        'hasPermitPhoto': permitImage != null,
        'createdAt': FieldValue.serverTimestamp(),
      });

      // The verification photos are kept in a separate collection that
      // only the vendor and the admin can read.
      await FirebaseFirestore.instance
          .collection('vendor_documents')
          .doc(user.uid)
          .set({
        'uid': user.uid,
        'idPhoto': base64Encode(idImage),
        if (permitImage != null) 'permitPhoto': base64Encode(permitImage),
        'createdAt': FieldValue.serverTimestamp(),
      });

      // Send the verification link to the email the vendor typed.
      var emailSent = true;
      try {
        await user.sendEmailVerification();
      } catch (_) {
        emailSent = false;
      }

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            emailSent
                ? 'Registration submitted! Please check your email '
                    '(and Spam) to verify it, then wait for admin approval.'
                : 'Registration submitted! We could not send the '
                    'verification email. Try signing in to resend it.',
          ),
          duration: const Duration(seconds: 7),
        ),
      );

      // Sign out so the vendor can use the Vendor Login page.
      await FirebaseAuth.instance.signOut();

      if (!mounted) return;

      Navigator.pop(context);
    } on FirebaseAuthException catch (e) {
      String message = 'Registration failed.';

      if (e.code == 'email-already-in-use') {
        message = 'This email is already registered.';
      } else if (e.code == 'weak-password') {
        message = 'Please use a stronger password.';
      } else if (e.code == 'invalid-email') {
        message = 'Please enter a valid email.';
      }

      showMessage(message);
    } catch (e) {
      // If Firestore saving fails, do not leave an authenticated
      // account without its role document.
      if (user != null) {
        try {
          await user.delete();
        } catch (_) {
          await FirebaseAuth.instance.signOut();
        }
      }

      showMessage('Unable to save your registration. Please try again.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  void dispose() {
    name.dispose();
    email.dispose();
    phone.dispose();
    address.dispose();
    business.dispose();
    password.dispose();
    confirmPassword.dispose();
    super.dispose();
  }

  Widget field(
    String label,
    TextEditingController controller, {
    TextInputType keyboard = TextInputType.text,
    String? Function(String?)? validator,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 15),
      child: TextFormField(
        controller: controller,
        keyboardType: keyboard,
        validator: validator ??
            (value) => value == null || value.trim().isEmpty
                ? '$label is required.'
                : null,
        decoration: InputDecoration(
          labelText: label,
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFFE7DED4)),
          ),
        ),
      ),
    );
  }

  // Upload box used for the ID photo and the business permit photo.
  Widget photoBox({
    required String title,
    required String hint,
    required Uint8List? bytes,
    required bool isId,
    bool required = false,
  }) {
    final hasPhoto = bytes != null;

    return Container(
      margin: const EdgeInsets.only(bottom: 15),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE7DED4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  required ? '$title *' : '$title (optional)',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF292524),
                  ),
                ),
              ),
              if (hasPhoto)
                const Icon(
                  Icons.check_circle,
                  color: Color(0xFF2E8B62),
                  size: 20,
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            hint,
            style: const TextStyle(color: Colors.grey, fontSize: 12),
          ),
          const SizedBox(height: 10),
          if (hasPhoto) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.memory(
                bytes,
                height: 150,
                width: double.infinity,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(height: 10),
          ],
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: loading ? null : () => pickPhoto(isId: isId),
                icon: Icon(
                  hasPhoto ? Icons.swap_horiz : Icons.upload_file,
                  size: 18,
                ),
                label: Text(hasPhoto ? 'Change photo' : 'Choose photo'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFF97316),
                ),
              ),
              if (hasPhoto && !isId) ...[
                const SizedBox(width: 8),
                TextButton(
                  onPressed: loading
                      ? null
                      : () => setState(() => permitBytes = null),
                  child: const Text('Remove'),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFFFF8EF),
      appBar: AppBar(
        title: const Text('Vendor Registration'),
        backgroundColor: const Color(0xFFFFF8EF),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Form(
            key: formKey,
            child: ListView(
              padding: const EdgeInsets.all(22),
              children: [
                const Icon(
                  Icons.storefront_rounded,
                  color: Color(0xFFF97316),
                  size: 50,
                ),
                const SizedBox(height: 15),
                const Text(
                  'Create your Vendor account',
                  style: TextStyle(
                    fontSize: 25,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF292524),
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Enter your information to join the market. '
                  'An admin will review your account before you can log in.',
                  style: TextStyle(color: Colors.grey),
                ),
                const SizedBox(height: 25),

                profilePicker(),

                field('Full Name', name),

                field(
                  'Email',
                  email,
                  keyboard: TextInputType.emailAddress,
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

                field(
                  'Phone Number',
                  phone,
                  keyboard: TextInputType.phone,
                ),

                field('Address', address),

                field('Business Name', business),

                DropdownButtonFormField<String>(
                  initialValue: businessType,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: 'Business Type',
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  items: businessTypes.map((type) {
                    return DropdownMenuItem<String>(
                      value: type,
                      child: Text(type),
                    );
                  }).toList(),
                  onChanged: (value) {
                    if (value != null) {
                      setState(() => businessType = value);
                    }
                  },
                ),

                const SizedBox(height: 15),

                // VERIFICATION PHOTOS
                photoBox(
                  title: 'Valid ID photo',
                  hint: 'Take a clear photo of a government-issued ID. '
                      'Only the admin can see it.',
                  bytes: idBytes,
                  isId: true,
                  required: true,
                ),

                photoBox(
                  title: 'Business permit photo',
                  hint: 'If you have a business permit, upload a photo of it. '
                      'This helps the admin approve you faster.',
                  bytes: permitBytes,
                  isId: false,
                ),

                // PASSWORD
                TextFormField(
                  controller: password,
                  obscureText: obscurePassword,
                  validator: (value) {
                    if (value == null || value.isEmpty) {
                      return 'Password is required.';
                    }
                    if (value.length < 6) {
                      return 'Password must be at least 6 characters.';
                    }
                    return null;
                  },
                  decoration: InputDecoration(
                    labelText: 'Password',
                    filled: true,
                    fillColor: Colors.white,
                    suffixIcon: IconButton(
                      onPressed: () {
                        setState(() => obscurePassword = !obscurePassword);
                      },
                      icon: Icon(
                        obscurePassword
                            ? Icons.visibility_off
                            : Icons.visibility,
                      ),
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),

                const SizedBox(height: 15),

                // CONFIRM PASSWORD
                TextFormField(
                  controller: confirmPassword,
                  obscureText: obscureConfirmPassword,
                  validator: (value) {
                    if (value == null || value.isEmpty) {
                      return 'Please confirm your password.';
                    }
                    if (value != password.text) {
                      return 'Passwords do not match.';
                    }
                    return null;
                  },
                  decoration: InputDecoration(
                    labelText: 'Confirm Password',
                    filled: true,
                    fillColor: Colors.white,
                    suffixIcon: IconButton(
                      onPressed: () {
                        setState(() =>
                            obscureConfirmPassword = !obscureConfirmPassword);
                      },
                      icon: Icon(
                        obscureConfirmPassword
                            ? Icons.visibility_off
                            : Icons.visibility,
                      ),
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),

                const SizedBox(height: 25),

                SizedBox(
                  height: 55,
                  child: ElevatedButton(
                    onPressed: loading ? null : register,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFF97316),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: loading
                        ? const CircularProgressIndicator(
                            color: Colors.white,
                          )
                        : const Text(
                            'Create Account',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}