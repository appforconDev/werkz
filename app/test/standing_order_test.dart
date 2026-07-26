// Task 40 app side — Standing Order (Form 12-A): the posted notice appears on a
// LIVE issued event and tears down on revoke/expire; replay never resurrects it
// (16 B); the welcome snapshot seeds it; the LOG names WHICH order auto-approved
// (spurbarhet); the board swipe/✕ revokes; the controller issue/revoke wire the
// daemon and update the wall optimistically.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:werkz_app/src/daemon/daemon_client.dart';
import 'package:werkz_app/src/models/pairing_payload.dart';
import 'package:werkz_app/src/models/standing_order.dart';
import 'package:werkz_app/src/models/werkz_event.dart';
import 'package:werkz_app/src/state/narration.dart';
import 'package:werkz_app/src/state/providers.dart';
import 'package:werkz_app/src/ui/theme.dart';
import 'package:werkz_app/src/ui/widgets/standing_orders_board.dart';

class _FakeClient extends DaemonClient {
  _FakeClient()
      : super(payload: const PairingPayload(host: '127.0.0.1', port: 1, token: 't'), sessionToken: 's');
  @override
  void connect() {}
  @override
  void dispose() {}
}

class _FakeStorage extends FlutterSecureStorage {
  const _FakeStorage();
  static final Map<String, String> _store = {
    'werkz.sessionToken': 'sess', 'werkz.host': '127.0.0.1', 'werkz.port': '47100',
    'werkz.pairToken': 'tok', 'werkz.seenFirstRun': '1',
  };
  @override
  Future<String?> read({required String key, dynamic iOptions, dynamic aOptions, dynamic lOptions, dynamic webOptions, dynamic mOptions, dynamic wOptions}) async => _store[key];
}

WerkzEvent _ev(String id, String type, Map<String, dynamic> p) =>
    WerkzEvent(eventId: id, timestamp: '2026-07-26T00:00:00.000Z', eventType: type, severity: 'info', workerId: null, payload: p);

Map<String, dynamic> _orderView(String id, String category, {int cap = 10, int used = 0}) => {
      'id': id, 'formNo': '12-A', 'category': category,
      'issuedAt': '2026-07-26T12:00:00.000Z', 'expiresAt': '2026-07-26T14:00:00.000Z',
      'durationMinutes': 120, 'cap': cap, 'used': used,
    };

Future<(ProviderContainer, _FakeClient)> _boot() async {
  late _FakeClient fake;
  final container = ProviderContainer(overrides: [
    secureStorageProvider.overrideWithValue(const _FakeStorage()),
    daemonClientBuilderProvider.overrideWithValue((p) => fake = _FakeClient()),
  ]);
  addTearDown(container.dispose);
  await container.read(pairingControllerProvider.future);
  container.read(workshopProvider);
  await Future<void>.delayed(Duration.zero);
  return (container, fake);
}

