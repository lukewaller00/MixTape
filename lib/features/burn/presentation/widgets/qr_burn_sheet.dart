import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../../core/theme/theme.dart';

/// Sender QR Burn Code display sheet (`BURN1:<base64url_nopad>`) using `qr_flutter`
/// (`docs/PRD.md` §5, `docs/WORK_ORDERS.md` WO-4).
class QrBurnDisplaySheet extends StatelessWidget {
  const QrBurnDisplaySheet({
    super.key,
    required this.qrPayload,
    required this.albumTitle,
    this.endpointHint,
    this.hotspotSsid,
  });

  final String qrPayload;
  final String albumTitle;
  final String? endpointHint;
  final String? hotspotSsid;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('BURN CODE • QR FALLBACK', style: BurnTextStyles.rackLabel),
            const SizedBox(height: 6),
            Text(
              albumTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            const Text(
              'Have your friend open Receive CD → Scan Burn Code to connect directly over encrypted Wi-Fi.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: BurnColors.textSecondary),
            ),
            const SizedBox(height: 18),
            // High-contrast QR container with quiet zone
            Container(
              key: const Key('qr_burn_code_card'),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: BurnColors.laserAmber,
                  width: 2.5,
                ),
                boxShadow: [
                  BoxShadow(
                    color: BurnColors.laserAmber.withValues(alpha: 0.25),
                    blurRadius: 24,
                  ),
                ],
              ),
              child: QrImageView(
                data: qrPayload,
                version: QrVersions.auto,
                size: 216,
                backgroundColor: Colors.white,
                eyeStyle: const QrEyeStyle(
                  eyeShape: QrEyeShape.square,
                  color: Color(0xFF0C0C0F),
                ),
                dataModuleStyle: const QrDataModuleStyle(
                  dataModuleShape: QrDataModuleShape.square,
                  color: Color(0xFF0C0C0F),
                ),
              ),
            ),
            if (endpointHint != null || hotspotSsid != null) ...[
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: BurnColors.cabinetElevated,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: BurnColors.cabinetBorder),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (endpointHint != null)
                      Text(
                        'Endpoint: $endpointHint',
                        style: BurnTextStyles.deckReadoutMuted,
                      ),
                    if (hotspotSsid != null)
                      Text(
                        'Direct Hotspot: $hotspotSsid',
                        style: BurnTextStyles.deckReadoutMuted.copyWith(
                          color: BurnColors.laserCyan,
                        ),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('qr_copy_payload_btn'),
                    onPressed: () {
                      BurnHaptics.tap();
                      Clipboard.setData(ClipboardData(text: qrPayload));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Burn Code copied to clipboard')),
                      );
                    },
                    icon: const Icon(Icons.copy_rounded, size: 17),
                    label: const Text('Copy Code'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Done'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Receiver QR Burn Code scanner sheet wrapping `mobile_scanner`, plus a
/// manual "Paste Burn Code" fallback for emulators or camera-denied devices.
class QrBurnScannerSheet extends StatefulWidget {
  const QrBurnScannerSheet({
    super.key,
    required this.onCodeScanned,
    this.enableCamera = true,
  });

  final ValueChanged<String> onCodeScanned;

  /// Can be disabled in headless widget tests while still testing manual entry.
  final bool enableCamera;

  @override
  State<QrBurnScannerSheet> createState() => _QrBurnScannerSheetState();
}

class _QrBurnScannerSheetState extends State<QrBurnScannerSheet> {
  final TextEditingController _manualController = TextEditingController();
  bool _handled = false;
  String? _validationError;

  @override
  void dispose() {
    _manualController.dispose();
    super.dispose();
  }

  void _submitCode(String raw) {
    if (_handled) return;
    final trimmed = raw.trim();
    if (!trimmed.startsWith('BURN1:')) {
      setState(() {
        _validationError = 'Expected a BurnDrop QR code starting with "BURN1:"';
      });
      return;
    }
    _handled = true;
    BurnHaptics.lockOnPulse();
    widget.onCodeScanned(trimmed);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        bottom: MediaQuery.viewInsetsOf(context).bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('SCAN BURN CODE', style: BurnTextStyles.rackLabel),
            const SizedBox(height: 6),
            const Text(
              'Point at your friend\'s Burn Code',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 14),
            if (widget.enableCamera)
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  height: 230,
                  width: double.infinity,
                  color: BurnColors.cabinetBg,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      MobileScanner(
                        onDetect: (capture) {
                          for (final barcode in capture.barcodes) {
                            final value = barcode.rawValue;
                            if (value != null && value.startsWith('BURN1:')) {
                              _submitCode(value);
                              break;
                            }
                          }
                        },
                        errorBuilder: (context, error, child) {
                          return Center(
                            child: Padding(
                              padding: const EdgeInsets.all(20),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.videocam_off_rounded,
                                    size: 34,
                                    color: BurnColors.textSecondary,
                                  ),
                                  const SizedBox(height: 8),
                                  const Text(
                                    'Camera unavailable or permission denied',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(fontWeight: FontWeight.w700),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Paste a BURN1: code below to connect manually.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: BurnColors.textSecondary
                                          .withValues(alpha: 0.9),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                      // Subtle target reticle
                      IgnorePointer(
                        child: Center(
                          child: Container(
                            width: 164,
                            height: 164,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: BurnColors.laserCyan.withValues(alpha: 0.85),
                                width: 2,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 16),
            const Text(
              'OR PASTE BURN CODE',
              style: BurnTextStyles.rackLabel,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('qr_manual_input_field'),
                    controller: _manualController,
                    decoration: InputDecoration(
                      hintText: 'BURN1:...',
                      errorText: _validationError,
                    ),
                    onChanged: (_) {
                      if (_validationError != null) {
                        setState(() => _validationError = null);
                      }
                    },
                    onSubmitted: _submitCode,
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton(
                  key: const Key('qr_manual_connect_btn'),
                  onPressed: () => _submitCode(_manualController.text),
                  child: const Text('Join'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
