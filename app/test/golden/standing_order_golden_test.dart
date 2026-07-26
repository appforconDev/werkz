// Task 40 goldens: the Form 12-A issuance sheet, and the active Standing Orders
// notice (the posted anslag on the wall). The notice renders with an INJECTED
// `now` so the "time left" readout is deterministic.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:werkz_app/src/daemon/daemon_client.dart' show ConnState;
import 'package:werkz_app/src/models/standing_order.dart';
import 'package:werkz_app/src/state/providers.dart';
import 'package:werkz_app/src/state/skel_tuning.dart';
import 'package:werkz_app/src/ui/home_screen.dart';
import 'package:werkz_app/src/ui/theme.dart';
import 'package:werkz_app/src/ui/widgets/standing_orders_board.dart';
import 'harness.dart';

final _now = DateTime.parse('2026-07-26T12:00:00.000Z');

final _orders = <StandingOrder>[
  StandingOrder(
    id: 'so-1', category: 'routine',
    issuedAt: _now.subtract(const Duration(minutes: 2)),
    expiresAt: _now.add(const Duration(hours: 1, minutes: 58)),
    durationMinutes: 120, cap: 10, used: 3,
  ),
  StandingOrder(
    id: 'so-2', category: 'read',
    issuedAt: _now.subtract(const Duration(minutes: 10)),
    expiresAt: _now.add(const Duration(minutes: 20)),
    durationMinutes: 30, cap: 25, used: 1,
  ),
];

class _SeededWorkshop extends WorkshopController {
  final WorkshopState _seed;
  _SeededWorkshop(this._seed);
  @override
  WorkshopState build() => _seed;
}

Widget _home({List<StandingOrder> orders = const []}) => ProviderScope(
      overrides: [
        secureStorageProvider.overrideWithValue(GoldenStorage(pairedStore())),
        daemonClientBuilderProvider.overrideWithValue((p) => GoldenClient(p.payload, p.sessionToken)),
        debugWorkerSpritesProvider.overrideWith(WorkersOffController.new),
        workshopProvider.overrideWith(() => _SeededWorkshop(WorkshopState(
              conn: ConnState.connected, standingOrders: orders,
            ))),
      ],
      child: MaterialApp(theme: Werkz.theme(), debugShowCheckedModeBanner: false, home: const HomeScreen()),
    );

void main() {
  // The active anslag, standalone with a fixed clock (deterministic readout).
  testWidgets('standing_order_notice — active posted orders', (t) async {
    await pumpGolden(t, name: 'standing_order_notice',
        app: MaterialApp(
          theme: Werkz.theme(),
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            backgroundColor: const Color(0xFF23262A),
            body: SafeArea(
              child: Align(
                alignment: Alignment.topCenter,
                child: StandingOrdersBoard(orders: _orders, now: _now, onIssue: () {}, onRevoke: (_) {}),
              ),
            ),
          ),
        ));
  });

  // The Form 12-A issuance sheet, opened from the board header on the home screen.
  testWidgets('standing_order_form — Form 12-A issuance', (t) async {
    await pumpGoldenApp(t, app: _home());
    await t.tap(find.text('＋ ISSUE'));
    await t.pumpAndSettle();
    await expectGolden(t, 'standing_order_form');
  });

  // The board integrated in the home ambient (empty header — deterministic, no
  // clock text), proving it's always present on the wall.
  testWidgets('home_standing_orders_empty — board header on the wall', (t) async {
    await pumpGolden(t, name: 'home_standing_orders_empty', app: _home());
  });
}
