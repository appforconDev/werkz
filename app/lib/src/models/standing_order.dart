// Standing Order (Form 12-A) — the app-side view of a timed, per-category
// auto-approve the operator issued (task 40). Game-safe: category + counts +
// timestamps only, never a raw repo string. Mirrors the daemon's StandingOrderView.

class StandingOrder {
  final String id;
  final String category; // 'read' | 'routine' | 'small-diff'
  final DateTime issuedAt;
  final DateTime expiresAt;
  final int durationMinutes;
  final int cap;
  final int used;

  const StandingOrder({
    required this.id,
    required this.category,
    required this.issuedAt,
    required this.expiresAt,
    required this.durationMinutes,
    required this.cap,
    required this.used,
  });

  factory StandingOrder.fromJson(Map<String, dynamic> j) => StandingOrder(
        id: j['id'] as String? ?? '',
        category: j['category'] as String? ?? 'routine',
        issuedAt: DateTime.tryParse(j['issuedAt'] as String? ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0),
        expiresAt: DateTime.tryParse(j['expiresAt'] as String? ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0),
        durationMinutes: (j['durationMinutes'] as num?)?.toInt() ?? 0,
        cap: (j['cap'] as num?)?.toInt() ?? 0,
        used: (j['used'] as num?)?.toInt() ?? 0,
      );

  /// Approvals still available before the cap tears the order down.
  int get approvalsLeft => (cap - used).clamp(0, cap);

  /// The human category as it reads on the form / notice.
  String get categoryLabel => switch (category) {
        'read' => 'READS',
        'routine' => 'ROUTINE',
        'small-diff' => 'SMALL DIFFS',
        _ => category.toUpperCase(),
      };

  /// Time left until the wall-clock expiry, given [now] (injected so goldens are
  /// deterministic). Never negative.
  Duration remaining(DateTime now) {
    final d = expiresAt.difference(now);
    return d.isNegative ? Duration.zero : d;
  }

  /// A dry "1h 58m" / "12m" readout of the time left.
  String remainingLabel(DateTime now) {
    final d = remaining(now);
    if (d == Duration.zero) return 'EXPIRING';
    final h = d.inHours;
    final m = d.inMinutes % 60;
    if (h > 0) return '${h}h ${m}m';
    if (d.inMinutes > 0) return '${d.inMinutes}m';
    return '<1m';
  }
}
