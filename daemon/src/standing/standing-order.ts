// Standing Order (Form 12-A) — timed, per-category × workshop auto-approve,
// issued by the operator as a VISIBLE, revocable document (backlog item 4).
//
// It sits ON TOP of the trust curve (GDD §4.1), it does NOT replace it: a
// decision the trust ladder would already auto-approve never touches an order
// (the caller only consults us on the HOLD path), so no cap is spent and no
// trust is farmed. An order temporarily raises the ceiling for ONE category,
// bounded by BOTH a wall-clock expiry AND a mandatory approval cap — either one
// tears the order down, visibly (a standing-order.expired event).
//
// HARD LINES (D, non-negotiable, mirrored as tests):
//   - Destructive is NEVER coverable. Neither is large-diff. Only read /
//     routine / small-diff are in the ladder; anything else is refused at issue
//     time AND double-locked in tryConsume() — belt and suspenders.
//   - The cap is MANDATORY. An order can never auto-approve a whole session
//     blind; issue() rejects a missing/zero cap.
//
// Persistence follows the task 37 A pattern: one JSON file under .werkz/
// (0600 via saveJson), scoped to this workshop's projectId, surviving daemon
// restart and phone reconnect.

import type { EventBus } from '../events/bus.ts';
import { buildEvent } from '../adapter/cc/index.ts';
import { uuidv7 } from '../util/id.ts';
import { loadJson, saveJson } from '../state/store.ts';

// The only categories a standing order may cover. Deliberately the same ladder
// the trust curve uses (read < routine < small-diff); destructive and large-diff
// are NOT here and can never be added — that is the whole point of the hard line.
export type OrderCategory = 'read' | 'routine' | 'small-diff';
const LADDER: Record<OrderCategory, number> = { read: 0, routine: 1, 'small-diff': 2 };

// Belt-and-suspenders ceilings, even if the phone sends absurd values. An order
// still expires by cap first in practice; these just refuse a "forever" order.
export const MAX_DURATION_MINUTES = 12 * 60; // 12h
export const MAX_CAP = 500;

export interface StandingOrder {
  id: string;
  formNo: '12-A';
  projectId: string; // the workshop this order governs
  category: OrderCategory;
  issuedAt: number; // ms epoch
  expiresAt: number; // ms epoch (issuedAt + durationMinutes)
  durationMinutes: number;
  cap: number; // max auto-approvals before it tears itself down
  used: number; // auto-approvals spent so far
}

export interface IssueRequest {
  category: string;
  durationMinutes: number;
  cap: number;
}

export type IssueResult = { ok: true; order: StandingOrder } | { ok: false; error: string };

// The phone-safe view (ISO timestamps; no raw repo strings ever ride an order).
export interface StandingOrderView {
  id: string;
  formNo: '12-A';
  category: OrderCategory;
  issuedAt: string;
  expiresAt: string;
  durationMinutes: number;
  cap: number;
  used: number;
}

export function toView(o: StandingOrder): StandingOrderView {
  return {
    id: o.id,
    formNo: o.formNo,
    category: o.category,
    issuedAt: new Date(o.issuedAt).toISOString(),
    expiresAt: new Date(o.expiresAt).toISOString(),
    durationMinutes: o.durationMinutes,
    cap: o.cap,
    used: o.used,
  };
}

export class StandingOrderManager {
  #projectId: string;
  #bus: EventBus;
  #statePath: string | null;
  #log: (m: string) => void;
  #now: () => number;
  #orders = new Map<string, StandingOrder>();

