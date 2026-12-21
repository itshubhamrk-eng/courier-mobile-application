import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'thermal_printer.dart';

/// Bottom sheet that prints a 72×60 mm label PDF on a paired Bluetooth label printer.
Future<void> showThermalPrintSheet(BuildContext context, Uint8List pdf) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => ThermalPrintSheet(pdf: pdf),
);

class ThermalPrintSheet extends ConsumerStatefulWidget {
  const ThermalPrintSheet({super.key, required this.pdf});
  final Uint8List pdf;

  @override
  ConsumerState<ThermalPrintSheet> createState() => _ThermalPrintSheetState();
}

class _ThermalPrintSheetState extends ConsumerState<ThermalPrintSheet> {
  List<BtDevice>? _devices;
  String? _mac;
  bool _upsideDown = false;
  bool _busy = false;
  String? _error;

  ThermalPrinter get _printer => ref.read(thermalPrinterProvider);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _error = null;
      _devices = null;
    });
    try {
      final saved = await _printer.saved();
      final devices = await _printer.paired();
      if (!mounted) return;
      setState(() {
        _devices = devices;
        _upsideDown = saved?.upsideDown ?? false;
        _mac = devices.any((d) => d.mac == saved?.mac) ? saved!.mac : devices.firstOrNull?.mac;
      });
    } on PrinterException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _devices = const [];
        });
      }
    }
  }

  Future<void> _print() async {
    final d = _devices!.firstWhere((d) => d.mac == _mac);
    final choice = (name: d.name, mac: d.mac, upsideDown: _upsideDown);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _printer.save(choice);
      final n = await _printer.printLabels(widget.pdf, choice);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      messenger.showSnackBar(SnackBar(content: Text('$n label${n == 1 ? '' : 's'} sent to ${d.name}')));
    } on PrinterException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final devices = _devices;
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Print on Bluetooth printer', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text('72 × 60 mm label roll', style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            if (devices == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (devices.isEmpty && _error == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'No paired printer. Turn the printer on, pair it in Android Settings › Bluetooth '
                  '(PIN 0000), then tap Refresh.',
                ),
              )
            else
              RadioGroup<String>(
                groupValue: _mac,
                onChanged: (v) => _busy ? null : setState(() => _mac = v),
                child: Column(
                  children: [
                    for (final d in devices)
                      RadioListTile<String>(
                        value: d.mac,
                        title: Text(d.name),
                        subtitle: Text(d.mac),
                        contentPadding: EdgeInsets.zero,
                      ),
                  ],
                ),
              ),
            if (devices != null && devices.isNotEmpty)
              SwitchListTile(
                value: _upsideDown,
                onChanged: _busy ? null : (v) => setState(() => _upsideDown = v),
                title: const Text('Print upside down'),
                subtitle: const Text('Turn on if labels come out the wrong way round'),
                contentPadding: EdgeInsets.zero,
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                TextButton.icon(
                  onPressed: _busy ? null : _load,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Refresh'),
                ),
                const Spacer(),
                if (devices != null && devices.isNotEmpty)
                  FilledButton.icon(
                    onPressed: _busy || _mac == null ? null : _print,
                    icon: _busy
                        ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.print),
                    label: const Text('Print labels'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
