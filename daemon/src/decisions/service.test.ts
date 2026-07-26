import { test } from 'node:test';
import assert from 'node:assert/strict';
import { DecisionService } from './service.ts';
import { EventBus } from '../events/bus.ts';
import { defaultConfig } from '../config.ts';
import { TrustStore } from './trust.ts';
import type { WerkzEvent } from '../events/types.ts';
import { StandingOrderManager } from '../standing/standing-order.ts';
import { deriveProjectIdentity } from '../adapter/cc/project.ts';

function svc(trustValue = 100) {
  const events: WerkzEvent[] = [];
  const bus = new EventBus();
  bus.subscribe((e) => events.push(e));
  const trust = new TrustStore();
  trust.set('WX-7A19', trustValue);
  return { service: new DecisionService(defaultConfig, bus, trust), events };
}

test('non-decision call replies allow instantly and emits task.started', async () => {
  const { service, events } = svc(100);
  const r = await service.handlePreToolUse({
    hook_event_name: 'PreToolUse', session_id: 's1', tool_name: 'Read', tool_input: { file_path: 'a.ts' },
  });
  assert.equal(r.response.hookSpecificOutput.permissionDecision, 'allow');
  assert.equal(r.route.decisionClass, 'read');
  assert.ok(r.routingLatencyMs < 50);
  assert.equal(events.at(-1)?.eventType, 'task.started');
});

test('read at trust 0 auto-allows — a fresh workshop can look around (task 27)', async () => {
  const { service, events } = svc(0);
  const r = await service.handlePreToolUse({
    hook_event_name: 'PreToolUse', session_id: 's1', tool_name: 'Bash', tool_input: { command: 'pwd' },
  });
  assert.equal(r.response.hookSpecificOutput.permissionDecision, 'allow');
  assert.equal(r.route.decisionClass, 'read');
  assert.equal(events.at(-1)?.eventType, 'task.started');
});

test('low trust routine HOLDS: the requisition reaches the phone, never a silent outcome (task 27)', async () => {
  const { service, events } = svc(0);
  const p = service.handlePreToolUse({
    hook_event_name: 'PreToolUse', session_id: 's1', tool_name: 'Bash', tool_input: { command: 'npm test' },
  });
  await new Promise((r) => setTimeout(r, 20));
  // The core product promise: an unclear decision is VISIBLE on the phone.
  assert.equal(service.listPending().length, 1, 'a requisition must be raised');
  const req = events.find((e) => e.eventType === 'decision.requested');
  assert.ok(req, 'decision.requested emitted for a below-threshold routine call');

  service.release(service.listPending()[0].decisionId, 'allow');
  const r = await p;
  assert.equal(r.response.hookSpecificOutput.permissionDecision, 'allow');
  assert.match(r.response.hookSpecificOutput.permissionDecisionReason, /APPROVED by the operator/);
});

test('no phone connected: the hold waits its window, then tells the agent it is AWAITING approval — never a refusal (task 27)', async () => {
  const events: WerkzEvent[] = [];
  const bus = new EventBus();
  bus.subscribe((e) => events.push(e));
  const trust = new TrustStore(); // fresh workshop, trust 0
  const cfg = { ...defaultConfig, keyboardHoldSeconds: 0.05, awayHoldSeconds: 0.05 };
  const service = new DecisionService(cfg, bus, trust);
  const r = await service.handlePreToolUse({
    hook_event_name: 'PreToolUse', session_id: 's1', tool_name: 'Bash', tool_input: { command: 'npm test' },
  });
  // The ceiling elapsed unanswered → CC's own dialog is the fallback ('ask'),
  // and the reason tells the agent this is a wait, not a block.
  assert.equal(r.response.hookSpecificOutput.permissionDecision, 'ask');
  assert.match(r.response.hookSpecificOutput.permissionDecisionReason, /NOT a refusal/);
  assert.match(r.response.hookSpecificOutput.permissionDecisionReason, /awaiting operator approval/);
  assert.ok(events.some((e) => e.eventType === 'decision.requested'), 'the requisition was raised while holding');
  assert.ok(events.some((e) => e.eventType === 'decision.superseded'), 'the elapsed hold superseded loudly');
});

