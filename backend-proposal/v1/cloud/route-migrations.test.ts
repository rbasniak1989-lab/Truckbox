import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';

const migrations = new URL('../supabase/migrations/', import.meta.url);
const files = [
  '20261129134103_truckbox_route_revision_monitor.sql',
  '20261129134341_truckbox_route_worker_and_usage.sql',
  '20261129134352_truckbox_forecast_route_validation.sql',
];
const token = 'c'.repeat(64);
const epoch = new Date(Date.now() - 10_000);
const date = (origin: Date, seconds: number) => new Date(origin.getTime() + 1000 * seconds).toISOString();

type GPS = { ts: string; lat: number; lon: number; accuracy_m: number; speed_kmh: number; heading_deg?: number; created_at?: string };
type Scope = { truck: string; trip: string; plan: string; device: string; attached: string };
function polyline(points: readonly [number, number][]) {
  let y = 0, x = 0, encoded = '';
  const append = (n: number) => {
    let value = n < 0 ? -2 * n - 1 : 2 * n;
    while (value >= 32) {
      encoded += String.fromCharCode(95 + value % 32);
      value = Math.floor(value / 32);
    }
    encoded += String.fromCharCode(63 + value);
  };
  for (const [lat, lon] of points) {
    append(Math.round(lat * 100000) - y);
    append(Math.round(lon * 100000) - x);
    y = Math.round(lat * 100000);
    x = Math.round(lon * 100000);
  }
  return encoded;
}
const profile = { lengthCm: 2500, widthCm: 260, heightCm: 440, grossKg: 74000, weightKg: 72000, axles: 9 };
const route = {
  provider: 'HERE', profile: 'TRUCK', destination: 'Destino', distanceM: 203165, durationSec: 10000,
  polyline: polyline([[-24,-52],[-24,-50]]), elevationSource: 'HERE_ROUTING_V8',
  elevation: [{distanceM: 0, altitudeM: 250}, {distanceM: 203165, altitudeM: 410}],
  navigation: { vehicle: profile, destination: {lat: -24, lon: -50}, waypoints: [] },
};
async function db() {
  const p = new PGlite();
  await p.exec(await readFile(new URL('./route-test-schema.sql', import.meta.url), 'utf8'));
  for (const name of files) await p.exec(await readFile(new URL(name, migrations), 'utf8'));
  await p.query("insert into vault.decrypted_secrets values('truckbox_route_worker_v2',$1)", [token]);
  return p;
}
async function createTruck(p: PGlite, attached: string, document: object = route): Promise<Scope> {
  const truck=randomUUID(), trip=randomUUID(), plan=randomUUID(), device=randomUUID();
  await p.query('insert into public.trucks values($1,24,1.06,720)', [truck]);
  await p.query(`insert into public.trips(id,truck_id,client_uid,destination,status,started_at,start_odometer_km,
    distance_km,weight_t,freight_total,fuel_liters,average_kml,notes)
    values($1,$2,'TRIP','Destino','ACTIVE',$3,10000,90,48,9900,75,1.2,'preservar')`, [trip,truck,attached]);
  await p.query("insert into public.operation_state values($1,$2,'LOADED_TRIP','{\"seconds\":4312}')", [truck,trip]);
  await p.query("insert into public.devices values($1,$2,true,'GPS','TEST-ONLY','TEST-ONLY')", [device,truck]);
  await p.query("insert into public.fuelings values(gen_random_uuid(),$1,100)", [truck]);
  await p.query(`insert into truckbox_trip_v1.plans(id,truck_id,trip_id,client_id,valid_until,route)
    values($1,$2,$3,gen_random_uuid(),$4::timestamptz+interval '30 days',$5::jsonb)`, [plan,truck,trip,attached,document]);
  await p.query("insert into truckbox_trip_v1.bindings values($1,$2,'HERE',$3,$4,1,null)", [trip,truck,plan,attached]);
  await p.query('insert into truckbox_trip_v1.route_monitor_settings(truck_id,automatic_enabled) values($1,true)',[truck]);
  return {truck,trip,plan,device,attached};
}
async function fixes(p: PGlite, s: Scope, points: GPS[]) {
  await p.query(`insert into public.gps_samples(truck_id,device_id,source,ts,lat,lon,accuracy_m,speed_kmh,heading_deg,created_at)
    select $1,$2,'ANDROID_MULTIMEDIA',ts,lat,lon,accuracy_m,speed_kmh,heading_deg,coalesce(created_at,ts)
    from jsonb_to_recordset($3::jsonb) as g(ts timestamptz,lat float8,lon float8,accuracy_m real,speed_kmh real,
      heading_deg real,created_at timestamptz)`,[s.truck,s.device,points]);
}
async function one<T>(p: PGlite, sql: string, values: unknown[] = []): Promise<T> {
  const row = (await p.query<Record<string,T>>(sql,values)).rows[0];
  assert.ok(row, sql);
  return Object.values(row)[0];
}

