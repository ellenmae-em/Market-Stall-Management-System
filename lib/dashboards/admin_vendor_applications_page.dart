import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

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

class AdminVendorApplicationsPage extends StatefulWidget {
  const AdminVendorApplicationsPage({super.key});

  @override
  State<AdminVendorApplicationsPage> createState() =>
      _AdminVendorApplicationsPageState();
}

class _AdminVendorApplicationsPageState
    extends State<AdminVendorApplicationsPage> {
  String _filter = 'pending';

  late final Stream<QuerySnapshot<Map<String, dynamic>>> _stream =
      FirebaseFirestore.instance
          .collection('users')
          .where('role', isEqualTo: 'vendor')
          .snapshots();

  static const _filters = ['pending', 'approved', 'rejected', 'suspended'];

  // Old vendors without a status field count as approved.
  String _statusOf(Map<String, dynamic> d) =>
      (d['status'] ?? 'approved').toString().trim().toLowerCase();

  Color _statusColor(String s) {
    switch (s) {
      case 'approved':
        return _green;
      case 'rejected':
      case 'suspended':
        return _red;
      default:
        return _orange;
    }
  }

  String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _setStatus(
    DocumentReference<Map<String, dynamic>> ref,
    String newStatus, {
    String? reason,
  }) async {
    try {
      await ref.update(<String, Object?>{
        'status': newStatus,
        'statusReason':
            (reason == null || reason.isEmpty) ? FieldValue.delete() : reason,
        'reviewedBy': FirebaseAuth.instance.currentUser?.uid,
        'reviewedAt': FieldValue.serverTimestamp(),
      });
      _toast('Vendor marked as $newStatus.');
    } catch (e) {
      _toast('Could not update this vendor. Check Firestore permissions.');
    }
  }

  // Returns null if cancelled, otherwise the (possibly empty) reason.
  Future<String?> _askReason(String title) async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'Reason (optional)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            style: ElevatedButton.styleFrom(
              backgroundColor: _red,
              foregroundColor: Colors.white,
            ),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }

  Widget _info(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92,
            child: Text(
              label,
              style: const TextStyle(color: _muted, fontSize: 12),
            ),
          ),
          Expanded(
            child: Text(
              value.isEmpty ? '-' : value,
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                color: _ink,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // Full-size view of a photo. Zoom is only available here.
  void _openPhoto(String label, Uint8List bytes) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(16),
        child: SizedBox(
          width: MediaQuery.of(ctx).size.width,
          height: MediaQuery.of(ctx).size.height * 0.85,
          child: Stack(
            children: [
              Positioned.fill(
                child: InteractiveViewer(
                  maxScale: 5,
                  child: Image.memory(bytes, fit: BoxFit.contain),
                ),
              ),
              Positioned(
                top: 8,
                right: 8,
                child: IconButton.filled(
                  tooltip: 'Close $label',
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.close_rounded),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // One verification photo (ID or permit) decoded from base64.
  Widget _docImage(String label, dynamic encoded) {
    Widget body;

    if (encoded is String && encoded.isNotEmpty) {
      try {
        final bytes = base64Decode(encoded);
        // No zoom here, so scrolling only scrolls. Click to enlarge.
        body = GestureDetector(
          onTap: () => _openPhoto(label, bytes),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Container(
              height: 280,
              width: double.infinity,
              color: Colors.black12,
              child: Image.memory(
                bytes,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => const Center(
                  child: Text('Could not display this photo.'),
                ),
              ),
            ),
          ),
        );
      } catch (_) {
        body = const Text(
          'Could not read this photo.',
          style: TextStyle(color: _red),
        );
      }
    } else {
      body = const Text(
        'Not uploaded',
        style: TextStyle(color: _muted),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontWeight: FontWeight.w800,
            color: _ink,
          ),
        ),
        const SizedBox(height: 8),
        body,
        const SizedBox(height: 18),
      ],
    );
  }

  // Shows the vendor's ID and business permit photos to the admin.
  Future<void> _showDocuments(String uid, String name) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: _cream,
        insetPadding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 520,
            maxHeight: MediaQuery.of(ctx).size.height * 0.85,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '$name - documents',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: _ink,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded,
                          color: _charcoal),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                  future: FirebaseFirestore.instance
                      .collection('vendor_documents')
                      .doc(uid)
                      .get(),
                  builder: (context, snap) {
                    if (snap.connectionState == ConnectionState.waiting) {
                      return const Padding(
                        padding: EdgeInsets.all(40),
                        child: Center(
                          child:
                              CircularProgressIndicator(color: _orange),
                        ),
                      );
                    }

                    if (snap.hasError) {
                      return const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'Could not load the documents. Check your Firestore rules.',
                          style: TextStyle(color: _red),
                        ),
                      );
                    }

                    final data = snap.data?.data();

                    if (data == null) {
                      return const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'This vendor did not upload any documents.',
                          style: TextStyle(color: _muted),
                        ),
                      );
                    }

                    return SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _docImage('Valid ID', data['idPhoto']),
                          _docImage(
                              'Business permit', data['permitPhoto']),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Shows the vendor's profile picture, or the first letter if none.
  Widget _avatar(String name, dynamic encoded) {
    Uint8List? bytes;
    if (encoded is String && encoded.isNotEmpty) {
      try {
        bytes = base64Decode(encoded);
      } catch (_) {
        bytes = null;
      }
    }

    final avatar = CircleAvatar(
      radius: 24,
      backgroundColor: _creamDeep,
      backgroundImage: bytes == null ? null : MemoryImage(bytes),
      child: bytes == null
          ? Text(
              name.isEmpty ? '?' : name[0].toUpperCase(),
              style: const TextStyle(
                color: _orangeDark,
                fontWeight: FontWeight.bold,
              ),
            )
          : null,
    );

    if (bytes == null) return avatar;

    final photo = bytes;
    return GestureDetector(
      onTap: () => _openPhoto('profile picture', photo),
      child: avatar,
    );
  }

  Widget _vendorCard(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data();
    final status = _statusOf(d);
    final color = _statusColor(status);
    final created = d['createdAt'];
    final createdText = created is Timestamp
        ? '${created.toDate().month}/${created.toDate().day}/${created.toDate().year}'
        : '';
    final fullName = (d['fullName'] ?? 'Vendor').toString();

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _avatar(fullName, d['photoBase64']),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  fullName,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: .10),
                  borderRadius: BorderRadius.circular(30),
                ),
                child: Text(
                  _cap(status),
                  style: TextStyle(
                    color: color,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const Divider(height: 22, color: _line),
          _info('Email', (d['email'] ?? '').toString()),
          _info('Phone', (d['phone'] ?? '').toString()),
          _info('Address', (d['address'] ?? '').toString()),
          _info('Business', (d['businessName'] ?? '').toString()),
          _info('Type', (d['businessType'] ?? '').toString()),
          _info('ID photo',
              d['hasIdPhoto'] == true ? 'Uploaded' : 'Not uploaded'),
          _info('Permit',
              d['hasPermitPhoto'] == true ? 'Uploaded' : 'Not uploaded'),
          if (createdText.isNotEmpty) _info('Registered', createdText),
          if ((d['statusReason'] ?? '').toString().isNotEmpty)
            _info('Reason', d['statusReason'].toString()),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => _showDocuments(doc.id, fullName),
                icon: const Icon(Icons.badge_outlined, size: 18),
                label: const Text('View ID & Permit'),
                style: OutlinedButton.styleFrom(foregroundColor: _charcoal),
              ),
              if (status != 'approved')
                ElevatedButton(
                  onPressed: () => _setStatus(doc.reference, 'approved'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _green,
                    foregroundColor: Colors.white,
                  ),
                  child: Text(status == 'pending' ? 'Approve' : 'Reinstate'),
                ),
              if (status == 'pending')
                OutlinedButton(
                  onPressed: () async {
                    final reason = await _askReason('Reject this vendor?');
                    if (reason == null) return;
                    await _setStatus(doc.reference, 'rejected',
                        reason: reason);
                  },
                  style: OutlinedButton.styleFrom(foregroundColor: _red),
                  child: const Text('Reject'),
                ),
              if (status == 'approved')
                OutlinedButton(
                  onPressed: () async {
                    final reason = await _askReason('Suspend this vendor?');
                    if (reason == null) return;
                    await _setStatus(doc.reference, 'suspended',
                        reason: reason);
                  },
                  style: OutlinedButton.styleFrom(foregroundColor: _red),
                  child: const Text('Suspend'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _cream,
      appBar: AppBar(
        backgroundColor: _cream,
        elevation: 0,
        iconTheme: const IconThemeData(color: _charcoal),
        title: const Text(
          'Vendor Applications',
          style: TextStyle(color: _ink, fontWeight: FontWeight.w800),
        ),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _stream,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Could not load vendors. Check your Firestore rules.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: _red),
                ),
              ),
            );
          }
          if (!snapshot.hasData) {
            return const Center(
              child: CircularProgressIndicator(color: _orange),
            );
          }

          final all = snapshot.data!.docs;
          final counts = {for (final f in _filters) f: 0};
          for (final doc in all) {
            final s = _statusOf(doc.data());
            counts[s] = (counts[s] ?? 0) + 1;
          }

          final shown =
              all.where((d) => _statusOf(d.data()) == _filter).toList()
                ..sort((a, b) {
                  final ta = a.data()['createdAt'];
                  final tb = b.data()['createdAt'];
                  if (ta is Timestamp && tb is Timestamp) {
                    return tb.compareTo(ta);
                  }
                  return 0;
                });

          return Column(
            children: [
              SizedBox(
                height: 48,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    for (final f in _filters)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text('${_cap(f)} (${counts[f] ?? 0})'),
                          selected: _filter == f,
                          selectedColor: _orange.withValues(alpha: .20),
                          onSelected: (_) => setState(() => _filter = f),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: shown.isEmpty
                    ? Center(
                        child: Text(
                          'No $_filter vendors',
                          style: const TextStyle(color: _muted),
                        ),
                      )
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                        children: shown.map(_vendorCard).toList(),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}