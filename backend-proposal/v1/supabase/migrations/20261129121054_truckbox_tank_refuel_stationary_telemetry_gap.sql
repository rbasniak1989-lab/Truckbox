CREATE OR REPLACE FUNCTION public.truckbox_fuel_range_metrics(p_truck_id uuid)
 RETURNS TABLE(capacity_l double precision, full_tank_at timestamp with time zone, full_tank_odometer_km double precision, consumed_since_full_l double precision, partial_added_l double precision, fuel_remaining_l double precision, fuel_percent double precision, average_basis_kml double precision, average_basis_source text, autonomy_km double precision, quality text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  cap double precision;
  f record;
  ref_ts timestamptz;
  ref_core double precision;
  current_core double precision;
  used_l double precision := 0;
  added_l double precision := 0;
  remain_l double precision;
  latest_odo double precision;
  latest_avg double precision;
  active_trip record;
  trip_used double precision := 0;
  trip_dist double precision := 0;
  trip_avg double precision;
  avg50 double precision;
  avg100 double precision;
  q50 text;
  q100 text;
  live_sample record;
  anchor_before record;
  anchor_after record;
  current_leg record;
  bad_steps bigint;
begin
  select t.fuel_tank_capacity_l into cap
  from public.trucks t where t.id=p_truck_id;

  if cap is null or cap<=0 then
    capacity_l:=null; quality:='NO_TANK_CAPACITY'; return next; return;
  end if;

  select fu.ts,fu.odometer_km into f
  from public.fuelings fu
  where fu.truck_id=p_truck_id and fu.full_tank=true
  order by fu.ts desc,fu.created_at desc limit 1;

  if f.ts is null then
    capacity_l:=cap; quality:='NO_FULL_TANK_REFERENCE'; return next; return;
  end if;


  -- Link Lite cumulative counter; never mix with the legacy Core epoch.
  select s.ts,s.speed_kmh as speed,s.raw->>'source' as source,
    case when jsonb_typeof(s.raw->'ecu_fuel_total_l')='number' then (s.raw->>'ecu_fuel_total_l')::float8 end as counter
  into live_sample from public.telemetry_samples s
  where s.truck_id=p_truck_id and s.sample_kind='OPERATIONAL' and s.ts<=now()+interval '1 minute'
  order by s.ts desc,s.seq desc limit 1;
  if live_sample.source='REVB1_LINK_LITE' or live_sample.counter is not null then
    capacity_l:=cap; full_tank_at:=f.ts; full_tank_odometer_km:=f.odometer_km;
    select coalesce(sum(fu.liters),0) into added_l from public.fuelings fu
      where fu.truck_id=p_truck_id and fu.ts>f.ts and fu.ts<=now() and not coalesce(fu.full_tank,false);
    partial_added_l:=added_l;
    -- Full-tank event while offline: display the declared capacity as stale,
    -- not as a measured balance, until the next operational sample arrives.
    if live_sample.counter is not null and live_sample.counter>=0
      and live_sample.ts<f.ts and live_sample.ts>=f.ts-interval '3 hours'
      and f.ts<=now() and f.ts>=now()-interval '3 hours'
      and live_sample.speed between 0 and 1 then
      fuel_remaining_l:=cap; fuel_percent:=100;
      quality:='STALE'; return next; return;
    end if;
    if live_sample.counter is null or live_sample.counter<0 or live_sample.ts<f.ts then
      quality:='NO_TELEMETRY_REFERENCE'; return next; return;
    end if;
    select s.ts,s.speed_kmh as speed,(s.raw->>'ecu_fuel_total_l')::float8 as counter,
      coalesce(s.odometer_km,case when jsonb_typeof(s.raw->'odometer_provisional_km')='number' then (s.raw->>'odometer_provisional_km')::float8 end) as odo
    into anchor_before from public.telemetry_samples s
    where s.truck_id=p_truck_id and s.sample_kind='OPERATIONAL' and s.ts<=f.ts and s.ts>=f.ts-interval '3 hours'
      and s.raw->>'source' is not distinct from live_sample.source and jsonb_typeof(s.raw->'ecu_fuel_total_l')='number'
    order by s.ts desc,s.seq desc limit 1;
    select s.ts,s.speed_kmh as speed,(s.raw->>'ecu_fuel_total_l')::float8 as counter,
      coalesce(s.odometer_km,case when jsonb_typeof(s.raw->'odometer_provisional_km')='number' then (s.raw->>'odometer_provisional_km')::float8 end) as odo
    into anchor_after from public.telemetry_samples s
    where s.truck_id=p_truck_id and s.sample_kind='OPERATIONAL' and s.ts>=f.ts and s.ts<=least(live_sample.ts,f.ts+interval '3 hours')
      and s.raw->>'source' is not distinct from live_sample.source and jsonb_typeof(s.raw->'ecu_fuel_total_l')='number'
    order by s.ts,s.seq limit 1;
    if anchor_before.ts is not null and anchor_after.ts is not null
      and abs(anchor_before.counter-anchor_after.counter)<=0.001
      and abs(anchor_before.odo-anchor_after.odo)<=0.2
      and (f.odometer_km is null or abs(anchor_after.odo-f.odometer_km)<=0.5) then
      ref_ts:=anchor_before.ts; ref_core:=anchor_before.counter;
    elsif anchor_before.ts is not null and anchor_before.ts>=f.ts-interval '30 seconds'
      and (f.odometer_km is null or abs(anchor_before.odo-f.odometer_km)<=0.5) then
      ref_ts:=anchor_before.ts; ref_core:=anchor_before.counter;
    elsif anchor_after.ts is not null and anchor_after.ts<=f.ts+interval '30 seconds'
      and (f.odometer_km is null or abs(anchor_after.odo-f.odometer_km)<=0.5) then
      ref_ts:=anchor_after.ts; ref_core:=anchor_after.counter;
    elsif anchor_before.ts is not null and anchor_after.ts is not null
      and anchor_before.speed between 0 and 1
      and anchor_before.counter>=0
      and anchor_after.counter-anchor_before.counter between 0 and 5
      and anchor_after.odo-anchor_before.odo between 0 and 2
      and (f.odometer_km is null or abs(anchor_before.odo-f.odometer_km)<=0.5) then
      -- Bounded stopped/refueling gap: debit the entire unobserved counter
      -- increase conservatively, including any fuel burned before filling.
      -- Original continuity checks below still apply to all counter steps.
      ref_ts:=anchor_before.ts; ref_core:=anchor_before.counter;
    else
      quality:='NO_TELEMETRY_REFERENCE'; return next; return;
    end if;
    select count(*) filter(where delta < -0.001 or delta > 1.0+180.0*elapsed/3600.0)
    into bad_steps from (
      select counter-lag(counter) over(order by ts,seq) delta,
        extract(epoch from ts-lag(ts) over(order by ts,seq)) elapsed
      from (select s.ts,s.seq,(s.raw->>'ecu_fuel_total_l')::float8 counter
        from public.telemetry_samples s where s.truck_id=p_truck_id and s.sample_kind='OPERATIONAL'
        and s.ts between ref_ts and live_sample.ts and s.raw->>'source' is not distinct from live_sample.source
        and jsonb_typeof(s.raw->'ecu_fuel_total_l')='number') samples
    ) deltas;
    used_l:=live_sample.counter-ref_core;
    if bad_steps>0 or used_l<0 or used_l>cap+added_l+1 then
      quality:='COUNTER_CONFLICT'; return next; return;
    end if;
    consumed_since_full_l:=used_l;
    fuel_remaining_l:=greatest(0,least(cap,cap-used_l+added_l));
    fuel_percent:=100*fuel_remaining_l/cap;
    select o.mode,case when o.mode='LOADED_TRIP' then t.distance_km else o.empty_distance_km end as dist,
      case when o.mode='LOADED_TRIP' then t.fuel_liters else o.empty_fuel_liters end as fuel
    into current_leg from public.operation_state o left join public.trips t
      on t.id=o.active_trip_id and t.truck_id=o.truck_id and t.status='ACTIVE'
    where o.truck_id=p_truck_id;
    if current_leg.dist>=20 and current_leg.fuel>0.5 and current_leg.dist/nullif(current_leg.fuel,0) between 0.15 and 5 then
      average_basis_kml:=current_leg.dist/current_leg.fuel;
      average_basis_source:=case when current_leg.mode='LOADED_TRIP' then 'ACTIVE_TRIP' else 'EMPTY_LEG' end;
    end if;
    autonomy_km:=case when average_basis_kml is not null then fuel_remaining_l*average_basis_kml end;
    quality:=case when live_sample.ts<now()-interval '3 minutes' then 'STALE'
                  when autonomy_km is null then 'NO_AVERAGE' else 'APPROXIMATE' end;
    return next; return;
  end if;

  /* Anchor the full-tank event to the persistent Core cumulative fuel counter.
     Do not use telemetry_samples.trip_fuel_l here: that field is normalized per
     operational trip and may reset when a new trip starts. */
  select s.ts,
         coalesce(nullif(s.raw->>'core_fuel_l','')::double precision,
                  nullif(s.raw->>'core_trip_fuel_l','')::double precision)
    into ref_ts, ref_core
  from public.telemetry_samples s
  where s.truck_id=p_truck_id
    and s.ts>=f.ts
    and coalesce(nullif(s.raw->>'core_fuel_l','')::double precision,
                 nullif(s.raw->>'core_trip_fuel_l','')::double precision) is not null
  order by s.ts asc,s.seq asc limit 1;

  if ref_ts is null then
    select s.ts,
           coalesce(nullif(s.raw->>'core_fuel_l','')::double precision,
                    nullif(s.raw->>'core_trip_fuel_l','')::double precision)
      into ref_ts, ref_core
    from public.telemetry_samples s
    where s.truck_id=p_truck_id
      and s.ts<f.ts
      and coalesce(nullif(s.raw->>'core_fuel_l','')::double precision,
                   nullif(s.raw->>'core_trip_fuel_l','')::double precision) is not null
    order by s.ts desc,s.seq desc limit 1;
  end if;

  select coalesce(nullif(s.raw->>'core_fuel_l','')::double precision,
                  nullif(s.raw->>'core_trip_fuel_l','')::double precision)
    into current_core
  from public.telemetry_samples s
  where s.truck_id=p_truck_id
    and coalesce(nullif(s.raw->>'core_fuel_l','')::double precision,
                 nullif(s.raw->>'core_trip_fuel_l','')::double precision) is not null
  order by s.ts desc,s.seq desc limit 1;

  if ref_core is not null and current_core is not null then
    if current_core >= ref_core then
      used_l := current_core-ref_core;
    elsif ref_ts is not null then
      /* Defensive fallback for a future Core counter reset. */
      select coalesce(sum(case when prev_core is not null and core_l>=prev_core
                               then core_l-prev_core else 0 end),0)
        into used_l
      from (
        select core_l,
               lag(core_l) over(order by ts,seq) as prev_core
        from (
          select s.ts,s.seq,
                 coalesce(nullif(s.raw->>'core_fuel_l','')::double precision,
                          nullif(s.raw->>'core_trip_fuel_l','')::double precision) as core_l
          from public.telemetry_samples s
          where s.truck_id=p_truck_id and s.ts>=ref_ts
        ) x
        where core_l is not null
      ) q;
    end if;
  end if;

  select coalesce(sum(fu.liters),0) into added_l
  from public.fuelings fu
  where fu.truck_id=p_truck_id and fu.ts>f.ts and coalesce(fu.full_tank,false)=false;

  if ref_core is null or current_core is null then
    capacity_l:=cap; full_tank_at:=f.ts; full_tank_odometer_km:=f.odometer_km; partial_added_l:=added_l; quality:='NO_TELEMETRY_REFERENCE'; return next; return;
  end if;
  remain_l:=greatest(0,least(cap,cap-used_l+added_l));

  select nullif((tl.data->>'odometer_km')::double precision,'NaN'::double precision),
         nullif((tl.data->>'trip_average_kml')::double precision,'NaN'::double precision)
    into latest_odo,latest_avg
  from public.telemetry_latest tl where tl.truck_id=p_truck_id limit 1;

  select tr.started_at,tr.start_odometer_km into active_trip
  from public.trips tr
  where tr.truck_id=p_truck_id and tr.status='ACTIVE'
  order by tr.started_at desc limit 1;

  if active_trip.started_at is not null and latest_odo is not null and active_trip.start_odometer_km is not null then
    trip_dist:=greatest(0,latest_odo-active_trip.start_odometer_km);
    select coalesce(sum(case when prev_fuel is not null and trip_fuel_l>=prev_fuel then trip_fuel_l-prev_fuel else 0 end),0)
      into trip_used
    from (
      select s.trip_fuel_l,lag(s.trip_fuel_l) over(order by s.ts,s.seq) prev_fuel
      from public.telemetry_samples s
      where s.truck_id=p_truck_id and s.trip_fuel_l is not null and s.ts>=active_trip.started_at
    ) q2;
    if trip_dist>=20 and trip_used>0.5 then trip_avg:=trip_dist/trip_used; end if;
  end if;

  select r.average_kml,r.quality into avg50,q50
  from public.truckbox_rolling_fuel_metrics(p_truck_id) r where r.window_km=50;
  select r.average_kml,r.quality into avg100,q100
  from public.truckbox_rolling_fuel_metrics(p_truck_id) r where r.window_km=100;

  capacity_l:=cap;
  full_tank_at:=f.ts;
  full_tank_odometer_km:=f.odometer_km;
  consumed_since_full_l:=used_l;
  partial_added_l:=added_l;
  fuel_remaining_l:=remain_l;
  fuel_percent:=case when cap>0 then remain_l/cap*100 else null end;

  if trip_avg is not null and trip_avg between 0.15 and 5 then
    average_basis_kml:=trip_avg; average_basis_source:='ACTIVE_TRIP';
  elsif avg50 is not null and avg50 between 0.15 and 5 and q50 in ('VALID','APPROXIMATE') then
    average_basis_kml:=avg50; average_basis_source:='LAST_50_KM';
  elsif avg100 is not null and avg100 between 0.15 and 5 and q100 in ('VALID','APPROXIMATE') then
    average_basis_kml:=avg100; average_basis_source:='LAST_100_KM';
  elsif latest_avg is not null and latest_avg between 0.15 and 5 then
    average_basis_kml:=latest_avg; average_basis_source:='SESSION_AVG';
  else
    average_basis_kml:=null; average_basis_source:=null;
  end if;

  autonomy_km:=case when average_basis_kml is not null then remain_l*average_basis_kml else null end;
  quality:=case when ref_ts is null or ref_core is null then 'NO_TELEMETRY_REFERENCE'
                when autonomy_km is null then 'NO_AVERAGE' else 'VALID' end;
  return next;
end;
$function$
