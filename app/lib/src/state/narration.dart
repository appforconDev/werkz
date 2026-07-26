import '../models/werkz_event.dart';

// Dry-log templates (event-model.md §4.1 routine class). No LLM yet — this is
// the deterministic P2 stand-in: turn an event into one dry bureaucratic line.
// Never surfaces raw repo strings (§4.3) — only categories from the payload.
String narrate(WerkzEvent e) {
  final p = e.payload;
  // Task 38: synthetic local LOG lines (filing outcomes) carry their own text.
  final local = p['localText'] as String?;
  if (local != null) return local;
  final room = p['room'] as String?;
  final tool = p['toolCategory'] as String?;
  switch (e.eventType) {
    case 'task.started':
      return switch (room) {
        'archive' => 'Records clerk pulls a folder.',
        'test-workshop' => 'Test bench powers up.',
        _ => 'Worker takes station${tool != null ? ' ($tool)' : ''}.',
      };
    case 'decision.requested':
      final cls = p['decisionClass'];
      final cat = p['destructiveCategory'];
      return 'Requisition filed — $cls${cat != null ? ' ($cat)' : ''}. Awaiting stamp.';
    case 'decision.approved':
      return 'Requisition APPROVED. Filed.';
    // Task 40: auto-approved UNDER a standing order — the LOG must name WHICH
    // order acted in the operator's stead (spurbarhet), never a bare "auto".
    case 'decision.auto':
      final so = p['standingOrder'];
      final cls = p['decisionClass'];
      if (so is Map) {
        final cat = so['category'];
        final used = so['used'];
        final cap = so['cap'];
        return 'Auto-approved ($cls) UNDER standing order 12-A [$cat, $used/$cap]. Filed.';
      }
      return 'Auto-approved ($cls) under a standing order. Filed.';
    case 'standing-order.issued':
      final so = p['standingOrder'];
      final cat = so is Map ? so['category'] : null;
      final cap = so is Map ? so['cap'] : null;
      return 'Standing order 12-A POSTED — auto-approve $cat, cap $cap.';
    case 'standing-order.revoked':
      final so = p['standingOrder'];
      final cat = so is Map ? so['category'] : null;
      return 'Standing order 12-A TORN DOWN ($cat) — auto-approve ended.';
    case 'standing-order.expired':
      final so = p['standingOrder'];
      final cat = so is Map ? so['category'] : null;
      final reason = p['reason'] == 'cap' ? 'cap reached' : 'time elapsed';
      return 'Standing order 12-A EXPIRED ($cat, $reason) — back to normal routing.';
    case 'decision.denied':
      return 'Requisition DENIED. Returned to sender.';
    case 'decision.superseded':
      return 'Requisition withdrawn — the terminal handled it.';
    case 'session.mode':
      return p['autopilot'] == true
          ? 'Notice: workshop switched to autopilot.'
          : 'Notice: manual oversight restored.';
    case 'worker.dispatched':
      return 'Work order dispatched — a worker reports for duty.';
    case 'job.completed':
      final turns = p['turns'];
      return 'Work order completed${turns != null ? ' ($turns turns)' : ''}. Filed.';
    case 'job.failed':
      return switch (p['reason']) {
        'agent-unavailable' => 'Work order FAILED — Claude Code could not be started.',
        'nonzero-exit' => 'Work order FAILED — the job exited with an error.',
        _ => 'Work order FAILED. See the workshop terminal.',
      };
    default:
      return e.eventType;
  }
}
