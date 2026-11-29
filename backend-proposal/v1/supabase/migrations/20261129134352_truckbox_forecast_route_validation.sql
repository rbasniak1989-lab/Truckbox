set local lock_timeout = '3s';
alter table truckbox_trip_v1.forecast_evaluations_v1 add column evidence jsonb;
create table truckbox_trip_v1.forecast_evaluation_revisions (
  id bigint generated always as identity primary key,
  snapshot_id uuid not null,
  horizon text not null,
  replaced_at timestamptz not null default clock_timestamp(),
  previous_evaluation jsonb not null
);
create index forecast_evaluation_revisions_snapshot_idx
  on truckbox_trip_v1.forecast_evaluation_revisions(snapshot_id,horizon,replaced_at);
alter table truckbox_trip_v1.forecast_evaluation_revisions enable row level security;

create function truckbox_trip_v1.archive_evaluation_v2()
returns trigger language plpgsql set search_path to '' as $$
begin
  insert into truckbox_trip_v1.forecast_evaluation_revisions(snapshot_id,horizon,previous_evaluation)
  values(old.snapshot_id,old.horizon,to_jsonb(old));
  return new;
end $$;

create function truckbox_trip_v1.evaluate_horizon_v2(p_snapshot uuid,p_horizon text,p_at timestamptz default clock_timestamp())
returns jsonb language plpgsql stable set search_path to '' as $$
declare
  s record; before_fix record; after_fix record;
  fuel jsonb; trace jsonb; evidence jsonb; outcome text; reason text; source text;
  cutoff timestamptz; end_gps timestamptz; end_at timestamptz;
  pred_l float8; target float8; planned_km float8; end_odo float8; actual_km float8; ratio float8;
  observed_l float8; covered float8; dc float8; tc float8; gps_coverage float8; drift_pct float8;
  strict_mismatch boolean; route_line text;