test('detector de três caminhões, repetição, desvio parcial, posto, GPS e reconexão', async () => {
  const p=await db();
  try {
    const t0=new Date(Date.now()-180_000);
    const [a,b,c]=[await createTruck(p,date(t0,-1)),await createTruck(p,date(t0,-1)),await createTruck(p,date(t0,-1))];
    for(let tick=0;tick<=100;tick+=10) {
      const ts=date(t0,tick);
      for (const [s,offset,speed] of [[a,tick<30?0:.0065,65],[b,.0035,55],[c,.006,8]] as const) {
        await fixes(p,s,[{ts,lat:-24+offset,lon:-51.9+tick/5000,accuracy_m:12,speed_kmh:speed}]);
      }
      await one(p,'select truckbox_trip_v1.route_monitor_tick_v2($1)',[ts]);
    }
    assert.equal(await one<number>(p,'select count(*)::int from truckbox_trip_v1.route_deviations'),1);
    const episode=await one<Record<string,string>>(p,'select to_jsonb(d) from truckbox_trip_v1.route_deviations d');
    assert.equal(episode.truck_id,a.truck);
    assert.equal(new Date(episode.confirmed_at).getTime()-new Date(episode.started_at).getTime(),60000);
    await one(p,'select truckbox_trip_v1.route_monitor_tick_v2($1)',[date(t0,140)]);
    assert.equal(await one(p,'select distinct_outside from truckbox_trip_v1.route_monitor_state where truck_id=$1',[a.truck]),0);
    await fixes(p,b,[{ts:date(t0,75),created_at:date(t0,147),lat:-23.992,lon:-51.85,accuracy_m:5,speed_kmh:75}]);
    await one(p,'select truckbox_trip_v1.route_monitor_tick_v2($1)',[date(t0,150)]);
    assert.equal(await one(p,'select distinct_outside from truckbox_trip_v1.route_monitor_state where truck_id=$1',[b.truck]),0);
    await fixes(p,a,[{ts:date(t0,160),lat:-24,lon:-51.87,accuracy_m:8,speed_kmh:70}]);
    await one(p,'select truckbox_trip_v1.route_monitor_tick_v2($1)',[date(t0,160)]);
    assert.equal(await one(p,'select count(*)::int from truckbox_trip_v1.route_deviations where ended_at is null'),0);
    assert.equal(await one(p,'select count(*)::int from truckbox_trip_v1.route_attempts'),0);
    for (let i=0;i<10;i++) {
      const ts=date(t0,180+i*10);
      await fixes(p,c,[{ts,lat:-23.994,lon:-51.89,accuracy_m:8,speed_kmh:60}]);
      await one(p,'select truckbox_trip_v1.route_monitor_tick_v2($1)',[ts]);
    }
    assert.equal(await one(p,'select count(*)::int from truckbox_trip_v1.route_deviations where truck_id=$1',[c.truck]),0);
  } finally { await p.close(); }
});