  constructor(
    projectId: string,
    bus: EventBus,
    opts: { statePath?: string | null; log?: (m: string) => void; now?: () => number } = {},
  ) {
    this.#projectId = projectId;
    this.#bus = bus;
    this.#statePath = opts.statePath ?? null;
    this.#log = opts.log ?? (() => {});
    this.#now = opts.now ?? (() => Date.now());
    if (this.#statePath) {
      for (const o of loadJson<StandingOrder[]>(this.#statePath, [])) {
        if (o && typeof o.id === 'string' && (o.category as OrderCategory) in LADDER) {
          this.#orders.set(o.id, o);
        }
      }
      // Prune anything already dead on load — an order that expired or hit its
      // cap while the daemon was down is gone. SILENT: nothing was auto-approved
      // under it after it died, so there is nothing to log.
      this.#pruneDead(this.#now(), true);
    }
  }

  /**
   * Issue Form 12-A. Refuses a non-ladder category (destructive/large-diff/
   * anything unknown) and a missing/zero cap LOUDLY (D). Emits
   * standing-order.issued and returns the order.
   */
  issue(req: IssueRequest): IssueResult {
    const category = req.category as OrderCategory;
    if (!(category in LADDER)) {
      return {
        ok: false,
        error: `category '${req.category}' cannot be standing-ordered — only read, routine, small-diff (never destructive)`,
      };
    }
    const cap = Math.floor(Number(req.cap));
    if (!Number.isFinite(cap) || cap < 1) {
      // The cap is mandatory: an order can never auto-approve a whole session blind (D).
      return { ok: false, error: 'a standing order requires a positive approval cap' };
    }
    const durationMinutes = Math.floor(Number(req.durationMinutes));
    if (!Number.isFinite(durationMinutes) || durationMinutes < 1) {
      return { ok: false, error: 'a standing order requires a positive duration in minutes' };
    }
    const now = this.#now();
    const dur = Math.min(durationMinutes, MAX_DURATION_MINUTES);
    const order: StandingOrder = {
      id: uuidv7(now),
      formNo: '12-A',
      projectId: this.#projectId,
      category,
      issuedAt: now,
      durationMinutes: dur,
      cap: Math.min(cap, MAX_CAP),
      used: 0,
      expiresAt: now + dur * 60_000,
    };
    this.#orders.set(order.id, order);
    this.#persist();
    this.#emit('standing-order.issued', order, {});
    this.#log(`standing order 12-A issued: ${order.category}, ${order.durationMinutes}m, cap ${order.cap}`);
    return { ok: true, order };
  }

  /** Tear an order down NOW (operator swipe). Instant — auto-approve stops at once. */
  revoke(id: string): boolean {
    const order = this.#orders.get(id);
    if (!order) return false;
    this.#orders.delete(id);
    this.#persist();
    this.#emit('standing-order.revoked', order, { reason: 'operator' });
    this.#log(`standing order 12-A revoked: ${order.category}`);
    return true;
  }

  /** Active orders for this workshop (prunes + announces any that just died). */
  list(now: number = this.#now()): StandingOrder[] {
    this.#pruneDead(now, false);
    return [...this.#orders.values()];
  }

  /** Phone-safe views of the active orders — what rides the WS welcome snapshot. */
  listViews(now: number = this.#now()): StandingOrderView[] {
    return this.list(now).map(toView);
  }

  /**
   * The auto-approve lane. Consumes ONE approval from the first active order
   * whose category ladder-covers `decisionClass`, returning a snapshot of that
   * order (used already incremented). Returns null when nothing covers it.
   *
   * HARD LOCK (D): a decisionClass outside the ladder — destructive, large-diff —
   * can NEVER be consumed, even though route() already held it and never reaches
   * here. This is the regression lock: destructive stays blocked under ANY order.
   */
  tryConsume(decisionClass: string, projectId: string, now: number = this.#now()): StandingOrder | null {
    if (!(decisionClass in LADDER)) return null; // destructive / large-diff: never
    if (projectId !== this.#projectId) return null; // a foreign workshop's decision
    this.#pruneDead(now, false);
    const want = LADDER[decisionClass as OrderCategory];
    for (const o of this.#orders.values()) {
      if (o.projectId !== this.#projectId) continue;
      if (LADDER[o.category] < want) continue; // this order's ceiling is too low for the class
      if (now >= o.expiresAt || o.used >= o.cap) continue; // dead (defensive; prune ran)
      o.used += 1;
      const snapshot: StandingOrder = { ...o };
      if (o.used >= o.cap) {
        // Cap reached: the order tears itself DOWN, visibly (§C exit) — the very
        // approval that hit the cap is the last one it grants.
        this.#orders.delete(o.id);
        this.#persist();
        this.#emit('standing-order.expired', o, { reason: 'cap' });
        this.#log(`standing order 12-A exhausted (cap ${o.cap}): ${o.category}`);
      } else {
        this.#persist();
      }
      return snapshot;
    }
    return null;
  }

  /**
   * Timer sweep (called on an interval from cli.ts): a time-expired order tears
   * itself down even with NO traffic, so the posted notice never lingers past
   * its own deadline (§C — no silent extension). Returns the count expired.
   */
  sweep(now: number = this.#now()): number {
    return this.#pruneDead(now, false);
  }

  #pruneDead(now: number, silent: boolean): number {
    let n = 0;
    for (const [id, o] of [...this.#orders]) {
      const dead = now >= o.expiresAt || o.used >= o.cap;
      if (!dead) continue;
      this.#orders.delete(id);
      n++;
      if (!silent) {
        const reason = o.used >= o.cap ? 'cap' : 'time';
        this.#emit('standing-order.expired', o, { reason });
        this.#log(`standing order 12-A expired (${reason}): ${o.category}`);
      }
    }
    if (n) this.#persist();
    return n;
  }

  #emit(eventType: string, order: StandingOrder, extra: object): void {
    this.#bus.emit(
      buildEvent({
        sessionId: 'building',
        projectId: order.projectId,
        workerId: null,
        eventType,
        severity: 'info',
        payload: { standingOrder: toView(order), ...extra },
      }),
    );
  }

  #persist(): void {
    if (this.#statePath) saveJson(this.#statePath, [...this.#orders.values()]);
  }
}