begin
  if p_horizon not in ('next50','next100','destination') then return null; end if;
  select h.*,h.prediction->'horizons'->p_horizon pred,t.status trip_status,t.ended_at,t.end_odometer_km,
    b.plan_id current_plan,b.attached_at current_binding
  into s from truckbox_trip_v1.forecast_snapshots_v1 h
  join public.trips t on t.id=h.trip_id and t.truck_id=h.truck_id
  left join truckbox_trip_v1.bindings b on b.trip_id=h.trip_id and b.truck_id=h.truck_id
  where h.id=p_snapshot;
  if not found or jsonb_typeof(s.pred) is distinct from 'object' then return null; end if;
  planned_km:=(s.pred->>'distanceM')::float8/1000;
  pred_l:=(s.pred->>'liters')::float8;
  if planned_km is null or planned_km<.1 or pred_l is null or pred_l<0 then return null; end if;
  target:=s.route_position_m+1000*planned_km;
  select least(s.ended_at,case when s.current_binding>s.route_attached_at then s.current_binding end,
    (select min(r.revised_at) from truckbox_trip_v1.route_revisions r
      where r.truck_id=s.truck_id and r.trip_id=s.trip_id and r.previous_route_id=s.route_id
        and r.previous_attached_at=s.route_attached_at),
    (select min(h.route_attached_at) from truckbox_trip_v1.forecast_snapshots_v1 h
      where h.truck_id=s.truck_id and h.trip_id=s.trip_id and h.route_attached_at>s.route_attached_at)) into cutoff;

  select c.* into after_fix from truckbox_trip_v1.forecast_progress_v1 c
  where c.truck_id=s.truck_id and c.trip_id=s.trip_id and c.route_id=s.route_id and c.route_attached_at=s.route_attached_at
    and c.gps_at>s.gps_at and c.route_position_m>=target and c.gps_at<=coalesce(cutoff,p_at)
  order by c.gps_at limit 1;
  if found then
    select c.* into before_fix from truckbox_trip_v1.forecast_progress_v1 c
    where c.truck_id=s.truck_id and c.trip_id=s.trip_id and c.route_id=s.route_id and c.route_attached_at=s.route_attached_at
      and c.gps_at>=s.gps_at and c.gps_at<after_fix.gps_at and c.route_position_m<target
    order by c.gps_at desc limit 1;
    if found and after_fix.route_position_m-before_fix.route_position_m between .01 and 3000
      and after_fix.odometer_km>=before_fix.odometer_km and after_fix.sample_at>=before_fix.sample_at
      and after_fix.gps_at-before_fix.gps_at<=interval '3 minutes' then
      ratio:=(target-before_fix.route_position_m)/(after_fix.route_position_m-before_fix.route_position_m);
      end_gps:=before_fix.gps_at+ratio*(after_fix.gps_at-before_fix.gps_at);
      end_at:=before_fix.sample_at+ratio*(after_fix.sample_at-before_fix.sample_at);
      end_odo:=before_fix.odometer_km+ratio*(after_fix.odometer_km-before_fix.odometer_km);
    else
      end_gps:=after_fix.gps_at;
      outcome:='INSUFFICIENT_COVERAGE'; reason:='UNBRACKETED_ROUTE_TARGET';
    end if;
  elsif p_horizon='destination' and s.trip_status='COMPLETED'
    and s.current_plan=s.route_id and s.current_binding=s.route_attached_at then
    select c.* into before_fix from truckbox_trip_v1.forecast_progress_v1 c
    where c.truck_id=s.truck_id and c.trip_id=s.trip_id and c.route_id=s.route_id and c.route_attached_at=s.route_attached_at
      and c.gps_at between s.gps_at and s.ended_at order by c.gps_at desc limit 1;
    if found and abs(before_fix.route_position_m-target)<=500
      and s.end_odometer_km-before_fix.odometer_km between 0 and 1
      and s.ended_at-before_fix.sample_at between interval '0 seconds' and interval '3 minutes' then
      end_gps:=s.ended_at; end_at:=s.ended_at; end_odo:=s.end_odometer_km;
    else outcome:='TRIP_ENDED_BEFORE_HORIZON'; reason:='TRIP_ENDED_BEFORE_TARGET'; end if;
  elsif s.current_plan is distinct from s.route_id or s.current_binding is distinct from s.route_attached_at then
    outcome:='ROUTE_CHANGED'; reason:='REVISION_ENDED_BEFORE_TARGET';
  elsif s.trip_status<>'ACTIVE' then
    outcome:='TRIP_ENDED_BEFORE_HORIZON'; reason:='TRIP_ENDED_BEFORE_TARGET';
  else return null;
  end if;

  if end_at is not null and p_at<end_at+interval '2 minutes' then return null; end if;
  if exists(select 1 from truckbox_trip_v1.route_deviations d
    where d.truck_id=s.truck_id and d.trip_id=s.trip_id and d.route_id=s.route_id and d.route_attached_at=s.route_attached_at
      and d.started_at<coalesce(end_gps,cutoff,p_at) and coalesce(d.ended_at,'infinity')>s.gps_at) then
    outcome:='ROUTE_MISMATCH'; reason:='CONFIRMED_DEVIATION_OVERLAP';
  end if;

  actual_km:=end_odo-s.odometer_km;
  if outcome is null and end_at is not null then
    if end_gps<=s.gps_at or end_at<=s.sample_at or actual_km<=0 then
      outcome:='ROUTE_MISMATCH'; reason:='NON_MONOTONIC_PROGRESS';
    else
      select p.route->>'polyline' into route_line from truckbox_trip_v1.plans p
      where p.id=s.route_id and p.truck_id=s.truck_id and p.trip_id=s.trip_id;
      trace:=truckbox_trip_v1.forecast_trace_v2(s.truck_id,route_line,s.route_distance_m,s.gps_at,end_gps);
      gps_coverage:=coalesce((trace->>'gpsCoveragePct')::float8,0);
      drift_pct:=100*(actual_km-planned_km)/planned_km;
      strict_mismatch:=abs(actual_km-planned_km)>greatest(1,planned_km*.02) or exists (
        select 1 from truckbox_trip_v1.forecast_progress_v1 c
        where c.truck_id=s.truck_id and c.trip_id=s.trip_id and c.route_id=s.route_id
          and c.route_attached_at=s.route_attached_at and c.gps_at between s.gps_at and end_gps
          and abs((c.odometer_km-s.odometer_km)-(c.route_position_m-s.route_position_m)/1000)
            >greatest(1,abs(c.route_position_m-s.route_position_m)/1000*.02));
      if (trace->>'distantFixes')::int>=3 or abs(actual_km-planned_km)>greatest(1.25,planned_km*.05) then
        outcome:='ROUTE_MISMATCH'; reason:='GPS_OR_DISTANCE_DIVERGENCE';
      elsif gps_coverage<(case when strict_mismatch then 95 else 90 end)
        or abs((trace->>'traceAdvanceM')::float8/1000-planned_km)>greatest(1,planned_km*.05) then
        outcome:='INSUFFICIENT_COVERAGE'; reason:='GPS_CORRIDOR_UNPROVEN';
      else
        fuel:=truckbox_trip_v1.forecast_pid250_v2(s.truck_id,s.trip_id,s.sample_at,end_at);
        if fuel->>'status'='CONTINUOUS' then
          observed_l:=(fuel->>'liters')::float8; dc:=100; tc:=100; covered:=actual_km; source:=fuel->>'source';
          outcome:='APPROXIMATE'; reason:=case when strict_mismatch then 'GPS_CORROBORATED_ODOMETER_DRIFT' else 'ROUTE_AND_COUNTER_MATCH' end;
        elsif fuel->>'status' in ('COUNTER_CONFLICT','MULTIPLE_DEVICES') then
          outcome:='INSUFFICIENT_COVERAGE'; reason:=fuel->>'status';
        else
          fuel:=truckbox_trip_v1.forecast_observed_fuel_v1(s.truck_id,s.trip_id,s.odometer_km,end_odo,s.sample_at,end_at);
          covered:=(fuel->>'coveredKm')::float8; dc:=(fuel->>'distanceCoveragePct')::float8; tc:=(fuel->>'timeCoveragePct')::float8;
          if dc>=98 and tc>=95 then
            observed_l:=(fuel->>'observedLiters')::float8; source:=fuel->>'source';
            outcome:='APPROXIMATE'; reason:='ROUTE_MATCH_PID183_FALLBACK';
          else outcome:='INSUFFICIENT_COVERAGE'; reason:='FUEL_COVERAGE_UNPROVEN'; end if;
        end if;
      end if;
    end if;
  end if;
  if outcome is null then return null; end if;
  evidence:=coalesce(trace,'{}'::jsonb)||jsonb_build_object('reason',reason,'plannedKm',planned_km,
    'odometerDriftPct',drift_pct,'endGpsAt',end_gps,'revision',s.route_revision);
  return jsonb_build_object('snapshot_id',s.id,'horizon',p_horizon,'status',outcome,'predicted_l',pred_l,
    'observed_l',observed_l,'observed_km',actual_km,'covered_km',covered,'distance_coverage_pct',dc,
    'time_coverage_pct',tc,'target_route_m',target,'end_odometer_km',end_odo,'end_sample_at',end_at,
    'error_l',observed_l-pred_l,'error_pct',100*(observed_l-pred_l)/nullif(pred_l,0),
    'source',source,'evidence',evidence,'evaluated_at',p_at);
