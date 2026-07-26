import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { EventBus } from '../events/bus.ts';
import type { WerkzEvent } from '../events/types.ts';
import { StandingOrderManager, MAX_DURATION_MINUTES, MAX_CAP } from './standing-order.ts';

const PID = 'workshop-x';

function mgr(opts: { statePath?: string | null; now?: () => number } = {}) {
  const events: WerkzEvent[] = [];
  const bus = new EventBus();
  bus.subscribe((e) => events.push(e));
  const m = new StandingOrderManager(PID, bus, { statePath: opts.statePath ?? null, now: opts.now });
  return { m, events, bus };
}

test('issue creates an active order, emits standing-order.issued, and lists it', () => {
  const { m, events } = mgr();
  const r = m.issue({ category: 'routine', durationMinutes: 120, cap: 5 });
  assert.ok(r.ok);
  if (!r.ok) return;
  assert.equal(r.order.category, 'routine');
  assert.equal(r.order.cap, 5);
  assert.equal(r.order.used, 0);
  assert.equal(r.order.formNo, '12-A');
  assert.equal(events.at(-1)?.eventType, 'standing-order.issued');
  assert.equal(m.list().length, 1);
});

test('HARD LINE: destructive can never be standing-ordered (issue rejects loudly)', () => {
  const { m, events } = mgr();
  const r = m.issue({ category: 'destructive', durationMinutes: 120, cap: 5 });
  assert.equal(r.ok, false);
  if (r.ok) return;
  assert.match(r.error, /never destructive/);
  assert.equal(m.list().length, 0);
  assert.ok(!events.some((e) => e.eventType === 'standing-order.issued'));
});

test('HARD LINE: large-diff and unknown categories are refused at the door too', () => {
  const { m } = mgr();
  assert.equal(m.issue({ category: 'large-diff', durationMinutes: 10, cap: 1 }).ok, false);
  assert.equal(m.issue({ category: 'whatever', durationMinutes: 10, cap: 1 }).ok, false);
});

test('the cap is MANDATORY: a missing/zero/negative cap is rejected (D)', () => {
  const { m } = mgr();
  assert.equal(m.issue({ category: 'routine', durationMinutes: 60, cap: 0 }).ok, false);
  assert.equal(m.issue({ category: 'routine', durationMinutes: 60, cap: -3 }).ok, false);
  assert.equal(m.issue({ category: 'routine', durationMinutes: 60, cap: NaN }).ok, false);
  assert.equal(m.list().length, 0);
});

test('a positive duration is required too', () => {
  const { m } = mgr();
  assert.equal(m.issue({ category: 'routine', durationMinutes: 0, cap: 5 }).ok, false);
});

test('tryConsume auto-approves a covered class, increments used, returns a snapshot', () => {
  let clock = 1_000_000;
  const { m } = mgr({ now: () => clock });
  m.issue({ category: 'routine', durationMinutes: 120, cap: 5 });
  const snap = m.tryConsume('routine', PID, clock);
  assert.ok(snap);
  assert.equal(snap!.used, 1);
  assert.equal(m.list()[0].used, 1, 'used persisted on the live order');
});

test('ladder coverage: small-diff order covers routine and read; read order does NOT cover routine', () => {
  let clock = 1_000_000;
  const a = mgr({ now: () => clock });
  a.m.issue({ category: 'small-diff', durationMinutes: 120, cap: 9 });
  assert.ok(a.m.tryConsume('routine', PID, clock), 'small-diff covers routine');
  assert.ok(a.m.tryConsume('read', PID, clock), 'small-diff covers read');
  assert.ok(a.m.tryConsume('small-diff', PID, clock), 'small-diff covers small-diff');

  const b = mgr({ now: () => clock });
  b.m.issue({ category: 'read', durationMinutes: 120, cap: 9 });
  assert.equal(b.m.tryConsume('routine', PID, clock), null, 'read must NOT cover routine');
  assert.equal(b.m.tryConsume('small-diff', PID, clock), null, 'read must NOT cover small-diff');
});

test('HARD LOCK: destructive/large-diff are never consumed, even with a top-of-ladder order active', () => {
  let clock = 1_000_000;
  const { m } = mgr({ now: () => clock });
  m.issue({ category: 'small-diff', durationMinutes: 120, cap: 9 });
  assert.equal(m.tryConsume('destructive', PID, clock), null, 'destructive never auto-approved under any order');
  assert.equal(m.tryConsume('large-diff', PID, clock), null, 'large-diff never auto-approved under any order');
  assert.equal(m.list()[0].used, 0, 'no cap was spent on the blocked classes');
});