test('reserva, vias, cotas, erro HERE, vinculação atômica e histórico', async () => {
  const p=await db();
  try {
    const s=await createTruck(p,date(epoch,-1000));
    const preserved=async()=>one<string>(p,`select jsonb_build_array(t,o,k,f)::text from trips t
      join operation_state o on o.truck_id=t.truck_id join trucks k on k.id=o.truck_id
      join fuelings f on f.truck_id=k.id where t.id=$1`,[s.trip]);
    const before=await preserved();
    const past=date(epoch,-100);
    await fixes(p,s,[{ts:past,lat:-24,lon:-51.95,accuracy_m:10,speed_kmh:40}]);
    await one(p,'select truckbox_trip_v1.route_monitor_tick_v2($1)',[past]);
    for(let i=0;i<=8;i++) {
      const ts=date(epoch,-80+i*10);
      await fixes(p,s,[{ts,lat:-23.993,lon:-51.9+i*.002,accuracy_m:9,speed_kmh:72,heading_deg:87}]);
      await one(p,'select truckbox_trip_v1.route_monitor_tick_v2($1)',[ts]);
    }
    await assert.rejects(one(p,'select public.truckbox_route_claim_v2($1)',['a'.repeat(64)]),/route_worker_unauthorized/);
    await p.query(`insert into truckbox_trip_v1.route_closures(truck_id,segment_id,verified_source,starts_at,ends_at)
      values($1,'here:cm:segment:12','Fixture closure',now()-interval '1 hour',now()+interval '1 hour')`,[s.truck]);
    const lease=async()=>one<{attemptId:string;profile:object;avoidSegments:string[]}[]>(p,'select public.truckbox_route_claim_v2($1)',[token]);
    const [first]=await lease();
    assert.ok(first?.attemptId);
    assert.deepEqual(first.profile,profile);
    assert.deepEqual(first.avoidSegments,['here:cm:segment:12']);
    assert.deepEqual(await lease(),[]);
    const mandatory=[{label:'visitado',lat:-24,lon:-51.95},{label:'pendente',lat:-24,lon:-51.5}];
    assert.deepEqual(await one(p,'select public.truckbox_route_remaining_waypoints_v2($1,$2::jsonb)',[first.attemptId,mandatory]),mandatory.slice(1));
    const bill=async(attempt:string)=>one<string|null>(p,`select public.truckbox_here_reserve_v2($1,'AUTOMATIC_REROUTE',true,$2)`,[s.truck,attempt]);
    const request=await bill(first.attemptId);
    assert.ok(request);
    assert.equal(await bill(first.attemptId),null);
    await p.query("select public.truckbox_here_finish_v2($1,429,'here_rate_limited')",[request]);
    await one(p,"select public.truckbox_route_finish_v2($1,null,'HERE_RATE_LIMITED',24,900)",[first.attemptId]);
    assert.deepEqual(await lease(),[]);
    assert.equal(await one(p,"select public.truckbox_trip_route_v1($1,$2)->>'stale'",[s.truck,s.trip]),'true');
    await p.query("update truckbox_trip_v1.route_monitor_state set retry_at=now()-interval '1 second',last_attempt_at=now()-interval '6 minutes'");
    const [second]=await lease();
    assert.ok(second?.attemptId);
    const finish=async()=>one<{result:string;routeId:string}>(p,`select public.truckbox_route_finish_v2($1,$2::jsonb,'HERE_OK',24)`,[second.attemptId,route]);
    const resolved=await finish();
    assert.equal(resolved.result,'HERE_OK');
    assert.deepEqual(await finish(),resolved);
    assert.equal(await one(p,'select route_revision from truckbox_trip_v1.bindings where trip_id=$1',[s.trip]),2);
    assert.equal(await one(p,'select reason from truckbox_trip_v1.route_revisions where trip_id=$1',[s.trip]),'DEVIATION');
    assert.equal(await one(p,'select count(*)::int from truckbox_trip_v1.here_requests where error_code is not null'),1);
    assert.equal(await preserved(),before);
    const latest=await one<Record<string,unknown>>(p,'select public.truckbox_trip_route_v1($1,$2)',[s.truck,s.trip]);
    assert.equal(latest.id,resolved.routeId);
    assert.equal(latest.remainingM,route.distanceM);
    assert.ok(Array.isArray(latest.drivenPolylines) && latest.drivenPolylines.length > 0);
    const forecast=await one<{horizons:Record<string,{distanceM:number}>}>(p,
      'select truckbox_trip_v1.terrain_forecast_v1($1,$2,$3::jsonb,210)',[s.truck,s.trip,latest]);
    assert.deepEqual(Object.values(forecast.horizons).map(x=>x.distanceM).sort((a,b)=>a-b),[50000,100000,203165]);
  } finally { await p.close(); }
});

test('definição do tanque em produção recupera abastecimento com a central desligada', async () => {
  const p=await db();
  try {
    const now=new Date();
    const s=await createTruck(p,date(now,-12000));
    await p.exec(`alter table fuelings add column ts timestamptz,add column created_at timestamptz,add column full_tank boolean,
      add column odometer_km float8;
      alter table telemetry_samples add column speed_kmh real,add column seq bigint;
      alter table operation_state add column empty_distance_km float8,add column empty_fuel_liters float8;
      drop function public.truckbox_fuel_range_metrics(uuid);`);
    await p.exec(await readFile(new URL('20261129121054_truckbox_tank_refuel_stationary_telemetry_gap.sql',migrations),'utf8'));
    await p.query("update fuelings set ts=$1,created_at=$1,full_tank=true,odometer_km=10000 where truck_id=$2",[date(now,-1800),s.truck]);
    await p.query(`insert into telemetry_samples(truck_id,trip_id,device_id,ts,sample_kind,raw,odometer_km,speed_kmh,seq)
      values($1,$2,$3,$4,'OPERATIONAL','{"source":"REVB1_LINK_LITE","ecu_fuel_total_l":9000}',10000,0,1)`,
    [s.truck,s.trip,s.device,date(now,-2700)]);
    const tank=()=>one<{fuel_remaining_l:number;quality:string}>(p,
      'select to_jsonb(m) from public.truckbox_fuel_range_metrics($1) m',[s.truck]);
    assert.equal((await tank()).quality,'STALE');
    assert.equal((await tank()).fuel_remaining_l,720);
    await p.query(`insert into telemetry_samples(truck_id,trip_id,device_id,ts,sample_kind,raw,odometer_km,speed_kmh,seq)
      values($1,$2,$3,$4,'OPERATIONAL','{"source":"REVB1_LINK_LITE","ecu_fuel_total_l":9001.5}',10000.6,21,2)`,
    [s.truck,s.trip,s.device,date(now,-15)]);
    assert.equal((await tank()).quality,'APPROXIMATE');
    assert.equal((await tank()).fuel_remaining_l,718.5);
    await p.query('update telemetry_samples set odometer_km=10003 where seq=2');
    assert.equal((await tank()).quality,'NO_TELEMETRY_REFERENCE');
  } finally { await p.close(); }
});