end $$;

create function truckbox_trip_v1.save_evaluation_v2(p_evaluation jsonb,p_reprocess boolean default false)
returns integer language plpgsql set search_path to '' as $$
declare touched int;
begin
  insert into truckbox_trip_v1.forecast_evaluations_v1
  select * from jsonb_populate_record(null::truckbox_trip_v1.forecast_evaluations_v1,p_evaluation)
  on conflict(snapshot_id,horizon) do update set
    evaluated_at=excluded.evaluated_at,status=excluded.status,observed_l=excluded.observed_l,observed_km=excluded.observed_km,
    covered_km=excluded.covered_km,distance_coverage_pct=excluded.distance_coverage_pct,
    time_coverage_pct=excluded.time_coverage_pct,target_route_m=excluded.target_route_m,end_odometer_km=excluded.end_odometer_km,
    end_sample_at=excluded.end_sample_at,error_l=excluded.error_l,error_pct=excluded.error_pct,
    source=excluded.source,evidence=excluded.evidence
  where forecast_evaluations_v1.status='INSUFFICIENT_COVERAGE'
    or (p_reprocess and forecast_evaluations_v1.status='ROUTE_MISMATCH' and excluded.status='APPROXIMATE');
  get diagnostics touched=row_count;
  return touched;
end $$;