test('cap reached: the order tears itself down (emits expired:cap), then covers nothing', () => {
  let clock = 1_000_000;
  const { m, events } = mgr({ now: () => clock });
  m.issue({ category: 'routine', durationMinutes: 120, cap: 2 });
  assert.ok(m.tryConsume('routine', PID, clock)); // 1/2
  assert.ok(m.tryConsume('routine', PID, clock)); // 2/2 → tears down
  assert.equal(m.list().length, 0, 'order gone once the cap is hit');
  const expired = events.filter((e) => e.eventType === 'standing-order.expired');
  assert.equal(expired.length, 1);
  assert.equal((expired[0].payload as { reason: string }).reason, 'cap');
  assert.equal(m.tryConsume('routine', PID, clock), null, 'nothing left to auto-approve');
});

test('time expiry: sweep past expiresAt tears the order down (emits expired:time), with no traffic', () => {
  let clock = 1_000_000;
  const { m, events } = mgr({ now: () => clock });
  m.issue({ category: 'routine', durationMinutes: 60, cap: 100 }); // cap not reached
  clock += 61 * 60_000; // one minute past the hour
  const n = m.sweep(clock);
  assert.equal(n, 1);
  assert.equal(m.list(clock).length, 0);
  const expired = events.filter((e) => e.eventType === 'standing-order.expired');
  assert.equal(expired.length, 1);
  assert.equal((expired[0].payload as { reason: string }).reason, 'time');
  // And a decision arriving after expiry is NOT auto-approved.
  assert.equal(m.tryConsume('routine', PID, clock), null);
});

test('an expired order is not consumable even before an explicit sweep', () => {
  let clock = 1_000_000;
  const { m } = mgr({ now: () => clock });
  m.issue({ category: 'routine', durationMinutes: 30, cap: 100 });
  clock += 31 * 60_000;
  assert.equal(m.tryConsume('routine', PID, clock), null, 'tryConsume prunes+refuses a time-dead order');
});

test('revoke is instant: the order is gone and emits standing-order.revoked', () => {
  let clock = 1_000_000;
  const { m, events } = mgr({ now: () => clock });
  const r = m.issue({ category: 'routine', durationMinutes: 120, cap: 5 });
  assert.ok(r.ok);
  if (!r.ok) return;
  assert.equal(m.revoke(r.order.id), true);
  assert.equal(m.list().length, 0);
  assert.equal(m.tryConsume('routine', PID, clock), null, 'revoked order approves nothing');
  assert.equal(events.at(-1)?.eventType, 'standing-order.revoked');
  assert.equal(m.revoke('nope'), false, 'revoking an unknown id is a no-op false');
});

test('persistence: an active order survives a restart; a dead one is pruned silently on load', () => {
  const dir = mkdtempSync(join(tmpdir(), 'werkz-so-'));
  const statePath = join(dir, 'standing-orders.json');
  let clock = 1_000_000;

  const bus1 = new EventBus();
  const m1 = new StandingOrderManager(PID, bus1, { statePath, now: () => clock });
  const live = m1.issue({ category: 'routine', durationMinutes: 120, cap: 5 });
  const short = m1.issue({ category: 'read', durationMinutes: 10, cap: 5 });
  assert.ok(live.ok && short.ok);
  assert.ok(existsSync(statePath));

  // Restart 20 minutes later: the read order (10m) is dead, the routine (120m) lives.
  clock += 20 * 60_000;
  const loadEvents: WerkzEvent[] = [];
  const bus2 = new EventBus();
  bus2.subscribe((e) => loadEvents.push(e));
  const m2 = new StandingOrderManager(PID, bus2, { statePath, now: () => clock });
  assert.equal(m2.list(clock).length, 1, 'only the still-valid order survives');
  assert.equal(m2.list(clock)[0].category, 'routine');
  assert.ok(!loadEvents.some((e) => e.eventType === 'standing-order.expired'),
    'load-time prune of an order dead-while-offline is SILENT (nothing was approved under it)');
  // The recovered order still auto-approves.
  assert.ok(m2.tryConsume('routine', PID, clock));
});

test('the persisted file is valid JSON (0600 via saveJson, no raw repo strings)', () => {
  const dir = mkdtempSync(join(tmpdir(), 'werkz-so-'));
  const statePath = join(dir, 'standing-orders.json');
  const { m } = mgr({ statePath });
  m.issue({ category: 'routine', durationMinutes: 120, cap: 5 });
  assert.doesNotThrow(() => JSON.parse(readFileSync(statePath, 'utf8')));
});

test('a foreign workshop\'s decision is never auto-approved by this workshop\'s order', () => {
  let clock = 1_000_000;
  const { m } = mgr({ now: () => clock });
  m.issue({ category: 'routine', durationMinutes: 120, cap: 5 });
  assert.equal(m.tryConsume('routine', 'some-other-workshop', clock), null);
});

test('absurd duration/cap are clamped, never unbounded', () => {
  const { m } = mgr();
  const r = m.issue({ category: 'routine', durationMinutes: 999_999, cap: 999_999 });
  assert.ok(r.ok);
  if (!r.ok) return;
  assert.equal(r.order.durationMinutes, MAX_DURATION_MINUTES);
  assert.equal(r.order.cap, MAX_CAP);
});
