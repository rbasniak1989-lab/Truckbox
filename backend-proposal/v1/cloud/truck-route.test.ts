import assert from 'node:assert/strict';
import { test } from 'node:test';
import { HereTruckRouter, profile, type HereAccounting } from './truck-route.ts';
import { RouteOperations } from './route-operations.ts';

const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
function flex(points: readonly [number, number, number][]) {
  let out = '';
  const add = (value: number) => {
    while (value >= 32) {
      out += alphabet[(value % 32) | 32];
      value = Math.floor(value / 32);
    }
    out += alphabet[value];
  };
  const previous = [0, 0, 0];
  add(1);
  add(5 | 3 << 4);
  for (const point of points) point.forEach((raw, i) => {
    const current = Math.round(raw * (i === 2 ? 1 : 100000));
    const delta = current - previous[i];
    add(delta < 0 ? -2 * delta - 1 : 2 * delta);
    previous[i] = current;
  });
  return out;
}

const truck = profile({ heightCm: 440, widthCm: 260, lengthCm: 2500, grossKg: 74000, weightKg: 72000, axles: 9 });
const context = {
  gps: { lat: -24, lon: -52, headingDeg: 90 },
  destination: 'Destino original', destinationFix: { lat: -24, lon: -51.8 },
  avoidSegments: ['here:cm:segment:123#-', 'unknown:segment:12'],
};
const waypoint = { label: 'Obrigatório', lat: -24, lon: -51.9 };
const hereResponse = () => Response.json({ routes: [{ sections: [
  { polyline: flex([[-24,-52,200],[-24,-51.9,260]]), summary: { length: 10158, duration: 610 },
    arrival: { place: { waypoint: 0, location: { lat: -24, lng: -51.9 } } }, tolls: [] },
  { polyline: flex([[-24,-51.9,260],[-24,-51.8,240]]), summary: { length: 10158, duration: 610 }, tolls: [] },
] }] });

test('solicita roteamento de rodotrem, azimute, vias, interdição verificada e elevação em uma chamada', async () => {
  const reservations: unknown[][] = [];
  const accounting: HereAccounting = {
    reserve: async (...args) => { reservations.push(args); return '1'; },
    finish: async (...args) => { reservations.push(args); },
  };
  const router = new HereTruckRouter('test-only', async input => {
    const url = new URL(String(input));
    assert.equal(url.host, 'router.hereapi.com');
    assert.equal(url.searchParams.get('transportMode'), 'truck');
    assert.equal(url.searchParams.get('origin'), '-24,-52;course=90;minCourseDistance=50');
    assert.equal(url.searchParams.get('destination'), '-24,-51.8');
    assert.equal(url.searchParams.get('vehicle[length]'), '2500');
    assert.equal(url.searchParams.get('vehicle[currentWeight]'), '72000');
    assert.equal(url.searchParams.get('vehicle[grossWeight]'), '74000');
    assert.equal(url.searchParams.get('vehicle[axleCount]'), '9');
    assert.equal(url.searchParams.get('avoid[segments]'), 'here:cm:segment:123#-');
    assert.match(url.searchParams.get('return')!, /elevation/);
    assert.deepEqual(url.searchParams.getAll('via'), ['-24,-51.9']);
    return hereResponse();
  });
  const [route] = await router.plan(context, { useGps: true, automatic: true, waypoints: [waypoint] }, truck, accounting);
  assert.equal(route.distanceM, 20316);
  assert.ok('elevation' in route);
  assert.deepEqual(route.navigation.waypoints, [waypoint]);
  assert.deepEqual(reservations, [['ROUTE', true], ['1', 200, null]]);
});

test('recusa retorno que perdeu o ponto obrigatório ou que violou uma interdição conhecida', async () => {
  const router = new HereTruckRouter('test-only', async () => {
    const original = await hereResponse().json();
    original.routes[0].sections[0].arrival.place.waypoint = 2;
    return Response.json(original);
  });
  await assert.rejects(router.plan(context, { useGps: true, automatic: true, waypoints: [waypoint] }, truck), /waypoints_unconfirmed/);
  const restricted = new HereTruckRouter('test-only', async () => {
    const original = await hereResponse().json();
    original.routes[0].sections[0].notices = [{ code: 'violatedAvoidSegments', severity: 'info' }];
    return Response.json(original);
  });
  await assert.rejects(restricted.plan(context, { useGps: true, automatic: true, waypoints: [waypoint] }, truck));
});

test('worker mantém as tentativas isoladas quando a HERE devolve 429, sem chamar a API com perfil ausente', async () => {
  const tasks = [0,1,2].map(n => ({
    ...context, profile: n === 1 ? null : truck, waypoints: [],
    truckId: `22000000-0000-4000-8000-00000000000${n}`,
    attemptId: `11000000-0000-4000-8000-00000000000${n}`,
  }));
  const final: Record<string, unknown>[] = [];
  let paid = 0;
  const operations = new RouteOperations(async (name, body) => {
    if (name === 'truckbox_route_claim_v2') return tasks;
    if (name === 'truckbox_here_reserve_v2') return String(++paid);
    if (name === 'truckbox_route_finish_v2') final.push(body);
    return null;
  });
  const router = new HereTruckRouter('test-only', async () => new Response(null, {status:429,headers:{'retry-after':'421'}}));
  const path = 'https://example.invalid/truckbox-trip-v1/internal/reroute';
  assert.equal((await operations.reroute(new Request(path, {method:'POST'}),router,24)).status,401);
  const response = await operations.reroute(new Request(path,{method:'POST',headers:{'x-truckbox-route-worker':'a'.repeat(64)}}),router,24);
  assert.deepEqual(await response.json(), {attempts:3,persisted:3});
  assert.equal(paid,2);
  assert.equal(final.filter(x=>x.p_result==='HERE_RATE_LIMITED'&&x.p_retry_after===421&&x.p_route===null).length,2);
  assert.equal(final.find(x=>x.p_attempt===tasks[1].attemptId)?.p_result,'INVALID_TRUCK_PROFILE');
});