create or replace function truckbox_trip_v1.evaluate_forecast_history_v1()
returns integer language plpgsql set search_path to '' as $$
declare item record; result jsonb; evaluated integer:=0;
begin
  if not pg_try_advisory_xact_lock(hashtextextended('truckbox_forecast_evaluation_v1',0)) then return 0; end if;
  for item in
    select h.id,v.key as horizon
    from truckbox_trip_v1.forecast_snapshots_v1 h join public.trips t on t.id=h.trip_id and t.truck_id=h.truck_id
    left join truckbox_trip_v1.bindings b on b.trip_id=h.trip_id and b.truck_id=h.truck_id
    cross join lateral jsonb_each(h.prediction->'horizons') v
    left join truckbox_trip_v1.forecast_evaluations_v1 e on e.snapshot_id=h.id and e.horizon=v.key
    where v.key in ('next50','next100','destination') and jsonb_typeof(v.value)='object'
      and (e.snapshot_id is null or (e.status='INSUFFICIENT_COVERAGE' and e.evaluated_at<now()-interval '1 hour'
        and h.created_at>now()-interval '7 days'))
      and (t.status<>'ACTIVE' or b.attached_at is distinct from h.route_attached_at or b.plan_id is distinct from h.route_id
        or exists(select 1 from truckbox_trip_v1.forecast_progress_v1 c
          where c.truck_id=h.truck_id and c.trip_id=h.trip_id and c.route_id=h.route_id and c.route_attached_at=h.route_attached_at
            and c.gps_at between h.gps_at and now()-interval '2 minutes'
            and c.route_position_m>=h.route_position_m+(v.value->>'distanceM')::float8))
    order by (e.snapshot_id is not null),h.created_at limit 20
  loop
    begin
      result:=truckbox_trip_v1.evaluate_horizon_v2(item.id,item.horizon);
      if result is not null then evaluated:=evaluated+truckbox_trip_v1.save_evaluation_v2(result); end if;
    exception when others then
      raise warning 'forecast evaluation failed for snapshot %: %',item.id,sqlstate;
    end;
  end loop;
  return evaluated;
end $$;

