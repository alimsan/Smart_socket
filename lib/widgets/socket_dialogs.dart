import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/smart_socket.dart';
import '../services/cozylife_protocol.dart';

class SocketFormResult {
  const SocketFormResult({
    required this.name,
    required this.ip,
    required this.port,
  });

  final String name;
  final String ip;
  final int port;
}

/// Dialog tambah atau edit nama & IP smart socket.
Future<SocketFormResult?> showSocketFormDialog(
  BuildContext context, {
  SmartSocket? initial,
}) {
  final formKey = GlobalKey<FormState>();
  final nameController = TextEditingController(text: initial?.name ?? '');
  final ipController = TextEditingController(text: initial?.ip ?? '192.168.1.');
  final portController = TextEditingController(
    text: (initial?.port ?? CozyLifeProtocol.defaultPort).toString(),
  );

  return showDialog<SocketFormResult>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: Text(initial == null ? 'Tambah Smart Socket' : 'Ubah Smart Socket'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: nameController,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Nama Socket',
                  hintText: 'Misal: Ruang Tamu / AC Kamar',
                  border: OutlineInputBorder(),
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Nama socket tidak boleh kosong';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: ipController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Alamat IP Lokal',
                  hintText: '192.168.1.3',
                  border: OutlineInputBorder(),
                ),
                validator: (value) {
                  final text = value?.trim() ?? '';
                  if (!_isValidIpv4(text)) {
                    return 'Masukkan alamat IPv4 yang valid';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: portController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Port TCP',
                  border: OutlineInputBorder(),
                ),
                validator: (value) {
                  final parsed = int.tryParse(value?.trim() ?? '');
                  if (parsed == null || parsed <= 0 || parsed > 65535) {
                    return 'Port harus antara 1 - 65535';
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              Navigator.of(dialogContext).pop(
                SocketFormResult(
                  name: nameController.text.trim(),
                  ip: ipController.text.trim(),
                  port: int.parse(portController.text.trim()),
                ),
              );
            },
            child: const Text('Simpan'),
          ),
        ],
      );
    },
  );
}

/// Dialog konfirmasi prefix subnet sebelum memindai LAN port 5555.
Future<String?> showScanLanDialog(
  BuildContext context, {
  required String initialPrefix,
}) {
  final controller = TextEditingController(text: initialPrefix);
  final formKey = GlobalKey<FormState>();

  return showDialog<String>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: const Text('Scan Jaringan Wi-Fi'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Aplikasi akan memindai alamat .1 sampai .254 pada port TCP 5555 untuk menemukan socket CozyLife.',
                style: TextStyle(fontSize: 13, color: Color(0xFFCBD5E1)),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: controller,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Prefix Subnet',
                  hintText: '192.168.1',
                  border: OutlineInputBorder(),
                ),
                validator: (value) {
                  final parts = (value ?? '').trim().split('.');
                  if (parts.length != 3 ||
                      parts.any((p) {
                        final n = int.tryParse(p);
                        return n == null || n < 0 || n > 255;
                      })) {
                    return 'Format subnet harus 3 oktet (misal 192.168.1)';
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Batal'),
          ),
          FilledButton.icon(
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              Navigator.of(dialogContext).pop(controller.text.trim());
            },
            icon: const Icon(Icons.radar),
            label: const Text('Mulai Scan'),
          ),
        ],
      );
    },
  );
}

Future<bool> showConfirmMasterActionDialog(
  BuildContext context, {
  required bool turnOn,
  required int count,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: Text(turnOn ? 'Nyalakan Semua Socket?' : 'Matikan Semua Socket?'),
        content: Text(
          turnOn
              ? 'Semua $count socket terdaftar akan dinyalakan sekaligus.'
              : 'Semua $count socket terdaftar akan dimatikan sekaligus.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor:
                  turnOn ? const Color(0xFF10B981) : const Color(0xFFEF4444),
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(turnOn ? 'Nyalakan' : 'Matikan'),
          ),
        ],
      );
    },
  );
  return result ?? false;
}

Future<bool> showConfirmDeleteDialog(
  BuildContext context, {
  required SmartSocket socket,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: const Text('Hapus Socket?'),
        content: Text('Hapus "${socket.name}" (${socket.ip}) dari daftar?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFEF4444),
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Hapus'),
          ),
        ],
      );
    },
  );
  return result ?? false;
}

/// Dialog menampilkan JSON starter saat ini dengan tombol salin ke clipboard.
Future<void> showExportStarterJsonDialog(
  BuildContext context, {
  required String jsonText,
}) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: const Text('Starter JSON Konfigurasi'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF0F172A),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
              ),
              child: SelectableText(
                jsonText,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12,
                  color: Color(0xFFCBD5E1),
                ),
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Tutup'),
          ),
          FilledButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: jsonText));
              if (dialogContext.mounted) {
                Navigator.of(dialogContext).pop();
              }
            },
            icon: const Icon(Icons.copy, size: 18),
            label: const Text('Salin JSON'),
          ),
        ],
      );
    },
  );
}

/// Dialog untuk menempel/mengimpor JSON starter konfigurasi smart socket.
Future<String?> showImportStarterJsonDialog(BuildContext context) {
  final controller = TextEditingController();
  final formKey = GlobalKey<FormState>();

  return showDialog<String>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: const Text('Import Starter JSON'),
        content: SizedBox(
          width: 480,
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Tempel JSON format {"sockets": [...]} atau array [...] untuk mengganti daftar socket.',
                  style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: controller,
                  maxLines: 10,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                  decoration: const InputDecoration(
                    hintText: '{"sockets": [{"name": "Socket 1", "ip": "192.168.1.3"}]}',
                    border: OutlineInputBorder(),
                  ),
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) {
                      return 'JSON tidak boleh kosong';
                    }
                    return null;
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () async {
              final data = await Clipboard.getData('text/plain');
              if (data?.text != null) {
                controller.text = data!.text!;
              }
            },
            icon: const Icon(Icons.paste, size: 18),
            label: const Text('Tempel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              Navigator.of(dialogContext).pop(controller.text.trim());
            },
            child: const Text('Import'),
          ),
        ],
      );
    },
  );
}

/// Dialog konfirmasi reset daftar socket kembali ke isi `assets/smart_sockets_starter.json`.
Future<bool> showConfirmResetStarterDialog(BuildContext context) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: const Text('Reset ke Starter JSON?'),
        content: const Text(
          'Daftar socket saat ini akan dikembalikan ke konfigurasi bawaan di smart_sockets_starter.json.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Reset'),
          ),
        ],
      );
    },
  );
  return result ?? false;
}

bool _isValidIpv4(String ip) {
  final parts = ip.split('.');
  if (parts.length != 4) return false;
  for (final part in parts) {
    final numVal = int.tryParse(part);
    if (numVal == null || numVal < 0 || numVal > 255) return false;
  }
  return true;
}