test('confiança conta apenas um horizonte comprovado por viagem independente', async () => {
  const p=await db();
  try {
    const t0=new Date();
    const s=await createTruck(p,date(t0,-60));
    const doc={...route,remainingM:route.distanceM,gpsAccuracyM:12,progressSampledAt:t0.toISOString()};
    const confidence=(input:object=doc)=>one<string>(p,
      "select truckbox_trip_v1.terrain_forecast_v1($1,$2,$3::jsonb,210)->>'confidence'",[s.truck,s.trip,input]);
    const older=async (count:number, trip:string) => {
      await p.query(`with inserted as (
        insert into truckbox_trip_v1.forecast_snapshots_v1(truck_id,trip_id,gross_t,model_version,sample_at)
        select $1,$2,72,'TEST_TERRAIN',now()-make_interval(secs=>n) from generate_series(1,$3::int) g(n)
        returning id)
        insert into truckbox_trip_v1.forecast_evaluations_v1(snapshot_id,horizon,status,source,error_pct,evidence)
        select id,'next50','APPROXIMATE','PID250_ECU_CONTINUOUS',4,'{"gpsCoveragePct":97}' from inserted`,
      [s.truck,trip,count]);
    };
    await older(24,randomUUID());
    assert.equal(await confidence(),'LOW');
    for(let i=0;i<2;i++) await older(1,randomUUID());
    assert.equal(await confidence(),'MEDIUM');
    for(let i=0;i<5;i++) await older(1,randomUUID());
    assert.equal(await confidence(),'HIGH');
    assert.equal(await confidence({...doc,progressSampledAt:date(t0,-60)}),'LOW');
  } finally { await p.close(); }
});