create function truckbox_trip_v1.reprocess_forecast_v2(p_truck uuid,p_snapshot uuid,p_horizon text,p_apply boolean default false)
returns jsonb language plpgsql set search_path to '' as $$
declare current_status text; result jsonb; applied int:=0;
begin
  perform pg_advisory_xact_lock(hashtextextended('truckbox_forecast_evaluation_v1',0));
  select e.status into current_status from truckbox_trip_v1.forecast_evaluations_v1 e
  join truckbox_trip_v1.forecast_snapshots_v1 s on s.id=e.snapshot_id
  where s.truck_id=p_truck and s.id=p_snapshot and e.horizon=p_horizon;
  if current_status is null or current_status not in ('ROUTE_MISMATCH','INSUFFICIENT_COVERAGE') then
    return jsonb_build_object('applied',false,'previousStatus',current_status);
  end if;
  result:=truckbox_trip_v1.evaluate_horizon_v2(p_snapshot,p_horizon);
  if p_apply and result->>'status'='APPROXIMATE' and (result#>>'{evidence,gpsCoveragePct}')::float8>=95
    and result->>'source'='PID250_ECU_CONTINUOUS' then
    applied:=truckbox_trip_v1.save_evaluation_v2(result,true);
  end if;
  return jsonb_build_object('applied',applied=1,'previousStatus',current_status,'candidate',result);
end $$;
create trigger archive_evaluation_v2 before update on truckbox_trip_v1.forecast_evaluations_v1
for each row execute function truckbox_trip_v1.archive_evaluation_v2();

create function truckbox_trip_v1.forecast_pid250_v2(p_truck uuid,p_trip uuid,p_start timestamptz,p_end timestamptz)
returns jsonb language sql stable set search_path to '' as $$
with samples as materialized (
  select distinct on (s.device_id,s.ts) s.device_id,s.ts,
    (s.raw->>'ecu_fuel_total_l')::float8 counter,
    case when jsonb_typeof(s.raw->'odometer_provisional_km')='number'
      then (s.raw->>'odometer_provisional_km')::float8 else s.odometer_km end odo
  from public.telemetry_samples s
  where s.truck_id=p_truck and s.trip_id=p_trip and s.sample_kind='OPERATIONAL'
    and s.raw->>'source'='REVB1_LINK_LITE'
    and jsonb_typeof(s.raw->'ecu_fuel_total_l')='number'
    and (s.raw->>'ecu_fuel_total_l')::float8>=0
    and s.ts between p_start-interval '30 seconds' and p_end+interval '30 seconds'
  order by s.device_id,s.ts,s.id desc
), endpoints as (
  select device_id,
    max(ts) filter (where ts<=p_start) start_before,
    min(ts) filter (where ts>=p_start) start_after,
    max(ts) filter (where ts<=p_end) end_before,
    min(ts) filter (where ts>=p_end) end_after
  from samples group by device_id
  having max(ts) filter (where ts<=p_start)>=p_start-interval '30 seconds'
    and min(ts) filter (where ts>=p_start)<=p_start+interval '30 seconds'
    and max(ts) filter (where ts<=p_end)>=p_end-interval '30 seconds'
    and min(ts) filter (where ts>=p_end)<=p_end+interval '30 seconds'
), deltas as (
  select s.*,lag(ts) over w prev_ts,lag(counter) over w prev_counter,lag(odo) over w prev_odo
  from samples s join endpoints e using (device_id) where s.ts between e.start_before and e.end_after
  window w as (partition by s.device_id order by s.ts)
), continuity as (
  select device_id,
    bool_or(prev_counter is not null and (counter-prev_counter<-.001 or
      counter-prev_counter>1+180*extract(epoch from ts-prev_ts)/3600.0)) counter_conflict,
    bool_or(prev_ts is not null and ts-prev_ts>interval '45 seconds'
      and not coalesce(ts-prev_ts<=interval '3 hours' and odo-prev_odo between 0 and .1
        and counter-prev_counter between 0 and .1,false)) gap
  from deltas group by device_id
), measured as (
  select c.counter_conflict,c.gap,
    ec.counter+coalesce((ed.counter-ec.counter)*extract(epoch from p_end-ec.ts)/nullif(extract(epoch from ed.ts-ec.ts),0),0) -
    (sc.counter+coalesce((sd.counter-sc.counter)*extract(epoch from p_start-sc.ts)/nullif(extract(epoch from sd.ts-sc.ts),0),0)) liters
  from endpoints e join continuity c using (device_id)
  join samples sc on sc.device_id=e.device_id and sc.ts=e.start_before
  join samples sd on sd.device_id=e.device_id and sd.ts=e.start_after
  join samples ec on ec.device_id=e.device_id and ec.ts=e.end_before
  join samples ed on ed.device_id=e.device_id and ed.ts=e.end_after
)
select case when count(*)=1 and not bool_or(counter_conflict or gap) and min(liters)>=0 then
  jsonb_build_object('status','CONTINUOUS','liters',min(liters),'source','PID250_ECU_CONTINUOUS')
  when bool_or(counter_conflict) then jsonb_build_object('status','COUNTER_CONFLICT')
  when count(*)>1 then jsonb_build_object('status','MULTIPLE_DEVICES')
  else jsonb_build_object('status','MISSING_REFERENCE') end from measured
$$;

-- Historical evidence of travel in the planned corridor, independently of the
-- provisional odometer. Bound the segment candidates before projecting the GPS.
create function truckbox_trip_v1.forecast_trace_v2(p_truck uuid,p_line text,p_route_m float8,p_start timestamptz,p_end timestamptz)
returns jsonb language sql stable set search_path to '' as $$
with vertices as (
  select seq,lat,lon,lead(lat) over w nlat,lead(lon) over w nlon
  from truckbox_trip_v1.polyline_points_v2(p_line) window w as (order by seq)
), vectors as (
  select *,111195*cos(radians((lat+nlat)/2)) scale_lon,
    (nlat-lat)*111195 dy,(nlon-lon)*111195*cos(radians((lat+nlat)/2)) dx
  from vertices where nlat is not null
), lengths as (
  select *,sqrt(dx*dx+dy*dy) len from vectors
), segments as materialized (
  select *,sum(len) over(order by seq)-len base_m,sum(len) over() total_m
  from lengths where len>0
), fixes as (
  select distinct on (date_bin('10 seconds',g.ts,'2024-01-01'::timestamptz))
    g.ts,g.id,g.lat,g.lon,g.accuracy_m,g.speed_kmh
  from public.gps_samples g join public.devices d on d.truck_id=g.truck_id and d.id=g.device_id
  where g.truck_id=p_truck and g.ts between p_start-interval '20 seconds' and p_end+interval '20 seconds'
    and g.source in ('ANDROID_MULTIMEDIA','ANDROID_PHONE') and g.accuracy_m between 0 and 50
    and g.created_at-g.ts<=interval '30 seconds' and g.created_at-g.ts>=interval '-5 seconds'
    and g.lat between -85 and 85 and g.lon between -180 and 180 and (g.lat<>0 or g.lon<>0)
  order by date_bin('10 seconds',g.ts,'2024-01-01'::timestamptz),g.accuracy_m,g.ts,g.id
), points as (
  select g.*, m.position_m, m.error_m
  from fixes g left join lateral (
    select sqrt(power(v.px-s.dx*f.fraction,2)+power(v.py-s.dy*f.fraction,2)) error_m,
      (s.base_m+s.len*f.fraction)*p_route_m/s.total_m position_m
    from segments s
    cross join lateral (select (g.lon-s.lon)*s.scale_lon px,(g.lat-s.lat)*111195 py) v
    cross join lateral (select greatest(0,least(1,(s.dx*v.px+s.dy*v.py)/(s.len*s.len))) fraction) f
    where g.lat between least(s.lat,s.nlat)-.006 and greatest(s.lat,s.nlat)+.006
      and g.lon between least(s.lon,s.nlon)-600/s.scale_lon and greatest(s.lon,s.nlon)+600/s.scale_lon
    order by 1,s.seq limit 1
  ) m on true
), status as (
  select *,coalesce(error_m<=greatest(75,accuracy_m*2),false) matched from points
), paired as (
  select *,lag(ts) over w prev_ts,lag(matched) over w prev_matched,lag(position_m) over w prev_position,
    lag(lat) over w prev_lat,lag(lon) over w prev_lon
  from status window w as (order by ts,id)
), steps as (
  select *,least(1,greatest(0,extract(epoch from least(p_end,ts)-greatest(p_start,prev_ts))
    /nullif(extract(epoch from ts-prev_ts),0))) fraction,
    truckbox_trip_v1.gps_distance_v2(lat,lon,prev_lat,prev_lon) step_m
  from paired where prev_ts< p_end and ts>p_start
), coverage as (
  select *,matched and prev_matched and ts-prev_ts<=interval '30 seconds'
    and position_m-prev_position between -150 and step_m*1.20+120 as credible
  from steps
), stats as (
  select count(*) samples,
    coalesce(sum(extract(epoch from ts-prev_ts)*fraction) filter (where credible),0) covered_seconds,
    coalesce(sum(greatest(0,position_m-prev_position)*fraction) filter(where credible),0) advance_m,
    coalesce(sum(step_m*fraction) filter(where credible and speed_kmh>=5),0) gps_path_m,
    count(*) filter(where not matched and (error_m is null or error_m-accuracy_m>500)
      and ts between p_start and p_end and speed_kmh>=20) distant_fixes
  from coverage
)
select jsonb_build_object('samples',samples,'gpsCoveragePct',round((100*covered_seconds/
  nullif(extract(epoch from p_end-p_start),0))::numeric,2),'traceAdvanceM',round(advance_m::numeric,1),
  'gpsPathM',round(gps_path_m::numeric,1),'distantFixes',distant_fixes,
  'geometryM',(select total_m from segments limit 1)) from stats
$$;

create or replace function truckbox_trip_v1.route_progress_v1(p_truck uuid,p_route jsonb)
returns jsonb language plpgsql stable set search_path to '' as $$
declare g record; match record;
begin
  if p_route is null or p_route->>'provider'<>'HERE' or coalesce((p_route->>'stale')::bool,false) then return p_route; end if;
  select l.lat,l.lon,l.ts,l.accuracy_m into g from public.gps_latest l
  join public.devices d on d.id=l.device_id and d.truck_id=l.truck_id and d.active
  where l.truck_id=p_truck and l.source in ('ANDROID_MULTIMEDIA','ANDROID_PHONE')
    and l.ts between statement_timestamp()-interval '90 seconds' and statement_timestamp()+interval '5 seconds'
    and l.accuracy_m between 0 and 75 and l.lat between -85 and 85 and l.lon between -180 and 180
  order by l.ts desc,l.source limit 1;
  if not found then return p_route; end if;
  select * into match from truckbox_trip_v1.project_route_v2(
    p_route->>'polyline',g.lat,g.lon,(p_route->>'distanceM')::float8);
  if match.error_m is null or match.error_m>least(150,greatest(45,g.accuracy_m*2)) or match.ambiguous then return p_route; end if;
  return p_route||jsonb_build_object('remainingM',greatest(0,(p_route->>'distanceM')::float8-match.position_m),
    'progressSampledAt',g.ts,'gpsAccuracyM',g.accuracy_m);
end $$;

-- Reuse the deployed model under its original coefficients and historical bins.
alter function truckbox_trip_v1.terrain_forecast_v1(uuid,uuid,jsonb,float8) rename to terrain_forecast_base_v2;

create function truckbox_trip_v1.terrain_forecast_v1(p_truck uuid,p_trip uuid,p_route jsonb,p_balance float8)
returns jsonb language plpgsql stable set search_path to '' as $$
declare
  f jsonb; independent int; mean_error float8; history_n int; direct float8; accuracy float8;
  level text := 'LOW';
begin
  if coalesce((p_route->>'stale')::bool,false) then return null; end if;
  f:=truckbox_trip_v1.terrain_forecast_base_v2(p_truck,p_trip,p_route,p_balance);
  if f is null then return null; end if;
  select count(*),avg(abs(error_pct)) into independent,mean_error from (
    select distinct on (s.trip_id) s.trip_id,e.error_pct
    from truckbox_trip_v1.forecast_snapshots_v1 s
    join truckbox_trip_v1.forecast_evaluations_v1 e on e.snapshot_id=s.id
    join public.trips t on t.id=p_trip and t.truck_id=p_truck
    join public.trucks k on k.id=p_truck
    where s.truck_id=p_truck and s.trip_id<>p_trip and s.model_version=f->>'modelVersion'
      and abs(s.gross_t-(t.weight_t+k.tare_weight_t))<=10
      and e.status='APPROXIMATE' and e.source='PID250_ECU_CONTINUOUS' and e.error_pct is not null
      and (e.evidence->>'gpsCoveragePct')::float8>=95 and e.horizon in ('next50','next100')
    order by s.trip_id,s.sample_at,e.horizon
  ) one_window_per_trip;
  history_n:=(f->>'historySamples')::int; accuracy:=(p_route->>'gpsAccuracyM')::float8;
  select min((x.value->>'directCoveragePct')::float8) into direct from jsonb_each(f->'horizons') x
  where (x.value->>'distanceM')::float8>1000;
  if (p_route->>'progressSampledAt')::timestamptz>=statement_timestamp()-interval '30 seconds' then
    if independent>=8 and mean_error<=7 and history_n>=24 and direct>=90 and accuracy<=20 then level:='HIGH';
    elsif independent>=3 and mean_error<=12 and history_n>=12 and direct>=70 and accuracy<=35 then level:='MEDIUM'; end if;
  end if;
  return f||jsonb_build_object('confidence',level,'independentTrips',independent,
    'meanAbsoluteObservedErrorPct',mean_error);
end $$;


CREATE OR REPLACE FUNCTION truckbox_trip_v1.capture_forecast_history_v1()
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
 t record; r jsonb; f jsonb; g record; s record; v_tank double precision; v_pos double precision;
 v_dist double precision; v_odo double precision; v_trip_km double precision; v_count integer:=0; added integer;
begin
 if not pg_try_advisory_xact_lock(hashtextextended('truckbox_forecast_capture_v1',0)) then return 0; end if;
 for t in select tr.id,tr.truck_id,tr.start_odometer_km,tr.distance_km,tr.weight_t,k.tare_weight_t,
                 b.plan_id,b.attached_at
   from public.operation_state o join public.trips tr on tr.id=o.active_trip_id and tr.truck_id=o.truck_id
   join public.trucks k on k.id=tr.truck_id
   join truckbox_trip_v1.bindings b on b.trip_id=tr.id and b.truck_id=tr.truck_id and b.provider='HERE'
   where o.mode='LOADED_TRIP' and tr.status='ACTIVE' and tr.start_odometer_km is not null and tr.weight_t>0 and k.tare_weight_t>0
 loop
  begin
   r:=truckbox_trip_v1.route_progress_v1(t.truck_id,public.truckbox_trip_route_v1(t.truck_id,t.id,false));
   if r is null or r->>'stale'='true' or r->>'id'<>t.plan_id::text or r->>'remainingM' is null or r->>'elevationSource' is distinct from 'HERE_ROUTING_V8' then continue;end if;
   select l.* into g from public.gps_latest l join public.devices d on d.id=l.device_id and d.truck_id=l.truck_id and d.active
   where l.truck_id=t.truck_id and l.ts=(r->>'progressSampledAt')::timestamptz
   and l.source in ('ANDROID_MULTIMEDIA','ANDROID_PHONE') and l.accuracy_m between 0 and 75
   order by l.ts desc,l.source limit 1;
   if not found or g.ts<t.attached_at or g.ts<clock_timestamp()-interval '60 seconds' then continue;end if;
   select x.id,x.ts,(x.raw->>'odometer_provisional_km')::float8 odo into s
   from public.telemetry_samples x where x.trip_id=t.id and x.truck_id=t.truck_id and x.sample_kind='OPERATIONAL'
    and x.ts between g.ts-interval '15 seconds' and g.ts+interval '5 seconds'
    and x.raw->>'source'='REVB1_LINK_LITE' and x.raw->>'odometer_provisional_km' ~ '^[0-9]+(\.[0-9]+)?$'
    and (x.raw->>'odometer_provisional_km')::float8 between t.start_odometer_km and t.start_odometer_km+coalesce(t.distance_km,0)+2
    and x.raw->'w183'->0->>3='10000'
   order by abs(extract(epoch from x.ts-g.ts)),x.id desc limit 1;
   if not found then continue;end if;
   v_odo:=s.odo; v_trip_km:=v_odo-t.start_odometer_km;
   v_dist:=(r->>'distanceM')::float8; v_pos:=v_dist-(r->>'remainingM')::float8;
   if v_pos<0 or v_pos>v_dist or v_trip_km<0 then continue;end if;
   insert into truckbox_trip_v1.forecast_progress_v1(truck_id,trip_id,route_id,route_attached_at,gps_at,sample_at,sample_id,lat,lon,accuracy_m,route_position_m,odometer_km,trip_km)
   values(t.truck_id,t.id,t.plan_id,t.attached_at,g.ts,s.ts,s.id,g.lat,g.lon,g.accuracy_m,v_pos,v_odo,v_trip_km)
   on conflict do nothing;
   select fuel_remaining_l into v_tank from public.truckbox_fuel_range_metrics(t.truck_id);
   f:=truckbox_trip_v1.terrain_forecast_v1(t.truck_id,t.id,r,v_tank);
   if f is null or f->>'routeId' is distinct from t.plan_id::text then continue;end if;
   insert into truckbox_trip_v1.forecast_snapshots_v1(truck_id,trip_id,route_id,route_attached_at,route_revision,model_version,confidence,gps_at,sample_at,sample_id,lat,lon,accuracy_m,odometer_km,trip_km,bucket10,route_position_m,route_distance_m,cargo_t,gross_t,tank_l,prediction)
   values(t.truck_id,t.id,t.plan_id,t.attached_at,(f->>'routeRevision')::integer,f->>'modelVersion',f->>'confidence',g.ts,s.ts,s.id,g.lat,g.lon,g.accuracy_m,v_odo,v_trip_km,floor(v_trip_km/10)::integer,v_pos,v_dist,t.weight_t,t.weight_t+t.tare_weight_t,v_tank,f)
   on conflict do nothing;
   get diagnostics added=row_count; v_count:=v_count+added;
  exception when others then
   raise warning 'forecast capture failed for trip %: %',t.id,sqlstate;
  end;
 end loop;
 return v_count;
end $function$;

revoke all on function truckbox_trip_v1.archive_evaluation_v2(),
  truckbox_trip_v1.forecast_pid250_v2(uuid,uuid,timestamptz,timestamptz),
  truckbox_trip_v1.forecast_trace_v2(uuid,text,float8,timestamptz,timestamptz),
  truckbox_trip_v1.terrain_forecast_v1(uuid,uuid,jsonb,float8),
  truckbox_trip_v1.evaluate_horizon_v2(uuid,text,timestamptz),
  truckbox_trip_v1.save_evaluation_v2(jsonb,boolean),
  truckbox_trip_v1.reprocess_forecast_v2(uuid,uuid,text,boolean)
  from public,anon,authenticated;
