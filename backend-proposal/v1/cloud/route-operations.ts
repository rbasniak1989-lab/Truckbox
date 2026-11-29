import { HereTruckRouter, RouteError, profile, type HereAccounting } from './truck-route.ts';
import { uuid } from './security.ts';

type Json = Record<string, unknown>;
type RouteKind = 'INITIAL_ROUTE' | 'MANUAL_REROUTE' | 'AUTOMATIC_REROUTE';
const isObject = (value: unknown): value is Json =>
  value !== null && typeof value === 'object' && !Array.isArray(value);

type CallRpc = (name: string, body: Json) => Promise<unknown>;

export function routeRpc(url: string, serviceKey: string, fetcher: typeof fetch = fetch): CallRpc {
  return async (name, body) => {
    const response = await fetcher(url + '/rest/v1/rpc/' + name, {
      method: 'POST', redirect: 'error', signal: AbortSignal.timeout(12000),
      headers: { apikey: serviceKey, authorization: 'Bearer ' + serviceKey, 'content-type': 'application/json' },
      body: JSON.stringify(body),
    });
    if (response.ok) {
      const raw = await response.text();
      return raw ? JSON.parse(raw) : null;
    }
    const error: unknown = await response.json().catch(() => null);
    const message = isObject(error) ? error.message : null;
    const known: Record<string, number> = {
      driver_unauthorized: 401, driver_trip_changed: 409, driver_invalid_route: 400,
      driver_plan_unavailable: 409, driver_route_in_progress: 409, driver_route_limit: 429,
      route_worker_unauthorized: 401,
    };
    if (typeof message === 'string' && Object.hasOwn(known, message)) throw new RouteError(message, known[message]);
    throw new RouteError('route_service_unavailable', 503);
  };
}

export class RouteOperations {
  private readonly rpc: CallRpc;

  constructor(rpc: CallRpc) {
    this.rpc = rpc;
  }

  async reserveManual(uid: string, hash: string, payload: Json): Promise<Json> {
    const context = await this.rpc('truckbox_route_manual_reserve_v2', { p_uid: uid, p_hash: hash, p_payload: payload });
    if (!isObject(context)) throw new RouteError('route_service_unavailable', 503);
    return context;
  }

  async finishManual(truck: string, client: string, lease: string): Promise<void> {
    await this.rpc('truckbox_route_manual_finish_v2', { p_truck: truck, p_client: client, p_lease: lease });
  }

  accounting(truck: string, kind: RouteKind, attempt: string | null = null): HereAccounting {
    return {
      reserve: async (service, elevation) => {
        const id = await this.rpc('truckbox_here_reserve_v2', {
          p_truck: truck, p_kind: service === 'GEOCODE' ? 'GEOCODE' : kind,
          p_elevation: elevation, p_attempt: attempt,
        });
        if (typeof id !== 'string' || !/^\d+$/.test(id)) throw new RouteError('here_quota_exhausted', 429);
        return id;
      },
      finish: async (id, status, error) => {
        await this.rpc('truckbox_here_finish_v2', { p_id: id, p_status: status, p_error: error });
      },
    };
  }

  async reroute(request: Request, router: HereTruckRouter, retentionHours: number): Promise<Response> {
    const reply = (status: number, body: Json) => Response.json(body, { status, headers: { 'cache-control': 'no-store' } });
    if (request.method !== 'POST') return reply(405, { error: 'method_not_allowed' });
    const token = request.headers.get('x-truckbox-route-worker');
    if (token === null || !/^[a-f0-9]{64}$/.test(token)) return reply(401, { error: 'route_worker_unauthorized' });
    if (!router.configured || !Number.isFinite(retentionHours) || retentionHours < 1 || retentionHours > 720) {
      return reply(503, { error: 'truck_routing_not_configured' });
    }
    try {
      const tasks = await this.rpc('truckbox_route_claim_v2', { p_token: token });
      if (!Array.isArray(tasks)) throw new RouteError('route_service_unavailable', 503);
      const completed = await Promise.allSettled(tasks.map(task => this.runTask(task, router, Math.floor(retentionHours))));
      return reply(200, { attempts: tasks.length, persisted: completed.filter(entry => entry.status === 'fulfilled').length });
    } catch (e) {
      return e instanceof RouteError ? reply(e.status, { error: e.code }) : reply(503, { error: 'route_service_unavailable' });
    }
  }

  private async runTask(task: unknown, router: HereTruckRouter, retentionHours: number) {
    if (!isObject(task) || !uuid(task.attemptId) || !uuid(task.truckId)) throw new RouteError('invalid_route_task');
    const attempt = task.attemptId;
    const accounting = this.accounting(task.truckId, 'AUTOMATIC_REROUTE', attempt);
    let route: unknown = null;
    let result = 'HERE_OK';
    let retryAfter = 0;
    try {
      const truck = profile(task.profile);
      const waypoints = await router.resolveWaypoints(task.waypoints, accounting);
      const remaining = waypoints.length ? await this.rpc('truckbox_route_remaining_waypoints_v2', {
        p_attempt: attempt, p_waypoints: waypoints,
      }) : [];
      const plans = await router.plan(task, {
        useGps: true, automatic: true, alternatives: 1, waypoints: remaining,
      }, truck, accounting);
      route = plans[0];
    } catch (error) {
      result = error instanceof RouteError ? error.code.toUpperCase() : 'WORKER_ERROR';
      retryAfter = error instanceof RouteError ? error.retryAfter : 0;
    }
    await this.rpc('truckbox_route_finish_v2', {
      p_attempt: attempt, p_route: route, p_result: result,
      p_retention_hours: retentionHours, p_retry_after: retryAfter,
    });
  }
}
