// Local HTTP server — CC hook endpoints + the phone-facing (paired) API.
//
// CC-facing (localhost, no session token — CC has none):
//   POST /pretooluse   ← PreToolUse hook; replies allow/deny/ask, holds for decisions
//   POST /activity     ← UserPromptSubmit etc. (§3.4 keyboard-presence signal)
// Phone-facing (require session token from POST /pair):
//   POST /pair         { token }         → { sessionToken }
//   GET  /pending                        → open decisions (game-safe)
//   GET  /status                         → pending count
//   GET  /release?id=<id>&decision=…     → release a held decision
// Open:
//   GET  /health
// Dev only (WERKZ_DEV=1):
//   POST /dev/trust    { workerId, value }

import { createServer, type Server, type IncomingMessage, type ServerResponse } from 'node:http';
import type { DecisionService } from '../decisions/service.ts';
import type { PairingManager } from '../pairing/auth.ts';
import type { Preflight } from '../preflight/index.ts';

function readBody(req: IncomingMessage): Promise<string> {
  return new Promise((resolve) => {
    let body = '';
    req.on('data', (c) => (body += c));
    req.on('end', () => resolve(body));
  });
}

function tokenFrom(req: IncomingMessage, url: URL): string | null {
  const auth = req.headers['authorization'];
  if (typeof auth === 'string' && auth.startsWith('Bearer ')) return auth.slice(7);
  return url.searchParams.get('token');
}

export interface ServerDeps {
  service: DecisionService;
  pairing: PairingManager;
  devMode: boolean;
  onReissuePairing?: () => void; // reprint the QR after a fresh token is issued
  onWorkOrder?: (directive: string) => { ok: boolean; error?: string };
  onApproveFiling?: () => { ok: boolean; error?: string }; // Form 22-C commit+push (task 38)
  // Advisor Consultation (task 39) — plan-mode chat before dispatch.
  onConsultStart?: () => { sessionId: string };
  onConsultSend?: (sessionId: string, message: string) => Promise<{ ok: boolean; reply?: string; error?: string }>;
  onConsultGet?: (sessionId: string) => { id: string; messages: unknown[] } | null;
  onConsultEnd?: (sessionId: string) => void;
  // Standing Order — Form 12-A (task 40): issue / list / revoke timed auto-approve.
  onStandingOrderIssue?: (req: { category: string; durationMinutes: number; cap: number }) =>
    { ok: boolean; order?: unknown; error?: string };
  onStandingOrderList?: () => unknown[];
  onStandingOrderRevoke?: (id: string) => boolean;
  getPreflight?: () => Preflight; // startup diagnostics, exposed to the phone (task 13 B)
  log?: (msg: string) => void;
}