test('phone-approved decision raises trust by 1 (GDD §4.1 immediate credit)', async () => {
  const events: WerkzEvent[] = [];
  const bus = new EventBus();
  bus.subscribe((e) => events.push(e));
  const trust = new TrustStore();
  trust.set('WX-7A19', 10);
  const service = new DecisionService(defaultConfig, bus, trust);
  const p = service.handlePreToolUse({
    hook_event_name: 'PreToolUse', session_id: 's1', tool_name: 'Bash', tool_input: { command: 'npm test' },
  });
  await new Promise((r) => setTimeout(r, 20));
  service.release(service.listPending()[0].decisionId, 'allow');
  await p;
  assert.equal(trust.get('WX-7A19'), 11, '+1 on approve');
  const approved = events.find((e) => e.eventType === 'decision.approved');
  assert.equal((approved!.payload as { trust?: number }).trust, 11, 'new trust rides the event');
});

test('phone-DENIED decision tells the agent not to retry, and trust is unchanged', async () => {
  const { service } = svc(10);
  const p = service.handlePreToolUse({
    hook_event_name: 'PreToolUse', session_id: 's1', tool_name: 'Bash', tool_input: { command: 'npm test' },
  });
  await new Promise((r) => setTimeout(r, 20));
  service.release(service.listPending()[0].decisionId, 'deny');
  const r = await p;
  assert.equal(r.response.hookSpecificOutput.permissionDecision, 'deny');
  assert.match(r.response.hookSpecificOutput.permissionDecisionReason, /DENIED by the operator/);
  assert.match(r.response.hookSpecificOutput.permissionDecisionReason, /note the denial in your report/);
});

// Read the decisionId the service put in the emitted decision.requested event.
function pendingDecisionId(events: WerkzEvent[]): string {
  const req = events.find((e) => e.eventType === 'decision.requested');
  assert.ok(req, 'decision.requested emitted');
  const id = (req!.payload as { decisionId?: string }).decisionId;
  assert.ok(id, 'decisionId present in payload');
  return id!;
}

test('destructive holds, then phone release=deny blocks and emits decision.requested+denied', async () => {
  const { service, events } = svc(100);
  const p = service.handlePreToolUse({
    hook_event_name: 'PreToolUse', session_id: 's1', tool_name: 'Bash', tool_input: { command: 'rm -rf build' },
  });
  await new Promise((r) => setTimeout(r, 20));
  assert.equal(service.pendingCount, 1);
  service.release(pendingDecisionId(events), 'deny');
  const result = await p;
  assert.equal(result.response.hookSpecificOutput.permissionDecision, 'deny');
  assert.ok(events.some((e) => e.eventType === 'decision.denied'));
});

test('dedup: retry-after-deny within window reuses prior outcome, no second hold', async () => {
  const { service, events } = svc(100);
  const input = { command: 'git push --force' };
  const p1 = service.handlePreToolUse({ hook_event_name: 'PreToolUse', session_id: 's1', tool_name: 'Bash', tool_input: input });
  await new Promise((r) => setTimeout(r, 20));
  service.release(pendingDecisionId(events), 'deny');
  await p1;

  const before = events.filter((e) => e.eventType === 'decision.requested').length;
  const r2 = await service.handlePreToolUse({ hook_event_name: 'PreToolUse', session_id: 's1', tool_name: 'Bash', tool_input: input });
  const after = events.filter((e) => e.eventType === 'decision.requested').length;

  assert.equal(r2.deduped, true);
  assert.equal(r2.response.hookSpecificOutput.permissionDecision, 'deny');
  assert.equal(after, before, 'no second requisition raised for the retry');
});

// --- Standing Order (Form 12-A) lane on top of the trust curve (task 40) ---

// Build a service at trust 0 with a StandingOrderManager whose projectId matches
// what #sessionCtx derives (process.cwd() git identity, since payloads pass no cwd).
function svcWithOrders(trustValue = 0) {
  const events: WerkzEvent[] = [];
  const bus = new EventBus();
  bus.subscribe((e) => events.push(e));
  const trust = new TrustStore();
  trust.set('WX-7A19', trustValue);
  const service = new DecisionService(defaultConfig, bus, trust);
  const projectId = deriveProjectIdentity(process.cwd()).projectId;
  const orders = new StandingOrderManager(projectId, bus);
  service.setStandingOrders(orders);
  return { service, events, orders };
}

