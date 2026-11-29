-- Restore the stored implementations from before the routing update.
-- Keep bindings, route audit, forecast history and the separately synced tank fix.
begin;
set local lock_timeout = '3s';
update truckbox_trip_v1.route_monitor_settings set automatic_enabled=false,monitor_enabled=false;
select cron.alter_job(job_id:=jobid,active:=false) from cron.job where jobname='truckbox-route-monitor-v2';
alter table truckbox_trip_v1.bindings disable trigger guard_route_revision_v2;
alter table truckbox_trip_v1.bindings disable trigger audit_route_revision_v2;

CREATE OR REPLACE FUNCTION public.truckbox_trip_route_v1(p_truck uuid, p_trip uuid, p_financial boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  legacy_id uuid;
  bound truckbox_trip_v1.bindings%rowtype;
  result jsonb;
begin
  select t.route_simulation_id into legacy_id from public.trips t join public.operation_state o
    on o.truck_id=t.truck_id and o.active_trip_id=t.id and o.mode='LOADED_TRIP'
    where t.id=p_trip and t.truck_id=p_truck and t.status='ACTIVE';
  if not found then return null; end if;
  select * into bound from truckbox_trip_v1.bindings b where b.trip_id=p_trip and b.truck_id=p_truck;
  if bound.provider='HERE' then
    select p.route || jsonb_build_object('id',p.id,'tripId',p_trip,'createdAt',p.created_at,'validUntil',p.valid_until)
      into result from truckbox_trip_v1.plans p
      where p.id=bound.plan_id and p.truck_id=p_truck and p.trip_id=p_trip and p.valid_until>clock_timestamp();
    if result is not null and p_financial then
      result:=result || jsonb_build_object('paid',coalesce((
        select jsonb_agg(jsonb_build_object('key',r.toll_key,'cents',r.cents) order by r.toll_key)
        from truckbox_trip_v1.toll_receipts r where r.trip_id=p_trip and r.truck_id=p_truck and r.plan_id=bound.plan_id
      ),'[]'::jsonb));
    end if;
    return result;
  end if;

  select jsonb_build_object('id',s.id,'tripId',p_trip,'provider','GOOGLE','profile','CAR',
    'polyline',s.encoded_polyline,'distanceM',round(s.route_distance_km*1000)::integer,
    'durationSec',round(s.route_duration_seconds)::integer,'createdAt',s.created_at,
    'tollCoverage','UNAVAILABLE','tolls','[]'::jsonb)
  into result from public.route_simulations s
  where s.id=coalesce(bound.plan_id,legacy_id) and s.truck_id=p_truck
    and (s.started_trip_id is null or s.started_trip_id=p_trip)
    and length(s.encoded_polyline) between 4 and 42000
    and s.route_distance_km between 0.001 and 25000
    and s.route_duration_seconds between 1 and 1209600;
  return result;
end $function$;

CREATE OR REPLACE FUNCTION truckbox_trip_v1.route_progress_v1(p_truck uuid, p_route jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
 g record; encoded text; route_m double precision;
 i integer:=1; n integer; k integer; d integer; v bigint; shift integer; component bigint;
 lat bigint:=0; lon bigint:=0; last_lat double precision; last_lon double precision;
 y double precision; x double precision; dx double precision; dy double precision; px double precision; py double precision;
 len double precision; f double precision; err double precision; total double precision:=0;
 positions double precision[]:='{}'; errors double precision[]:='{}'; best double precision:=1e9; best_at double precision;
begin
 if p_route is null or p_route->>'provider'<>'HERE' then return p_route; end if;
 p_route:=p_route||jsonb_build_object('revision',coalesce((p_route->>'revision')::int,1));
 select l.lat,l.lon,l.ts,l.accuracy_m into g from public.gps_latest l
 join public.devices d on d.id=l.device_id and d.truck_id=l.truck_id and d.active
 where l.truck_id=p_truck and l.source in ('ANDROID_MULTIMEDIA','ANDROID_PHONE')
 and l.ts between statement_timestamp()-interval '90 seconds' and statement_timestamp()+interval '5 seconds'
 and l.accuracy_m between 0 and 75 and l.lat between -90 and 90 and l.lon between -180 and 180
 order by l.ts desc limit 1;
 if not found then return p_route; end if;
 encoded:=p_route->>'polyline'; route_m:=(p_route->>'distanceM')::double precision; n:=length(encoded);
 if n is null or n not between 4 and 42000 or route_m not between 1 and 25000000 then return p_route; end if;
 while i<=n loop
   for k in 1..2 loop
     v:=0;shift:=0;
     loop
       if i>n or shift>30 then return p_route; end if;
       d:=ascii(substr(encoded,i,1))-63;i:=i+1;
       if d not between 0 and 63 then return p_route; end if;
       v:=v+((d&31)::bigint<<shift);shift:=shift+5;
       exit when d<32;
     end loop;
     component:=case when (v&1)=1 then -(v+1)/2 else v/2 end;
     if k=1 then lat:=lat+component;else lon:=lon+component;end if;
   end loop;
   y:=lat/100000.0;x:=lon/100000.0;
   if y not between -90 and 90 or x not between -180 and 180 then return p_route;end if;
   if last_lat is not null then
     dx:=(x-last_lon)*111195.0*cos(radians(last_lat));dy:=(y-last_lat)*111195.0;
     px:=(g.lon-last_lon)*111195.0*cos(radians(last_lat));py:=(g.lat-last_lat)*111195.0;
     len:=sqrt(dx*dx+dy*dy);
     if len>0 then
       f:=greatest(0,least(1,(px*dx+py*dy)/(len*len)));
       err:=sqrt(power(px-f*dx,2)+power(py-f*dy,2));
       if err<=150 then
         positions:=array_append(positions,total+f*len);errors:=array_append(errors,err);
         if err<best then best:=err;best_at:=total+f*len;end if;
       end if;
       total:=total+len;
     end if;
   end if;
   last_lat:=y;last_lon:=x;
 end loop;
 if total<=0 or best_at is null or best>least(150,greatest(45,g.accuracy_m*2)) then return p_route;end if;
 if exists(select 1 from unnest(positions,errors) m(pos,error) where error<=best+10 and abs(pos-best_at)>500) then return p_route;end if;
 return p_route||jsonb_build_object('remainingM',greatest(0,least(route_m,route_m*(1-best_at/total))),
 'progressSampledAt',g.ts);
end $function$;

CREATE OR REPLACE FUNCTION truckbox_trip_v1.terrain_forecast_v1(p_truck uuid, p_trip uuid, p_route jsonb, p_balance double precision)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
with meta as materialized (
 select t.id, (p_route->>'distanceM')::float8 dist,(p_route->>'remainingM')::float8 remaining,
 floor((t.weight_t+k.tare_weight_t)*1000/10000)::int*10000 weight_bin
 from public.trips t join public.trucks k on k.id=t.truck_id
 where t.id=p_trip and t.truck_id=p_truck and t.weight_t>0 and k.tare_weight_t>0
 and p_route->>'tripId'=p_trip::text and p_route->>'provider'='HERE'
 and p_route->>'elevationSource'='HERE_ROUTING_V8' and jsonb_typeof(p_route->'elevation')='array'
 and (p_route->>'remainingM')::float8 between 0 and (p_route->>'distanceM')::float8
 and abs((p_route->>'truckWeightKg')::float8-(t.weight_t+k.tare_weight_t)*1000)<=5000
), points as (
 select (x->>'distanceM')::float8 d,(x->>'altitudeM')::float8 z
 from meta cross join lateral jsonb_array_elements(p_route->'elevation') x
), edges as (
 select d a,lead(d) over(order by d) b,z,lead(z) over(order by d) nz from points
), parts as (
 select min(a) a,max(b) b,sum(greatest(nz-z,0)) up,sum(greatest(z-nz,0)) down
 from edges where b>a and z between -500 and 9000 and nz between -500 and 9000
 group by floor(a/5000)
), hist as materialized (
 select floor(h.ascent_m/h.distance_km/5)::int ab,floor(h.descent_m/h.distance_km/5)::int db,
 sum(h.ascent_m)/sum(h.distance_km) up_rate,sum(h.descent_m)/sum(h.distance_km) down_rate,
 sum(h.distance_km)/sum(h.fuel_l) kml,count(*) n
 from truckbox_ai.route_pass_cells_v1 h join meta m on h.weight_bin_kg=m.weight_bin
 join public.trips t on t.id::text=h.pass_id and t.truck_id=h.truck_id and t.status='COMPLETED'
 where h.truck_id=p_truck and h.distance_km>=.5 and h.samples>=20 and h.fuel_l>0
 and h.observed_kml between .5 and 6 and h.ascent_m>=0 and h.descent_m>=0
 group by 1,2 having count(distinct h.pass_id)>=2 and count(*)>=3 and sum(h.distance_km)>=5
), modeled as materialized (
 select s.*,coalesce(h.kml,fb.kml) kml,h.ab,h.db,h.n,
 case when h.kml is not null then 'SIMILAR_TERRAIN' when fb.kml is not null then 'NEARBY_TERRAIN_CONSERVATIVE' else 'UNSUPPORTED' end basis,
 fb.support_keys
 from parts s
 left join lateral (
 select * from hist h where abs(h.up_rate-1000*s.up/(s.b-s.a))<=greatest(8,.35*1000*s.up/(s.b-s.a))
 and abs(h.down_rate-1000*s.down/(s.b-s.a))<=greatest(8,.35*1000*s.down/(s.b-s.a))
 order by abs(h.up_rate-1000*s.up/(s.b-s.a))+abs(h.down_rate-1000*s.down/(s.b-s.a)),h.n desc,h.ab,h.db limit 1
 ) h on true
 left join lateral (
 select 1/nullif(sum(v.w/v.kml)/nullif(sum(v.w),0),0) kml,
 array_agg((v.ab::text||':'||v.db::text)) support_keys
 from (
 select g.*,1.0/(1+2*abs(g.up_rate-1000*s.up/(s.b-s.a))+abs(g.down_rate-least(1000*s.down/(s.b-s.a),(select max(down_rate) from hist)))) w
 from hist g
 where h.kml is null
 and abs(g.up_rate-1000*s.up/(s.b-s.a))<=greatest(8,.35*1000*s.up/(s.b-s.a))
 and (1000*s.down/(s.b-s.a)<=15 or g.down_rate>=5)
 and g.kml between .5 and 6
 order by 2*abs(g.up_rate-1000*s.up/(s.b-s.a))+abs(g.down_rate-least(1000*s.down/(s.b-s.a),(select max(down_rate) from hist))),g.n desc,g.ab,g.db limit 3
 ) v
 ) fb on true
), windows as (
 select v.key,m.dist-m.remaining a,m.dist-m.remaining+least(m.remaining,v.span) b
 from meta m cross join(values('next50',50000::float8),('next100',100000),('destination',25000000)) v(key,span)
), totals as (
 select w.key,w.b-w.a distance_m,coalesce(sum(greatest(0,least(s.b,w.b)-greatest(s.a,w.a))) filter(where s.kml is not null),0) covered,
 coalesce(sum(greatest(0,least(s.b,w.b)-greatest(s.a,w.a))/1000/s.kml),0) liters,
 coalesce(sum(greatest(0,least(s.b,w.b)-greatest(s.a,w.a))) filter(where s.basis='NEARBY_TERRAIN_CONSERVATIVE'),0) fallback_m,
 coalesce(sum(s.up*greatest(0,least(s.b,w.b)-greatest(s.a,w.a))/(s.b-s.a)),0) ascent,
 coalesce(sum(s.down*greatest(0,least(s.b,w.b)-greatest(s.a,w.a))/(s.b-s.a)),0) descent
 from windows w left join modeled s on s.b>w.a and s.a<w.b group by w.key,w.a,w.b
), horizons as (
 select jsonb_object_agg(key,case when covered>=distance_m-.01 then jsonb_build_object(
 'distanceM',distance_m,'liters',liters,'fallbackDistanceM',fallback_m,'directCoveragePct',case when distance_m>0 then 100*(covered-fallback_m)/distance_m end,'averageKml',case when liters>0 then distance_m/1000/liters end,
 'ascentM',ascent,'descentM',descent,'terrain',case when ascent+descent<distance_m/1000*5 then 'FLAT' when ascent>2*descent then 'ASCENT' when descent>2*ascent then 'DESCENT' else 'MIXED' end,
 'fuelAtEndLiters',case when p_balance>=0 then p_balance-liters end) else null end) j from totals
), support as (
 select coalesce(sum(h.n),0)::int n from hist h where exists(select 1 from modeled s where s.kml is not null and ((s.ab=h.ab and s.db=h.db) or (h.ab::text||':'||h.db::text)=any(s.support_keys)))
)
select case when exists(select 1 from meta) and exists(select 1 from totals where covered>=distance_m-.01) then jsonb_build_object(
 'method','TRUCK_TERRAIN_HISTORY_V1','tripId',p_trip,'routeId',p_route->>'id','routeRevision',(p_route->>'revision')::int,
 'modelVersion','terrain-passcells-v2-nearby','confidence','LOW','historySamples',support.n,'computedAt',statement_timestamp(),
 'horizons',horizons.j) else null end
from horizons cross join support
$function$;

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
   if r is null or r->>'id'<>t.plan_id::text or r->>'remainingM' is null or r->>'elevationSource' is distinct from 'HERE_ROUTING_V8' then continue;end if;
   select l.* into g from public.gps_latest l join public.devices d on d.id=l.device_id and d.truck_id=l.truck_id and d.active
   where l.truck_id=t.truck_id and l.ts=(r->>'progressSampledAt')::timestamptz
   and l.source in ('ANDROID_MULTIMEDIA','ANDROID_PHONE') and l.accuracy_m between 0 and 75
   order by l.ts desc,l.source limit 1;
   if not found or g.ts<clock_timestamp()-interval '60 seconds' then continue;end if;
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

CREATE OR REPLACE FUNCTION truckbox_trip_v1.evaluate_forecast_history_v1()
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
 s record; before_point record; after_point record; f jsonb; target double precision; end_odo double precision;
 end_at timestamptz; ratio double precision; actual_km double precision; predicted_km double precision;
 predicted_l double precision; observed_l double precision; covered double precision; dc double precision; tc double precision;
 status_value text; n integer:=0; added integer; last_binding record;
begin
 if not pg_try_advisory_xact_lock(hashtextextended('truckbox_forecast_evaluation_v1',0)) then return 0;end if;
 for s in
 select h.*,v.key horizon,v.value horizon_prediction,t.status trip_status,t.ended_at,t.end_odometer_km,
 b.plan_id current_plan,b.attached_at current_binding
 from truckbox_trip_v1.forecast_snapshots_v1 h join public.trips t on t.id=h.trip_id and t.truck_id=h.truck_id
 left join truckbox_trip_v1.bindings b on b.trip_id=h.trip_id and b.truck_id=h.truck_id
 cross join lateral jsonb_each(h.prediction->'horizons') v
 left join truckbox_trip_v1.forecast_evaluations_v1 e on e.snapshot_id=h.id and e.horizon=v.key
 where v.key in ('next50','next100','destination') and jsonb_typeof(v.value)='object'
 and (e.snapshot_id is null or (e.status='INSUFFICIENT_COVERAGE' and e.evaluated_at<now()-interval '15 minutes' and e.evaluated_at>now()-interval '7 days'))
 and (t.status<>'ACTIVE' or b.attached_at is distinct from h.route_attached_at or b.plan_id is distinct from h.route_id or exists(
 select 1 from truckbox_trip_v1.forecast_progress_v1 c where c.trip_id=h.trip_id and c.route_attached_at=h.route_attached_at and c.gps_at>=h.gps_at
 and c.route_position_m>=h.route_position_m+(v.value->>'distanceM')::float8- case when v.key='destination' then 500 else 0 end))
 order by h.created_at limit 100
 loop
  begin
  target:=s.route_position_m+(s.horizon_prediction->>'distanceM')::float8;
  predicted_km:=(s.horizon_prediction->>'distanceM')::float8/1000;
  predicted_l:=(s.horizon_prediction->>'liters')::float8;
  end_odo:=null;end_at:=null;actual_km:=null;observed_l:=null;covered:=null;dc:=null;tc:=null;status_value:=null;f:=null;
  if predicted_km<.1 or predicted_l<0 then continue;end if;
  select c.* into after_point from truckbox_trip_v1.forecast_progress_v1 c
    where c.trip_id=s.trip_id and c.route_attached_at=s.route_attached_at and c.route_id=s.route_id
    and c.gps_at>s.gps_at and c.route_position_m>=target order by c.gps_at limit 1;
  if found then
    select c.* into before_point from truckbox_trip_v1.forecast_progress_v1 c
    where c.trip_id=s.trip_id and c.route_attached_at=s.route_attached_at and c.route_id=s.route_id
    and c.gps_at>=s.gps_at and c.gps_at<after_point.gps_at and c.route_position_m<target
    order by c.gps_at desc limit 1;
    if found and after_point.route_position_m>before_point.route_position_m
       and after_point.route_position_m-before_point.route_position_m<=3000
       and after_point.odometer_km>=before_point.odometer_km
       and after_point.sample_at>=before_point.sample_at then
      ratio:=(target-before_point.route_position_m)/(after_point.route_position_m-before_point.route_position_m);
      end_odo:=before_point.odometer_km+ratio*(after_point.odometer_km-before_point.odometer_km);
      end_at:=before_point.sample_at+ratio*(after_point.sample_at-before_point.sample_at);
    else status_value:='ROUTE_MISMATCH';end if;
  elsif s.horizon='destination' and s.trip_status='COMPLETED' and s.current_plan=s.route_id and s.current_binding=s.route_attached_at then
    select c.* into before_point from truckbox_trip_v1.forecast_progress_v1 c
    where c.trip_id=s.trip_id and c.route_attached_at=s.route_attached_at and c.route_id=s.route_id and c.gps_at>=s.gps_at
    order by c.gps_at desc limit 1;
    if found and abs(before_point.route_position_m-target)<=500 and s.end_odometer_km>=before_point.odometer_km
       and s.end_odometer_km-before_point.odometer_km<=1 and s.ended_at>=before_point.sample_at then
       end_odo:=s.end_odometer_km;end_at:=s.ended_at;
    else status_value:='TRIP_ENDED_BEFORE_HORIZON';end if;
  elsif s.current_plan is distinct from s.route_id or s.current_binding is distinct from s.route_attached_at then
    status_value:='ROUTE_CHANGED';
  elsif s.trip_status<>'ACTIVE' then status_value:='TRIP_ENDED_BEFORE_HORIZON';
  else continue;
  end if;
  if end_odo is not null then
    actual_km:=end_odo-s.odometer_km;
    if actual_km<=0 or end_at<=s.sample_at or abs(actual_km-predicted_km)>greatest(1,predicted_km*.02)
       or exists(select 1 from truckbox_trip_v1.forecast_progress_v1 c
         where c.trip_id=s.trip_id and c.route_attached_at=s.route_attached_at and c.route_id=s.route_id
         and c.gps_at>=s.gps_at and c.sample_at<=end_at
         and abs((c.odometer_km-s.odometer_km)-(c.route_position_m-s.route_position_m)/1000)>greatest(1,abs(c.route_position_m-s.route_position_m)/1000*.02))
    then status_value:='ROUTE_MISMATCH';
    elsif clock_timestamp()<end_at+interval '2 minutes' then continue;
    else
      f:=truckbox_trip_v1.forecast_observed_fuel_v1(s.truck_id,s.trip_id,s.odometer_km,end_odo,s.sample_at,end_at);
      covered:=(f->>'coveredKm')::float8;dc:=(f->>'distanceCoveragePct')::float8;tc:=(f->>'timeCoveragePct')::float8;
      if dc>=98 and tc>=95 then
        observed_l:=(f->>'observedLiters')::float8;status_value:='APPROXIMATE';
      else status_value:='INSUFFICIENT_COVERAGE';end if;
    end if;
  end if;
  if status_value is null then continue;end if;
  insert into truckbox_trip_v1.forecast_evaluations_v1(snapshot_id,horizon,status,predicted_l,observed_l,observed_km,covered_km,distance_coverage_pct,time_coverage_pct,target_route_m,end_odometer_km,end_sample_at,error_l,error_pct,source)
  values(s.id,s.horizon,status_value,predicted_l,observed_l,actual_km,covered,dc,tc,target,end_odo,end_at,
    case when status_value='APPROXIMATE' then observed_l-predicted_l end,
    case when status_value='APPROXIMATE' and predicted_l>0 then 100*(observed_l-predicted_l)/predicted_l end,f->>'source')
  on conflict(snapshot_id,horizon) do update set evaluated_at=clock_timestamp(),status=excluded.status,
    observed_l=excluded.observed_l,observed_km=excluded.observed_km,covered_km=excluded.covered_km,
    distance_coverage_pct=excluded.distance_coverage_pct,time_coverage_pct=excluded.time_coverage_pct,
    target_route_m=excluded.target_route_m,end_odometer_km=excluded.end_odometer_km,end_sample_at=excluded.end_sample_at,
    error_l=excluded.error_l,error_pct=excluded.error_pct,source=excluded.source
  where forecast_evaluations_v1.status='INSUFFICIENT_COVERAGE';
  get diagnostics added=row_count;n:=n+added;
  exception when others then raise warning 'forecast evaluation failed for snapshot %: %',s.id,sqlstate;end;
 end loop;
 return n;
end $function$;

commit;