test('horizonte comparável com deriva, PID 250, reinicialização e preservação da avaliação', async () => {
  const p=await db();
  try {
    const t0=new Date(Date.now()-4000_000);
    const s=await createTruck(p,date(t0,-60));
    const horizon=2500, distance=50000, odometer=10000, measured=72.12, planned=71.64;
    await p.query(`insert into public.gps_samples(truck_id,device_id,source,ts,lat,lon,accuracy_m,speed_kmh,created_at)
      select $1,$2,'ANDROID_MULTIMEDIA',$3::timestamptz+make_interval(secs=>n),-24,
        -52+n::float8/$4*$5/203165*2,8,72,$3::timestamptz+make_interval(secs=>n)
      from generate_series(0,$4::int,10) g(n)`,[s.truck,s.device,t0.toISOString(),horizon,distance]);
    await p.query(`insert into telemetry_samples(truck_id,trip_id,device_id,ts,sample_kind,raw,odometer_km)
      select $1,$2,$3,$4::timestamptz+make_interval(secs=>n),'OPERATIONAL',
        jsonb_build_object('source','REVB1_LINK_LITE','ecu_fuel_total_l',100000+n::float8/$5*$6),$7+n::float8/$5*51.15
      from generate_series(0,$5::int,10) g(n)`,[s.truck,s.trip,s.device,t0.toISOString(),horizon,measured,odometer]);
    const snapshot=randomUUID();
    await p.query(`insert into truckbox_trip_v1.forecast_snapshots_v1
      (id,truck_id,trip_id,route_id,route_attached_at,route_revision,model_version,confidence,gps_at,sample_at,
       accuracy_m,odometer_km,route_position_m,route_distance_m,prediction)
      values($1,$2,$3,$4,$5,1,'TEST_TERRAIN','LOW',$6,$6,8,$7,0,203165,$8::jsonb)`,
    [snapshot,s.truck,s.trip,s.plan,s.attached,t0.toISOString(),odometer,{horizons:{next50:{distanceM:distance,liters:planned}}}]);
    for(let i=0;i<=horizon;i+=60) await p.query(`insert into truckbox_trip_v1.forecast_progress_v1
      values($1,$2,$3,$4,$5,$5,1,-24,-52,8,$6,$7,$8)`,
    [s.truck,s.trip,s.plan,s.attached,date(t0,i),distance*i/horizon,odometer+51.15*i/horizon,51.15*i/horizon]);
    await p.query('insert into truckbox_trip_v1.forecast_progress_v1 values($1,$2,$3,$4,$5,$5,2,-24,-51,8,50000,10051.15,51.15)',
      [s.truck,s.trip,s.plan,s.attached,date(t0,horizon)]);
    const evaluate=()=>one<{status:string;source:string;observed_l:number;evidence:{reason:string}}>(
      p,"select truckbox_trip_v1.evaluate_horizon_v2($1,'next50')",[snapshot]);
    const result=await evaluate();
    assert.equal(result.status,'APPROXIMATE');
    assert.equal(result.source,'PID250_ECU_CONTINUOUS');
    assert.ok(Math.abs(result.observed_l-measured)<.000001);
    assert.equal(result.evidence.reason,'GPS_CORROBORATED_ODOMETER_DRIFT');
    await p.query(`insert into truckbox_trip_v1.forecast_evaluations_v1(snapshot_id,horizon,status)
      values($1,'next50','ROUTE_MISMATCH')`,[snapshot]);
    const reprocess=async(apply:boolean)=>one<{applied:boolean}>(p,"select truckbox_trip_v1.reprocess_forecast_v2($1,$2,'next50',$3)",[s.truck,snapshot,apply]);
    assert.equal((await reprocess(false)).applied,false);
    assert.equal((await reprocess(true)).applied,true);
    assert.equal(await one(p,'select count(*)::int from truckbox_trip_v1.forecast_evaluation_revisions'),1);
    assert.equal((await reprocess(true)).applied,false);
    await p.query(`update public.telemetry_samples set raw=jsonb_set(raw,'{ecu_fuel_total_l}','5')
      where ts=$1 and truck_id=$2`,[date(t0,1000),s.truck]);
    assert.equal((await evaluate()).evidence.reason,'COUNTER_CONFLICT');
    await p.query(`insert into truckbox_trip_v1.route_deviations(truck_id,trip_id,route_id,route_attached_at,route_revision,started_at,confirmed_at)
      values($1,$2,$3,$4,1,$5,$6)`,[s.truck,s.trip,s.plan,s.attached,date(t0,900),date(t0,960)]);
    assert.equal((await evaluate()).evidence.reason,'CONFIRMED_DEVIATION_OVERLAP');
    await p.query('update truckbox_trip_v1.route_deviations set started_at=$1,confirmed_at=$2',[date(t0,2700),date(t0,2760)]);
    assert.equal((await evaluate()).evidence.reason,'COUNTER_CONFLICT');
    assert.equal(await one(p,"select status from truckbox_trip_v1.forecast_evaluations_v1 where snapshot_id=$1",[snapshot]),'APPROXIMATE');
  } finally { await p.close(); }
});

if (process.env.TRUCKBOX_REPLAY_DIR) test('reprodução local com GPS e geometria do caso Pitanga', async () => {
  const base=process.env.TRUCKBOX_REPLAY_DIR!;
  const [plan]=JSON.parse(await readFile(base+'/historic-shape.json','utf8'));
  const raw: GPS[]=[];
  for(const hour of [7,8,9,10,11]) raw.push(...JSON.parse(await readFile(base+'/history-'+hour+'.json','utf8')));
  const p=await db();
  try {
    const start=new Date('2026-11-29T08:50:00Z');
    const s=await createTruck(p,plan.attached_at,{...route,polyline:plan.polyline,distanceM:plan.distance_m});
    await fixes(p,s,raw);
    for(let seconds=0;seconds<=80*60;seconds+=10) await one(p,'select truckbox_trip_v1.route_monitor_tick_v2($1)',[date(start,seconds)]);
    const {rows}=await p.query(`select started_at,confirmed_at,ended_at from truckbox_trip_v1.route_deviations
      where truck_id=$1 order by started_at`,[s.truck]);
    assert.ok(rows.length>0);
    console.log('Pitanga: desvios confirmados em UTC', JSON.stringify(rows));
  } finally { await p.close(); }
});