test('a routine standing order auto-approves a below-threshold routine call — instantly, no hold', async () => {
  const { service, events, orders } = svcWithOrders(0); // trust 0: routine would HOLD
  orders.issue({ category: 'routine', durationMinutes: 120, cap: 3 });
  const r = await service.handlePreToolUse({
    hook_event_name: 'PreToolUse', session_id: 's1', tool_name: 'Bash', tool_input: { command: 'npm test' },
  });
  assert.equal(r.response.hookSpecificOutput.permissionDecision, 'allow');
  assert.match(r.response.hookSpecificOutput.permissionDecisionReason, /standing order 12-A/);
  assert.equal(service.pendingCount, 0, 'no requisition — the order covered it');
  const auto = events.find((e) => e.eventType === 'decision.auto');
  assert.ok(auto, 'a decision.auto trace was emitted');
  const so = (auto!.payload as { standingOrder?: { category?: string; used?: number } }).standingOrder;
  assert.equal(so?.category, 'routine', 'the LOG says WHICH order approved it');
  assert.equal(so?.used, 1);
  assert.equal((auto!.payload as { via?: string }).via, 'standing-order');
});

test('a standing order does NOT farm trust — auto-approval leaves trust unchanged', async () => {
  const { service, orders } = svcWithOrders(0);
  orders.issue({ category: 'routine', durationMinutes: 120, cap: 3 });
  await service.handlePreToolUse({
    hook_event_name: 'PreToolUse', session_id: 's1', tool_name: 'Bash', tool_input: { command: 'npm test' },
  });
  // A phone-approved decision would be +1; a standing order must not move trust.
  // Prove it indirectly: revoke the order, then the next routine call STILL holds —
  // trust never crossed the routine threshold via the auto-approval.
  orders.list().forEach((o) => orders.revoke(o.id));
  const p = service.handlePreToolUse({
    hook_event_name: 'PreToolUse', session_id: 's2', tool_name: 'Bash', tool_input: { command: 'npm test' },
  });
  await new Promise((r) => setTimeout(r, 20));
  assert.equal(service.pendingCount, 1, 'trust did not rise from the auto-approval — the next call holds');
  service.release(service.listPending()[0].decisionId, 'deny');
  await p;
});

test('HARD LINE: a destructive call HOLDS even with an active small-diff standing order', async () => {
  const { service, events, orders } = svcWithOrders(0);
  orders.issue({ category: 'small-diff', durationMinutes: 120, cap: 99 });
  const p = service.handlePreToolUse({
    hook_event_name: 'PreToolUse', session_id: 's1', tool_name: 'Bash', tool_input: { command: 'rm -rf build' },
  });
  await new Promise((r) => setTimeout(r, 20));
  assert.equal(service.pendingCount, 1, 'destructive raises a requisition regardless of any order');
  assert.ok(events.some((e) => e.eventType === 'decision.requested'));
  assert.ok(!events.some((e) => e.eventType === 'decision.auto'), 'never auto-approved');
  assert.equal(orders.list()[0].used, 0, 'the order spent no cap on the destructive call');
  service.release(service.listPending()[0].decisionId, 'deny');
  await p;
});

test('a large-diff write HOLDS even under a small-diff standing order (only its own class is covered)', async () => {
  const { service, orders } = svcWithOrders(0);
  orders.issue({ category: 'small-diff', durationMinutes: 120, cap: 99 });
  const p = service.handlePreToolUse({
    hook_event_name: 'PreToolUse', session_id: 's1', tool_name: 'Write',
    tool_input: { file_path: 'big.ts', content: Array.from({ length: 40 }, (_, i) => `line ${i}`).join('\n') },
  });
  await new Promise((r) => setTimeout(r, 20));
  assert.equal(service.pendingCount, 1, 'a 40-line write is large-diff → held, order or not');
  service.release(service.listPending()[0].decisionId, 'deny');
  await p;
});

test('trust already clears the call → the order is not consulted (no cap spent, §C)', async () => {
  const { service, orders } = svcWithOrders(100); // trust 100: routine auto-allows via trust
  orders.issue({ category: 'routine', durationMinutes: 120, cap: 3 });
  const r = await service.handlePreToolUse({
    hook_event_name: 'PreToolUse', session_id: 's1', tool_name: 'Bash', tool_input: { command: 'npm test' },
  });
  assert.equal(r.response.hookSpecificOutput.permissionDecision, 'allow');
  assert.match(r.response.hookSpecificOutput.permissionDecisionReason, /trust/);
  assert.equal(orders.list()[0].used, 0, 'a trust-cleared call spends no standing-order cap');
});
