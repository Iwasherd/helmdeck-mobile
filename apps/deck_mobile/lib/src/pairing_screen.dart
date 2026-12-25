import 'package:flutter/material.dart';

import 'app_state.dart';
import 'qr_pairing_scanner.dart';

class PairingScreen extends StatefulWidget {
  const PairingScreen({required this.state, this.onPaired, super.key});

  final DeckMobileState state;
  final VoidCallback? onPaired;

  @override
  State<PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends State<PairingScreen> {
  final payload = TextEditingController();
  final deviceName = TextEditingController(text: 'iPhone');
  bool manualExpanded = false;

  @override
  void dispose() {
    payload.dispose();
    deviceName.dispose();
    super.dispose();
  }

  Future<void> scanAndPair() async {
    final scanned = await Navigator.of(
      context,
    ).push<String>(MaterialPageRoute(builder: (_) => const QrPairingScanner()));
    if (!mounted || scanned == null) return;
    payload.text = scanned;
    await submit(scanned);
  }

  Future<void> submit(String value) async {
    final paired = await widget.state.pair(value, deviceName.text);
    if (mounted && paired) widget.onPaired?.call();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Add computer'),
        automaticallyImplyLeading: Navigator.of(context).canPop(),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 36),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      width: 74,
                      height: 74,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: colors.primaryContainer,
                        borderRadius: BorderRadius.circular(22),
                      ),
                      child: Icon(
                        Icons.qr_code_2_rounded,
                        size: 42,
                        color: colors.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(height: 22),
                    Text(
                      'Connect to Helmdeck',
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Scan the short-lived pairing code from Helmdeck Settings. You can add several computers and keep them connected at the same time.',
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: colors.onSurfaceVariant,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 24),
                    TextField(
                      controller: deviceName,
                      decoration: const InputDecoration(
                        labelText: 'This device name',
                        prefixIcon: Icon(Icons.phone_iphone_rounded),
                      ),
                      textInputAction: TextInputAction.done,
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: widget.state.busy ? null : scanAndPair,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(52),
                      ),
                      icon: const Icon(Icons.qr_code_scanner_rounded),
                      label: Text(
                        widget.state.busy
                            ? widget.state.status
                            : 'Scan pairing QR',
                      ),
                    ),
                    const SizedBox(height: 16),
                    Card.outlined(
                      margin: EdgeInsets.zero,
                      child: Column(
                        children: [
                          ListTile(
                            title: const Text('Paste pairing payload'),
                            subtitle: const Text('Manual fallback'),
                            trailing: Icon(
                              manualExpanded
                                  ? Icons.expand_less
                                  : Icons.expand_more,
                            ),
                            onTap: () => setState(
                              () => manualExpanded = !manualExpanded,
                            ),
                          ),
                          AnimatedCrossFade(
                            duration: const Duration(milliseconds: 180),
                            crossFadeState: manualExpanded
                                ? CrossFadeState.showSecond
                                : CrossFadeState.showFirst,
                            firstChild: const SizedBox(width: double.infinity),
                            secondChild: Padding(
                              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                              child: Column(
                                children: [
                                  TextField(
                                    controller: payload,
                                    decoration: const InputDecoration(
                                      labelText: 'Pairing payload',
                                      alignLabelWithHint: true,
                                    ),
                                    minLines: 5,
                                    maxLines: 10,
                                    keyboardType: TextInputType.multiline,
                                  ),
                                  const SizedBox(height: 10),
                                  FilledButton.tonal(
                                    onPressed: widget.state.busy
                                        ? null
                                        : () => submit(payload.text),
                                    child: const Text('Pair manually'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (widget.state.status != 'ready' &&
                        !widget.state.busy) ...[
                      const SizedBox(height: 14),
                      Text(
                        widget.state.status,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: widget.state.status == 'Connected'
                              ? Theme.of(context).colorScheme.tertiary
                              : colors.error,
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),
                    Text(
                      'Credentials are encrypted in iOS Keychain. Photos taken from the composer stay in the app cache and are not saved to Photos.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