void main() {
  tearDown(() {
    DaemonClient.issueStandingOrderOverride = null;
    DaemonClient.revokeStandingOrderOverride = null;
  });

  test('a LIVE standing-order.issued raises the posted notice', () async {
    final (container, fake) = await _boot();
    fake.onEvent!(_ev('e1', 'standing-order.issued', {'standingOrder': _orderView('so1', 'routine')}), false);
    final orders = container.read(workshopProvider).standingOrders;
    expect(orders.length, 1);
    expect(orders.first.category, 'routine');
  });

  test('a LIVE revoke/expire tears the notice down', () async {
    final (container, fake) = await _boot();
    fake.onEvent!(_ev('e1', 'standing-order.issued', {'standingOrder': _orderView('so1', 'routine')}), false);
    fake.onEvent!(_ev('e2', 'standing-order.expired', {'standingOrder': _orderView('so1', 'routine'), 'reason': 'cap'}), false);
    expect(container.read(workshopProvider).standingOrders, isEmpty);
  });

  test('REPLAY never resurrects a notice — the snapshot is the truth (16 B)', () async {
    final (container, fake) = await _boot();
    // A replayed issued event must NOT add to the live notice board.
    fake.onEvent!(_ev('e1', 'standing-order.issued', {'standingOrder': _orderView('so1', 'routine')}), true);
    expect(container.read(workshopProvider).standingOrders, isEmpty);
    // But it IS logged (durable history in the feed).
    expect(container.read(workshopProvider).feed.any((e) => e.eventType == 'standing-order.issued'), isTrue);
  });

  test('the welcome snapshot seeds the notice (survives reconnect)', () async {
    final (container, fake) = await _boot();
    fake.onStandingOrders!([StandingOrder.fromJson(_orderView('so1', 'small-diff', cap: 5, used: 2))]);
    final orders = container.read(workshopProvider).standingOrders;
    expect(orders.length, 1);
    expect(orders.first.approvalsLeft, 3);
  });

  test('LOG spurbarhet: decision.auto names WHICH order approved it', () {
    final line = narrate(_ev('e1', 'decision.auto', {
      'decisionClass': 'routine',
      'standingOrder': {'category': 'routine', 'used': 2, 'cap': 10},
    }));
    expect(line, contains('UNDER standing order 12-A'));
    expect(line, contains('routine'));
    expect(line, contains('2/10'));
  });

  test('controller issueStandingOrder posts optimistically on success', () async {
    DaemonClient.issueStandingOrderOverride = (cat, dur, cap) async =>
        (StandingOrder.fromJson(_orderView('so9', cat, cap: cap)), null);
    final (container, _) = await _boot();
    final (ok, err) = await container.read(workshopProvider.notifier).issueStandingOrder('routine', 120, 10);
    expect(ok, isTrue);
    expect(err, isNull);
    expect(container.read(workshopProvider).standingOrders.single.id, 'so9');
  });

  test('controller issueStandingOrder surfaces a daemon rejection (destructive/no-cap)', () async {
    DaemonClient.issueStandingOrderOverride = (cat, dur, cap) async => (null, 'category cannot be standing-ordered');
    final (container, _) = await _boot();
    final (ok, err) = await container.read(workshopProvider.notifier).issueStandingOrder('destructive', 120, 10);
    expect(ok, isFalse);
    expect(err, contains('cannot be standing-ordered'));
    expect(container.read(workshopProvider).standingOrders, isEmpty);
  });

  test('controller revokeStandingOrder tears the notice down instantly (optimistic)', () async {
    var revoked = '';
    DaemonClient.revokeStandingOrderOverride = (id) async { revoked = id; return true; };
    final (container, fake) = await _boot();
    fake.onEvent!(_ev('e1', 'standing-order.issued', {'standingOrder': _orderView('so1', 'routine')}), false);
    expect(container.read(workshopProvider).standingOrders, isNotEmpty);
    await container.read(workshopProvider.notifier).revokeStandingOrder('so1');
    expect(container.read(workshopProvider).standingOrders, isEmpty, reason: 'removed before the network confirms');
    expect(revoked, 'so1');
  });

  testWidgets('the board renders an active order and ✕ revokes it', (t) async {
    String? revoked;
    final now = DateTime.parse('2026-07-26T12:00:00.000Z');
    await t.pumpWidget(MaterialApp(
      theme: Werkz.theme(),
      home: Scaffold(
        body: StandingOrdersBoard(
          orders: [StandingOrder.fromJson(_orderView('so1', 'routine', cap: 10, used: 3))],
          now: now,
          onIssue: () {},
          onRevoke: (id) => revoked = id,
        ),
      ),
    ));
    expect(find.textContaining('AUTO-APPROVE ROUTINE'), findsOneWidget);
    expect(find.textContaining('7/10 LEFT'), findsOneWidget);
    await t.tap(find.byIcon(Icons.close));
    await t.pumpAndSettle();
    expect(revoked, 'so1');
  });

  testWidgets('swiping a slip tears it down', (t) async {
    String? revoked;
    final now = DateTime.parse('2026-07-26T12:00:00.000Z');
    await t.pumpWidget(MaterialApp(
      theme: Werkz.theme(),
      home: Scaffold(
        body: StandingOrdersBoard(
          orders: [StandingOrder.fromJson(_orderView('so1', 'read'))],
          now: now,
          onIssue: () {},
          onRevoke: (id) => revoked = id,
        ),
      ),
    ));
    await t.drag(find.byKey(const ValueKey('so-so1')), const Offset(500, 0));
    await t.pumpAndSettle();
    expect(revoked, 'so1');
  });
}
