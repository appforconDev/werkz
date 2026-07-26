import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../state/providers.dart';
import 'theme.dart';

// Form 12-A — STANDING ORDER (task 40). The operator issues a timed, per-category
// auto-approve: pick a category (READS / ROUTINE / SMALL DIFFS — NEVER
// destructive, hard line), a duration, and a mandatory approval cap. It sits ON
// TOP of the trust curve; the daemon logs every auto-approval under this order.
// Reads as a filled-in 1955 requisition blank, not a settings dialog.

Future<void> showStandingOrderSheet(BuildContext context) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Werkz.cream,
    builder: (_) => const _StandingOrderSheet(),
  );
}

// The three coverable categories. Destructive is DELIBERATELY absent — no widget
// can offer it, mirroring the daemon's hard line.
const _categories = [
  ('read', 'READS', 'Look-only: read files, ls, git status'),
  ('routine', 'ROUTINE', 'Tests, installs, builds — non-destructive commands'),
  ('small-diff', 'SMALL DIFFS', 'Edits under 20 lines in non-critical files'),
];
const _durations = [(30, '30 MIN'), (60, '1 HOUR'), (120, '2 HOURS'), (240, '4 HOURS')];
const _caps = [5, 10, 25, 50];

class _StandingOrderSheet extends ConsumerStatefulWidget {
  const _StandingOrderSheet();
  @override
  ConsumerState<_StandingOrderSheet> createState() => _StandingOrderSheetState();
}

class _StandingOrderSheetState extends ConsumerState<_StandingOrderSheet> {
  String _category = 'routine';
  int _duration = 120;
  int _cap = 10;
  bool _busy = false;
  String? _error;

  Future<void> _issue() async {
    setState(() { _busy = true; _error = null; });
    final (ok, err) = await ref.read(workshopProvider.notifier).issueStandingOrder(_category, _duration, _cap);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Standing order 12-A posted.'), duration: Duration(seconds: 2)),
      );
    } else {
      setState(() { _busy = false; _error = err ?? 'Could not issue the standing order.'; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(left: 16, right: 16, top: 14, bottom: 16 + bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Letterhead.
            Container(
              color: Werkz.manila,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: const Row(
                children: [
                  Text('W', style: TextStyle(fontFamily: Werkz.mono, fontWeight: FontWeight.w900, fontSize: 20, letterSpacing: -2)),
                  SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('FORM 12-A — STANDING ORDER',
                            style: TextStyle(fontFamily: Werkz.mono, fontWeight: FontWeight.bold, fontSize: 12, letterSpacing: 1)),
                        Text('TIMED AUTO-APPROVAL, BY CATEGORY',
                            style: TextStyle(fontFamily: Werkz.mono, fontSize: 9, color: Werkz.gunmetal, letterSpacing: 1)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            _fieldLabel('COVERS'),
            const SizedBox(height: 6),
            ..._categories.map((c) => _CategoryRow(
                  id: c.$1, label: c.$2, hint: c.$3,
                  selected: _category == c.$1,
                  onTap: () => setState(() => _category = c.$1),
                )),
            const SizedBox(height: 6),
            // The hard line, stated on the form itself.
            Row(children: [
              const Icon(Icons.block, size: 13, color: Werkz.stampRed),
              const SizedBox(width: 6),
              Expanded(
                child: Text('Destructive operations are NEVER covered — no category, no duration. They always require a stamp.',
                    style: TextStyle(fontFamily: Werkz.mono, fontSize: 10, color: Werkz.stampRed.withValues(alpha: 0.9))),
              ),
            ]),
            const SizedBox(height: 16),
            _fieldLabel('IN FORCE FOR'),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final d in _durations)
                _Chip(label: d.$2, selected: _duration == d.$1, onTap: () => setState(() => _duration = d.$1)),
            ]),
            const SizedBox(height: 16),
            _fieldLabel('APPROVAL CAP (MANDATORY)'),
            const SizedBox(height: 4),
            const Text('The order tears itself down after this many auto-approvals — it can never approve a whole session blind.',
                style: TextStyle(fontFamily: Werkz.mono, fontSize: 10, color: Werkz.steel)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final c in _caps)
                _Chip(label: '$c', selected: _cap == c, onTap: () => setState(() => _cap = c)),
            ]),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Row(children: [
                const Icon(Icons.error_outline, size: 14, color: Werkz.stampRed),
                const SizedBox(width: 6),
                Expanded(child: Text(_error!, style: const TextStyle(fontFamily: Werkz.mono, fontSize: 11, color: Werkz.stampRed))),
              ]),
            ],
            const SizedBox(height: 18),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Werkz.approvalGreen, padding: const EdgeInsets.symmetric(vertical: 14)),
              onPressed: _busy ? null : _issue,
              child: _busy
                  ? const SizedBox(height: 16, width: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('⬢ POST STANDING ORDER', style: TextStyle(fontFamily: Werkz.mono, fontWeight: FontWeight.w900, letterSpacing: 2)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _fieldLabel(String s) => Text(s,
      style: const TextStyle(fontFamily: Werkz.mono, fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 2, color: Werkz.machine));
}

class _CategoryRow extends StatelessWidget {
  final String id, label, hint;
  final bool selected;
  final VoidCallback onTap;
  const _CategoryRow({required this.id, required this.label, required this.hint, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? Werkz.machine : Werkz.manila,
            border: Border.all(color: selected ? Werkz.approvalGreen : Werkz.gunmetal, width: selected ? 2 : 1),
          ),
          child: Row(children: [
            Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                size: 16, color: selected ? Werkz.approvalGreen : Werkz.gunmetal),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label,
                      style: TextStyle(fontFamily: Werkz.mono, fontSize: 12, fontWeight: FontWeight.w900, letterSpacing: 1,
                          color: selected ? Werkz.cream : Werkz.machine)),
                  Text(hint,
                      style: TextStyle(fontFamily: Werkz.mono, fontSize: 9,
                          color: selected ? Werkz.carbon : Werkz.gunmetal)),
                ],
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _Chip({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? Werkz.machine : Werkz.manila,
          border: Border.all(color: selected ? Werkz.approvalGreen : Werkz.gunmetal, width: selected ? 2 : 1),
        ),
        child: Text(label,
            style: TextStyle(fontFamily: Werkz.mono, fontSize: 12, fontWeight: FontWeight.bold, letterSpacing: 1,
                color: selected ? Werkz.cream : Werkz.machine)),
      ),
    );
  }
}