export function createDaemonServer({
  service, pairing, devMode, onReissuePairing, onWorkOrder, onApproveFiling,
  onConsultStart, onConsultSend, onConsultGet, onConsultEnd,
  onStandingOrderIssue, onStandingOrderList, onStandingOrderRevoke, getPreflight, log = () => {},
}: ServerDeps): Server {
  return createServer(async (req, res) => {
    const url = new URL(req.url ?? '/', 'http://127.0.0.1');
    const path = url.pathname;

    // --- Open ---
    if (req.method === 'GET' && path === '/health') {
      return json(res, 200, { ok: true, pending: service.pendingCount });
    }

    // --- Pairing ---
    if (req.method === 'POST' && path === '/pair') {
      const body = safeParse(await readBody(req));
      const sessionToken = pairing.pair(typeof body.token === 'string' ? body.token : '');
      if (sessionToken) {
        log('pair: accepted a new phone');
        return json(res, 200, { sessionToken });
      }
      const reason = pairing.lastRejectReason ?? 'invalid pairing token';
      log(`pair: REJECTED — ${reason}`);
      return json(res, 401, { error: reason });
    }

    // --- CC-facing (localhost, no session token) ---
    if (req.method === 'POST' && path === '/pretooluse') {
      const payload = safeParse(await readBody(req));
      // The hook connection IS the CC session's lifeline: if this socket closes
      // before we've replied, the session died and the held decision can never
      // be answered — supersede it immediately (task 17 A1).
      const connection = {
        onClose: (cb: () => void) => {
          res.on('close', () => {
            if (!res.writableEnded) cb();
          });
        },
        isClosed: () => !res.writableEnded && (res.socket === null || res.socket.destroyed),
      };
      const result = await service.handlePreToolUse(payload, Date.now(), connection);
      if (result.route.action !== 'hold') {
        const over = result.routingLatencyMs > 50 ? ' ⚠OVER-BUDGET' : '';
        console.log(`route ${result.route.decisionClass}/${result.route.action} in ${result.routingLatencyMs.toFixed(2)}ms${over}`);
      }
      return json(res, 200, result.response);
    }
    if (req.method === 'POST' && path === '/activity') {
      service.noteActivity(safeParse(await readBody(req)));
      return json(res, 200, { ok: true });
    }

    // --- Dev only ---
    if (path.startsWith('/dev/')) {
      if (!devMode) return json(res, 404, { error: 'not found' });
      if (req.method === 'POST' && path === '/dev/trust') {
        const body = safeParse(await readBody(req));
        const workerId = typeof body.workerId === 'string' ? body.workerId : 'WX-7A19';
        const value = typeof body.value === 'number' ? body.value : 0;
        service.setTrust(workerId, value);
        return json(res, 200, { workerId, value });
      }
      return json(res, 404, { error: 'not found' });
    }

    // --- Phone-facing (require session token) ---
    const phonePaths = new Set([
      '/pending', '/status', '/release', '/unpair', '/work-order', '/filing/approve', '/preflight',
      '/standing-order/issue', '/standing-order/list', '/standing-order/revoke',
    ]);
    const isConsult = path === '/consult/start' || path === '/consult/message' || path === '/consult/end' || path.startsWith('/consult/get');
    if (phonePaths.has(path) || isConsult) {
      const token = tokenFrom(req, url);
      if (!pairing.verify(token)) return json(res, 401, { error: 'unpaired — POST /pair first' });

      // Unpair: revoke this phone's session AND reissue a fresh pairing token so
      // a phone (this one or another) can re-pair without a daemon restart.
      if (req.method === 'POST' && path === '/unpair') {
        pairing.revoke(token!);
        pairing.resetPairing();
        onReissuePairing?.();
        log('unpair: session revoked, fresh pairing token issued');
        return json(res, 200, { ok: true, reissued: true });
      }

      if (req.method === 'GET' && path === '/pending') {
        return json(res, 200, { pending: service.listPending() });
      }
      if (req.method === 'GET' && path === '/status') {
        return json(res, 200, {
          pending: service.pendingCount,
          ...service.permissionModeSummary(),
          ...(getPreflight ? { preflight: getPreflight() } : {}),
        });
      }
      // Preflight diagnostics on their own endpoint (task 13 B) — the app polls
      // this to raise/clear the "workshop cannot dispatch" banner.
      if (req.method === 'GET' && path === '/preflight') {
        return json(res, 200, getPreflight ? getPreflight() : { ok: true, checks: [] });
      }
      if (req.method === 'GET' && path === '/release') {
        const id = url.searchParams.get('id') ?? '';
        const decision = url.searchParams.get('decision') === 'deny' ? 'deny' : 'allow';
        const ok = service.release(id, decision);
        return json(res, ok ? 200 : 409, ok ? { released: decision } : { error: 'no such pending decision' });
      }
      // (task 30 E: the BYOK narration-key endpoints are removed — narration now
      // spawns the user's own `claude`, zero keys.)
      // Work order (task 11 C): one directive → one headless job.
      if (req.method === 'POST' && path === '/work-order') {
        const body = safeParse(await readBody(req));
        const directive = typeof body.directive === 'string' ? body.directive : '';
        const result = onWorkOrder?.(directive) ?? { ok: false, error: 'work orders unavailable' };
        return json(res, result.ok ? 200 : 409, result);
      }
      // Form 22-C APPROVE FILING (task 38, right swipe ONLY): commit + push the
      // completed job's uncommitted changes. Push happens nowhere else. A failed
      // push returns its reason; the changes stay put.
      if (req.method === 'POST' && path === '/filing/approve') {
        const result = onApproveFiling?.() ?? { ok: false, error: 'no filing available' };
        return json(res, result.ok ? 200 : 409, result);
      }
      // Advisor Consultation (task 39) — plan-mode chat. Zero keys; the daemon
      // spawns the user's own claude in --permission-mode plan (read+reason only).
      if (req.method === 'POST' && path === '/consult/start') {
        return json(res, 200, onConsultStart?.() ?? { error: 'consultation unavailable' });
      }
      if (req.method === 'POST' && path === '/consult/message') {
        const body = safeParse(await readBody(req));
        const sessionId = typeof body.sessionId === 'string' ? body.sessionId : '';
        const msg = typeof body.message === 'string' ? body.message : '';
        const result = (await onConsultSend?.(sessionId, msg)) ?? { ok: false, error: 'consultation unavailable' };
        return json(res, result.ok ? 200 : 409, result);
      }
      if (req.method === 'GET' && path.startsWith('/consult/get')) {
        const id = url.searchParams.get('id') ?? '';
        const s = onConsultGet?.(id) ?? null;
        return json(res, s ? 200 : 404, s ?? { error: 'consultation not found' });
      }
      if (req.method === 'POST' && path === '/consult/end') {
        const body = safeParse(await readBody(req));
        onConsultEnd?.(typeof body.sessionId === 'string' ? body.sessionId : '');
        return json(res, 200, { ok: true });
      }

      // Standing Order — Form 12-A (task 40). Issue a timed auto-approve; the
      // manager refuses destructive/unknown categories and a missing cap LOUDLY
      // (400-class), so a bad form never becomes a silent blanket approval.
      if (req.method === 'POST' && path === '/standing-order/issue') {
        const body = safeParse(await readBody(req));
        const result = onStandingOrderIssue?.({
          category: typeof body.category === 'string' ? body.category : '',
          durationMinutes: typeof body.durationMinutes === 'number' ? body.durationMinutes : 0,
          cap: typeof body.cap === 'number' ? body.cap : 0,
        }) ?? { ok: false, error: 'standing orders unavailable' };
        return json(res, result.ok ? 200 : 422, result);
      }
      if (req.method === 'GET' && path === '/standing-order/list') {
        return json(res, 200, { orders: onStandingOrderList?.() ?? [] });
      }
      // Revoke = tear the notice down. Instant, never deferred.
      if (req.method === 'POST' && path === '/standing-order/revoke') {
        const body = safeParse(await readBody(req));
        const id = typeof body.id === 'string' ? body.id : '';
        const ok = onStandingOrderRevoke?.(id) ?? false;
        return json(res, ok ? 200 : 404, ok ? { ok: true } : { error: 'no such standing order' });
      }
    }

    res.writeHead(404);
    res.end();
  });
}

function json(res: ServerResponse, code: number, body: unknown): void {
  res.writeHead(code, { 'content-type': 'application/json' });
  res.end(JSON.stringify(body));
}

function safeParse(s: string): Record<string, unknown> {
  try {
    return JSON.parse(s);
  } catch {
    return {};
  }
}
