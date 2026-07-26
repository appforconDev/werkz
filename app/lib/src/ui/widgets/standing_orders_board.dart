import 'package:flutter/material.dart';
import '../../models/standing_order.dart';
import '../theme.dart';

// Standing Orders board (Form 12-A, task 40) — the posted notices on the
// workshop wall. ALWAYS VISIBLE, never hidden in a menu: while an order is in
// force it hangs here as a slip with its readout (category · time left ·
// approvals left). A swipe OR the ✕ tears it down INSTANTLY (revocation is never
// deferred). The header issues a new Form 12-A. Reads as a steel clipboard.

class StandingOrdersBoard extends StatelessWidget {
  final List<StandingOrder> orders;
  final DateTime now; // injected so goldens are deterministic
  final VoidCallback onIssue;
  final void Function(String id) onRevoke;
  const StandingOrdersBoard({
    super.key,
    required this.orders,
    required this.now,
    required this.onIssue,
    required this.onRevoke,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Werkz.machine,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Steel header — the clipboard nameplate + the ISSUE affordance.
          InkWell(
            onTap: onIssue,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
              child: Row(children: [
                const Icon(Icons.push_pin, size: 13, color: Werkz.steel),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text('STANDING ORDERS · FORM 12-A',
                      style: TextStyle(fontFamily: Werkz.mono, fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 1.5, color: Werkz.cream)),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(border: Border.all(color: Werkz.approvalGreen, width: 1)),
                  child: const Text('＋ ISSUE',
                      style: TextStyle(fontFamily: Werkz.mono, fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 1, color: Werkz.approvalGreen)),
                ),
              ]),
            ),
          ),
          if (orders.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(12, 0, 12, 7),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('NONE POSTED — the trust ladder governs approvals.',
                    style: TextStyle(fontFamily: Werkz.mono, fontSize: 9, color: Werkz.steel)),
              ),
            )
          else
            ...orders.map((o) => _OrderSlip(order: o, now: now, onRevoke: () => onRevoke(o.id))),
        ],
      ),
    );
  }
}

class _OrderSlip extends StatelessWidget {
  final StandingOrder order;
  final DateTime now;
  final VoidCallback onRevoke;
  const _OrderSlip({required this.order, required this.now, required this.onRevoke});

  @override
  Widget build(BuildContext context) {
    return Dismissible(
      key: ValueKey('so-${order.id}'),
      // Either swipe tears the notice down — revocation is instant, so no confirm.
      onDismissed: (_) => onRevoke(),
      background: _tearBg(Alignment.centerLeft),
      secondaryBackground: _tearBg(Alignment.centerRight),
      child: Container(
        margin: const EdgeInsets.fromLTRB(8, 0, 8, 6),
        padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
        decoration: BoxDecoration(
          color: Werkz.manila,
          border: Border.all(color: Werkz.gunmetal, width: 1),
        ),
        child: Row(children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    color: Werkz.approvalGreen,
                    child: const Text('IN FORCE',
                        style: TextStyle(fontFamily: Werkz.mono, fontSize: 8, fontWeight: FontWeight.w900, letterSpacing: 1, color: Werkz.cream)),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text('AUTO-APPROVE ${order.categoryLabel}',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontFamily: Werkz.mono, fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 0.5, color: Werkz.machine)),
                  ),
                ]),
                const SizedBox(height: 3),
                Wrap(spacing: 12, runSpacing: 2, children: [
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.schedule, size: 11, color: Werkz.gunmetal),
                    const SizedBox(width: 3),
                    Text('${order.remainingLabel(now)} LEFT',
                        style: const TextStyle(fontFamily: Werkz.mono, fontSize: 10, color: Werkz.gunmetal)),
                  ]),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.check_box_outlined, size: 11, color: Werkz.gunmetal),
                    const SizedBox(width: 3),
                    Text('${order.approvalsLeft}/${order.cap} LEFT',
                        style: const TextStyle(fontFamily: Werkz.mono, fontSize: 10, color: Werkz.gunmetal)),
                  ]),
                ]),
              ],
            ),
          ),
          // Explicit tap-to-tear-down, for those who don't swipe.
          IconButton(
            onPressed: onRevoke,
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            tooltip: 'Tear down',
            icon: const Icon(Icons.close, color: Werkz.stampRed),
          ),
        ]),
      ),
    );
  }

  Widget _tearBg(Alignment align) => Container(
        alignment: align,
        color: Werkz.stampRed.withValues(alpha: 0.22),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: const Text('TEAR DOWN',
            style: TextStyle(fontFamily: Werkz.mono, fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 2, color: Werkz.stampRed)),
      );
}
