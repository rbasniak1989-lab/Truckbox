set local lock_timeout = '3s';
create table truckbox_trip_v1.route_runtime (
  singleton boolean primary key default true check (singleton),
  worker_url text check (worker_url is null or worker_url ~
    '^https://[a-z0-9]+\.supabase\.co/functions/v1/truckbox-trip-v1/internal/reroute$'),
  here_daily_limit integer not null default 240 check (here_daily_limit between 1 and 1000000),
  here_monthly_limit integer not null default 1500 check (here_monthly_limit between 1 and 10000000),
  here_requests_per_second integer not null default 10 check (here_requests_per_second between 1 and 100),
  waypoint_radius_m integer not null default 200 check (waypoint_radius_m between 50 and 1000),
  max_retry_seconds integer not null default 3600 check (max_retry_seconds between 60 and 86400)
);
insert into truckbox_trip_v1.route_runtime default values;

create table truckbox_trip_v1.route_closures (
  id uuid primary key default gen_random_uuid(),
  truck_id uuid references public.trucks(id) on delete cascade,
  segment_id text not null check (segment_id ~ '^here:cm:segment:[0-9]+(#[+-])?$'),
  verified_source text not null check (length(btrim(verified_source)) between 1 and 300),
  starts_at timestamptz not null,
  ends_at timestamptz not null check (ends_at > starts_at)
);
create index route_closures_truck_period_idx on truckbox_trip_v1.route_closures(truck_id,starts_at,ends_at);

create table truckbox_trip_v1.route_attempts (
  id uuid primary key default gen_random_uuid(),
  truck_id uuid not null,
  trip_id uuid not null,
  route_id uuid not null,
  route_attached_at timestamptz not null,
  deviation_id uuid not null references truckbox_trip_v1.route_deviations(id),
  gps_at timestamptz not null,
  latitude float8 not null,
  longitude float8 not null,
  accuracy_m float8 not null,
  previous_remaining_m float8,
  started_at timestamptz not null default clock_timestamp(),
  finished_at timestamptz,
  result text,
  new_route_id uuid
);
create index route_attempts_truck_idx on truckbox_trip_v1.route_attempts(truck_id,started_at);
create index route_attempts_deviation_idx on truckbox_trip_v1.route_attempts(deviation_id);

create table truckbox_trip_v1.manual_route_requests (
  truck_id uuid not null,
  client_id uuid not null,
  request_hash text not null,
  lease_id uuid not null,
  leased_until timestamptz not null,
  primary key (truck_id,client_id)
);

create table truckbox_trip_v1.here_requests (
  id bigint generated always as identity primary key,
  truck_id uuid not null,
  attempt_id uuid references truckbox_trip_v1.route_attempts(id),
  kind text not null check (kind in ('INITIAL_ROUTE','MANUAL_REROUTE','AUTOMATIC_REROUTE','GEOCODE','ELEVATION')),
  elevation_requested boolean not null,
  requested_at timestamptz not null default clock_timestamp(),
  finished_at timestamptz,
  http_status integer check (http_status between 100 and 599),
  error_code text
);
create index here_requests_time_idx on truckbox_trip_v1.here_requests(requested_at);
create index here_requests_truck_time_idx on truckbox_trip_v1.here_requests(truck_id,requested_at);
create index here_requests_attempt_idx on truckbox_trip_v1.here_requests(attempt_id);
create unique index here_requests_once_per_attempt
  on truckbox_trip_v1.here_requests(attempt_id) where kind='AUTOMATIC_REROUTE';

alter table truckbox_trip_v1.route_runtime enable row level security;
alter table truckbox_trip_v1.route_closures enable row level security;
alter table truckbox_trip_v1.route_attempts enable row level security;
alter table truckbox_trip_v1.manual_route_requests enable row level security;
alter table truckbox_trip_v1.here_requests enable row level security;

create function public.truckbox_route_manual_reserve_v2(p_uid text,p_hash text,p_payload jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  d public.devices%rowtype; old truckbox_trip_v1.manual_route_requests%rowtype;
  v_client uuid := (p_payload->>'clientId')::uuid;
  v_hash text := p_payload->>'requestHash';
  v_lease uuid := gen_random_uuid();
  context jsonb;
  v_kind text;
begin
  select * into d from public.devices where device_uid=p_uid and token_hash=p_hash and active
    and device_type in ('CORE','DRIVER_APP');
  if not found then raise exception 'driver_unauthorized'; end if;
  if v_client is null or v_hash is null or v_hash !~ '^[a-f0-9]{64}$' then raise exception 'driver_invalid_route'; end if;
  perform pg_advisory_xact_lock(hashtextextended(d.truck_id::text,89738));
  delete from truckbox_trip_v1.manual_route_requests where truck_id=d.truck_id
    and leased_until<=clock_timestamp()-interval '1 day';
  select * into old from truckbox_trip_v1.manual_route_requests where truck_id=d.truck_id and client_id=v_client;
  if old.request_hash is distinct from v_hash and old.truck_id is not null then raise exception 'driver_invalid_route'; end if;
  context := public.truckbox_driver_trip_v1(p_uid,p_hash,'get_route_batch',p_payload);
  if context->>'found'='true' then return context; end if;
  if old.leased_until>clock_timestamp() then raise exception 'driver_route_in_progress'; end if;
  context := public.truckbox_driver_trip_v1(p_uid,p_hash,'reserve_route',p_payload);
  select case when exists(select 1 from truckbox_trip_v1.bindings b where b.trip_id=t.id and b.truck_id=t.truck_id)
    then 'MANUAL_REROUTE' else 'INITIAL_ROUTE' end into v_kind
  from public.trips t where t.truck_id=d.truck_id and t.client_uid=p_payload->>'tripClientUid' and t.status='ACTIVE';
  insert into truckbox_trip_v1.manual_route_requests values(d.truck_id,v_client,v_hash,v_lease,clock_timestamp()+interval '2 minutes')
    on conflict (truck_id,client_id) do update set lease_id=excluded.lease_id,leased_until=excluded.leased_until;
  return context||jsonb_build_object('truckId',d.truck_id,'leaseId',v_lease,'kind',v_kind);
end $$;

create function public.truckbox_route_manual_finish_v2(p_truck uuid,p_client uuid,p_lease uuid)
returns void language sql security definer set search_path to '' as $$
  update truckbox_trip_v1.manual_route_requests set leased_until=clock_timestamp()
  where truck_id=p_truck and client_id=p_client and lease_id=p_lease
$$;

create function public.truckbox_here_reserve_v2(p_truck uuid,p_kind text,p_elevation boolean,p_attempt uuid default null)
returns text language plpgsql security definer set search_path to '' as $$
declare
  rt truckbox_trip_v1.route_runtime%rowtype;
  cfg truckbox_trip_v1.route_monitor_settings%rowtype;
  v_now timestamptz := clock_timestamp();
  day_start timestamptz := date_trunc('day',v_now,'UTC');
  month_start timestamptz := date_trunc('month',v_now,'UTC');
  usage record; reservation bigint;
begin
  if not exists(select 1 from public.trucks where id=p_truck) then return null; end if;
  if p_attempt is not null and not exists(
     select 1 from truckbox_trip_v1.route_monitor_state s
     join truckbox_trip_v1.route_monitor_settings c using (truck_id)
     join truckbox_trip_v1.bindings b on b.truck_id=s.truck_id and b.trip_id=s.trip_id and b.plan_id=s.route_id and b.attached_at=s.route_attached_at
     where s.truck_id=p_truck and s.attempt_id=p_attempt and s.attempt_until>v_now
       and s.deviation_id is not null and c.automatic_enabled and c.monitor_enabled)
    then return null; end if;
  if p_kind='AUTOMATIC_REROUTE' and p_attempt is null then return null; end if;
  perform pg_advisory_xact_lock(hashtextextended('truckbox_here_quota_v2',0));
  select * into rt from truckbox_trip_v1.route_runtime where singleton;
  select * into cfg from truckbox_trip_v1.route_monitor_settings where truck_id=p_truck;
  select count(*) filter (where requested_at>=month_start) as month_all,
    count(*) filter (where requested_at>=month_start and truck_id=p_truck) as month_truck,
    count(*) filter (where requested_at>=day_start) as day_all,
    count(*) filter (where requested_at>=day_start and truck_id=p_truck) as day_truck,
    count(*) filter (where requested_at>=v_now-interval '1 second') as last_second
  into usage from truckbox_trip_v1.here_requests where requested_at>=least(month_start,v_now-interval '1 second');
  if usage.month_all>=rt.here_monthly_limit or usage.day_all>=rt.here_daily_limit or
    usage.month_truck>=coalesce(cfg.here_monthly_limit,500) or usage.day_truck>=coalesce(cfg.here_daily_limit,80) or
    usage.last_second>=rt.here_requests_per_second then return null; end if;
  insert into truckbox_trip_v1.here_requests(truck_id,attempt_id,kind,elevation_requested)
    values(p_truck,p_attempt,p_kind,p_elevation) on conflict do nothing returning id into reservation;
  return reservation::text;
end $$;

create function public.truckbox_here_finish_v2(p_id bigint,p_status integer,p_error text)
returns void language sql security definer set search_path to '' as $$
  update truckbox_trip_v1.here_requests set finished_at=clock_timestamp(),http_status=p_status,
    error_code=left(p_error,80) where id=p_id and finished_at is null
$$;

create view truckbox_trip_v1.here_usage_v2 with (security_invoker=true) as
select truck_id,period,period_at,kind,
  count(*) calls,count(*) filter (where elevation_requested) as calls_with_elevation,
  count(*) filter (where error_code is not null) as errors,
  count(*) filter (where finished_at is null) as unfinished
from truckbox_trip_v1.here_requests
cross join lateral (values ('day',date_trunc('day',requested_at,'UTC')),
                           ('month',date_trunc('month',requested_at,'UTC'))) as p(period,period_at)
group by truck_id,period,period_at,kind;

create function public.truckbox_route_claim_v2(p_token text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_now timestamptz := clock_timestamp();
  job record; st truckbox_trip_v1.route_monitor_state%rowtype; attempt uuid;
  result jsonb := '[]'::jsonb; v_token text; dest_fix jsonb; all_vias jsonb; v_profile jsonb;
  previous_remaining float8;
begin
  select decrypted_secret into v_token from vault.decrypted_secrets where name='truckbox_route_worker_v2';
  if p_token is null or length(p_token)<>64 or v_token is null or
     extensions.digest(p_token,'sha256')<>extensions.digest(v_token,'sha256') then
    raise exception 'route_worker_unauthorized';
  end if;
  for job in
    select c.*,b.plan_id,b.trip_id,b.attached_at,b.route_revision,p.route,t.destination,t.weight_t,k.tare_weight_t
    from truckbox_trip_v1.route_monitor_settings c
    join public.trucks k on k.id=c.truck_id
    join public.operation_state o on o.truck_id=c.truck_id and o.mode='LOADED_TRIP'
    join public.trips t on t.id=o.active_trip_id and t.truck_id=c.truck_id and t.status='ACTIVE'
    join truckbox_trip_v1.bindings b on b.truck_id=c.truck_id and b.trip_id=t.id and b.provider='HERE'
    join truckbox_trip_v1.plans p on p.id=b.plan_id and p.truck_id=b.truck_id and p.trip_id=b.trip_id and p.valid_until>v_now
    join truckbox_trip_v1.route_monitor_state s on s.truck_id=b.truck_id and s.trip_id=b.trip_id
      and s.route_id=b.plan_id and s.route_attached_at=b.attached_at
    where c.automatic_enabled and c.monitor_enabled and s.deviation_id is not null
      and s.distinct_outside>=3
      and s.distinct_at-s.outside_since>=make_interval(secs=>c.confirmation_seconds)
      and s.distinct_at>=v_now-make_interval(secs=>c.sample_max_age_seconds)
      and coalesce(s.attempt_until,'-infinity')<=v_now and coalesce(s.retry_at,'-infinity')<=v_now
      and coalesce(s.last_attempt_at,'-infinity')<=v_now-make_interval(secs=>c.cooldown_seconds)
    order by s.distinct_at desc limit 12 for share of b skip locked
  loop
    select * into st from truckbox_trip_v1.route_monitor_state where truck_id=job.truck_id for update skip locked;
    if not found or st.route_attached_at<>job.attached_at or st.deviation_id is null
      or st.distinct_outside<3 or st.outside_since is null
      or st.distinct_at-st.outside_since<make_interval(secs=>job.confirmation_seconds)
      or st.distinct_at<v_now-make_interval(secs=>job.sample_max_age_seconds)
      or st.attempt_until>v_now or st.retry_at>v_now
      or st.last_attempt_at>v_now-make_interval(secs=>job.cooldown_seconds) then continue; end if;
    if st.attempt_id is not null then
      update truckbox_trip_v1.route_attempts set finished_at=v_now,result='WORKER_TIMEOUT'
        where id=st.attempt_id and result is null;
      update truckbox_trip_v1.route_monitor_state
        set attempt_id=null,attempt_until=null,failures=least(12,failures+1),
          retry_at=last_attempt_at+make_interval(secs=>greatest(job.cooldown_seconds,
            least((select max_retry_seconds from truckbox_trip_v1.route_runtime),
                 job.cooldown_seconds*(2^least(7,failures+1))::int)))
        where truck_id=job.truck_id returning * into st;
      if st.retry_at>v_now then continue; end if;
    end if;
    dest_fix := null;
    if lower(btrim(job.destination))=lower(btrim(job.route->>'destination')) then
      dest_fix := job.route#>'{navigation,destination}';
      if dest_fix is null then
        select jsonb_build_object('lat',lat,'lon',lon) into dest_fix
        from truckbox_trip_v1.polyline_points_v2(job.route->>'polyline') order by seq desc limit 1;
      end if;
    end if;
    all_vias := job.route#>'{navigation,waypoints}';
    if all_vias is null then
      select applied_waypoints into all_vias from truckbox_trip_v1.route_batches
      where truck_id=job.truck_id and trip_id=job.trip_id and job.plan_id=any(plan_ids) limit 1;
    end if;
    v_profile := coalesce(job.vehicle_profile,job.route#>'{navigation,vehicle}');
    if v_profile is not null and job.weight_t>0 and job.tare_weight_t>0 then
      v_profile := v_profile||jsonb_build_object('weightKg',round(1000*(job.weight_t+job.tare_weight_t)));
    else v_profile := null; end if;
    previous_remaining := st.last_remaining_m;
    if previous_remaining is null then
      select greatest(0,(job.route->>'distanceM')::float8-f.route_position_m) into previous_remaining
      from truckbox_trip_v1.forecast_progress_v1 f
      where f.truck_id=job.truck_id and f.trip_id=job.trip_id and f.route_id=job.plan_id
        and f.route_attached_at=job.attached_at and f.gps_at<=st.outside_since
      order by f.gps_at desc limit 1;
    end if;
    insert into truckbox_trip_v1.route_attempts(truck_id,trip_id,route_id,route_attached_at,deviation_id,
      gps_at,latitude,longitude,accuracy_m,previous_remaining_m,started_at)
      values(job.truck_id,job.trip_id,job.plan_id,job.attached_at,st.deviation_id,
        st.distinct_at,st.latitude,st.longitude,st.accuracy_m,previous_remaining,v_now)
      returning id into attempt;
    update truckbox_trip_v1.route_monitor_state set attempt_id=attempt,last_attempt_at=v_now,
      attempt_until=v_now+interval '90 seconds' where truck_id=job.truck_id;
    result := result||jsonb_build_array(jsonb_build_object(
      'attemptId',attempt,'truckId',job.truck_id,'destination',job.destination,'destinationFix',dest_fix,
      'gps',jsonb_build_object('lat',st.latitude,'lon',st.longitude,'headingDeg',st.heading_deg),
      'profile',v_profile,'waypoints',coalesce(all_vias,'[]'::jsonb),
      'avoidSegments',coalesce((select jsonb_agg(segment_id order by segment_id) from
        (select distinct segment_id from truckbox_trip_v1.route_closures
         where (truck_id is null or truck_id=job.truck_id) and v_now>=starts_at and v_now<ends_at
         order by segment_id limit 100) known),'[]'::jsonb)));
  end loop;
  return result;
end $$;

create function public.truckbox_route_remaining_waypoints_v2(p_attempt uuid,p_waypoints jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  a truckbox_trip_v1.route_attempts%rowtype; radius int; waypoint jsonb;
  last_visit timestamptz; visited_at timestamptz; wy float8; wx float8;
  remaining jsonb := '[]'::jsonb;
begin
  select * into a from truckbox_trip_v1.route_attempts where id=p_attempt and result is null;
  if not found or jsonb_typeof(p_waypoints) is distinct from 'array' or jsonb_array_length(p_waypoints)>5
    then raise exception 'invalid_waypoints'; end if;
  select waypoint_radius_m into radius from truckbox_trip_v1.route_runtime where singleton;
  last_visit := a.route_attached_at;
  for waypoint in select value from jsonb_array_elements(p_waypoints) loop
    wy := (waypoint->>'lat')::float8; wx := (waypoint->>'lon')::float8;
    if jsonb_typeof(waypoint) is distinct from 'object' or wy is null or wy not between -85 and 85
       or wx is null or wx not between -180 and 180 then raise exception 'invalid_waypoints'; end if;
    select g.ts into visited_at from public.gps_samples g
    join public.devices d on d.truck_id=a.truck_id and d.id=g.device_id and d.active
    where last_visit is not null and g.truck_id=a.truck_id and g.ts>=last_visit and g.ts<=a.gps_at
      and g.source in ('ANDROID_MULTIMEDIA','ANDROID_PHONE') and g.accuracy_m between 0 and 50
      and abs(g.lat-wy)<=(radius/110000.0) and abs(g.lon-wx)<=(radius/(110000.0*cos(radians(wy))))
      and truckbox_trip_v1.gps_distance_v2(wy,wx,g.lat,g.lon)+g.accuracy_m<=radius
    order by g.ts,g.id limit 1;
    if visited_at is null then remaining:=remaining||jsonb_build_array(waypoint); last_visit:=null;
    else last_visit:=visited_at; end if;
  end loop;
  return remaining;
end $$;

alter table truckbox_trip_v1.bindings add column reroute_attempt_id uuid references truckbox_trip_v1.route_attempts(id);
create index bindings_reroute_attempt_idx on truckbox_trip_v1.bindings(reroute_attempt_id);

create or replace function truckbox_trip_v1.guard_route_revision_v2()
returns trigger language plpgsql set search_path to '' as $$
begin
  if new.truck_id<>old.truck_id then raise exception 'route_truck_changed'; end if;
  if (new.plan_id,new.provider) is not distinct from (old.plan_id,old.provider) then
    new.attached_at:=old.attached_at; new.route_revision:=old.route_revision; new.reroute_attempt_id:=old.reroute_attempt_id;
  else
    new.attached_at:=clock_timestamp(); new.route_revision:=old.route_revision+1;
    if new.reroute_attempt_id is not distinct from old.reroute_attempt_id then new.reroute_attempt_id:=null; end if;
  end if;
  return new;
end $$;

create or replace function public.truckbox_trip_route_v1(p_truck uuid,p_trip uuid,p_financial boolean default false)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  legacy_id uuid; bound truckbox_trip_v1.bindings%rowtype; result jsonb;
  st truckbox_trip_v1.route_monitor_state%rowtype;
  initial_fix record;
begin
  select t.route_simulation_id into legacy_id from public.trips t join public.operation_state o
    on o.truck_id=t.truck_id and o.active_trip_id=t.id and o.mode='LOADED_TRIP'
    where t.id=p_trip and t.truck_id=p_truck and t.status='ACTIVE';
  if not found then return null; end if;
  select * into bound from truckbox_trip_v1.bindings b where b.trip_id=p_trip and b.truck_id=p_truck;
  if bound.provider='HERE' then
    select (p.route-'navigation')||jsonb_build_object('id',p.id,'tripId',p_trip,'createdAt',p.created_at,
      'validUntil',p.valid_until,'revision',bound.route_revision)
    into result from truckbox_trip_v1.plans p
    where p.id=bound.plan_id and p.truck_id=p_truck and p.trip_id=p_trip and p.valid_until>clock_timestamp();
    if result is null then return null; end if;
    if p_financial then
      result:=result||jsonb_build_object('paid',coalesce((
        select jsonb_agg(jsonb_build_object('key',r.toll_key,'cents',r.cents) order by r.toll_key)
        from truckbox_trip_v1.toll_receipts r where r.trip_id=p_trip and r.truck_id=p_truck and r.plan_id=bound.plan_id
      ),'[]'::jsonb));
    end if;
    select * into st from truckbox_trip_v1.route_monitor_state where truck_id=p_truck and trip_id=p_trip
      and route_id=bound.plan_id and route_attached_at=bound.attached_at and deviation_id is not null;
    if found then
      result:=result||jsonb_build_object('stale',true,'remainingM',st.last_remaining_m,'progressSampledAt',st.last_on_at);
    elsif bound.reroute_attempt_id is not null and bound.attached_at>=clock_timestamp()-interval '2 minutes' then
      select a.gps_at,a.accuracy_m into initial_fix from truckbox_trip_v1.route_attempts a
      where a.id=bound.reroute_attempt_id and a.truck_id=p_truck and a.trip_id=p_trip;
      if found then
        result:=result||jsonb_build_object('remainingM',(result->>'distanceM')::float8,
          'progressSampledAt',initial_fix.gps_at,'gpsAccuracyM',initial_fix.accuracy_m);
      end if;
    end if;
    return result;
  end if;
  select jsonb_build_object('id',s.id,'tripId',p_trip,'provider','GOOGLE','profile','CAR',
    'polyline',s.encoded_polyline,'distanceM',round(s.route_distance_km*1000)::integer,
    'durationSec',round(s.route_duration_seconds)::integer,'createdAt',s.created_at,
    'tollCoverage','UNAVAILABLE','tolls','[]'::jsonb)
  into result from public.route_simulations s where s.id=coalesce(bound.plan_id,legacy_id) and s.truck_id=p_truck
    and (s.started_trip_id is null or s.started_trip_id=p_trip) and length(s.encoded_polyline) between 4 and 42000
    and s.route_distance_km between 0.001 and 25000 and s.route_duration_seconds between 1 and 1209600;
  return result;
end $$;

create function truckbox_trip_v1.audit_route_revision_v2()
returns trigger language plpgsql set search_path to '' as $$
declare
  a truckbox_trip_v1.route_attempts%rowtype; gps record; old_doc jsonb; new_doc jsonb; reason text;
  prev_m float8; next_m float8; prev_f float8; next_f float8; balance float8; st record;
begin
  if (new.plan_id,new.provider) is not distinct from (old.plan_id,old.provider) then return null; end if;
  update truckbox_trip_v1.route_deviations set ended_at=new.attached_at
    where truck_id=old.truck_id and trip_id=old.trip_id and route_id=old.plan_id
      and route_attached_at=old.attached_at and ended_at is null;
  if new.reroute_attempt_id is not null then
    select * into strict a from truckbox_trip_v1.route_attempts where id=new.reroute_attempt_id
      and truck_id=new.truck_id and trip_id=new.trip_id and route_id=old.plan_id and route_attached_at=old.attached_at;
    select a.latitude as lat,a.longitude as lon,a.gps_at as ts,a.accuracy_m into gps;
    prev_m:=a.previous_remaining_m; reason:='DEVIATION';
  else
    select l.lat,l.lon,l.ts,l.accuracy_m into gps from public.gps_latest l
    join public.devices d on d.id=l.device_id and d.truck_id=l.truck_id and d.active
    where l.truck_id=new.truck_id and l.ts between new.attached_at-interval '90 seconds' and new.attached_at
      and l.source in ('ANDROID_MULTIMEDIA','ANDROID_PHONE') and l.accuracy_m between 0 and 75
    order by l.ts desc limit 1;
    select last_remaining_m into prev_m from truckbox_trip_v1.route_monitor_state
    where truck_id=old.truck_id and trip_id=old.trip_id and route_id=old.plan_id and route_attached_at=old.attached_at;
    reason:='MANUAL';
  end if;
  select p.route||jsonb_build_object('id',p.id,'tripId',p.trip_id,'revision',old.route_revision) into old_doc
  from truckbox_trip_v1.plans p where p.id=old.plan_id and p.truck_id=old.truck_id and p.trip_id=old.trip_id;
  new_doc:=public.truckbox_trip_route_v1(new.truck_id,new.trip_id,false);
  begin
    if old_doc is not null and prev_m is null and gps.ts is not null then
      select * into st from truckbox_trip_v1.project_route_v2(old_doc->>'polyline',gps.lat,gps.lon,(old_doc->>'distanceM')::float8);
      if st.error_m<=150 and not st.ambiguous then prev_m:=(old_doc->>'distanceM')::float8-st.position_m; end if;
    end if;
    if new_doc is not null and gps.ts is not null then
      select * into st from truckbox_trip_v1.project_route_v2(new_doc->>'polyline',gps.lat,gps.lon,(new_doc->>'distanceM')::float8);
      if reason='DEVIATION' then next_m:=(new_doc->>'distanceM')::float8;
      elsif st.error_m<=150 and not st.ambiguous then next_m:=(new_doc->>'distanceM')::float8-st.position_m; end if;
    end if;
    select fuel_remaining_l into balance from public.truckbox_fuel_range_metrics(new.truck_id);
    if prev_m is not null then
      prev_f:=(truckbox_trip_v1.terrain_forecast_v1(old.truck_id,old.trip_id,old_doc||
        jsonb_build_object('remainingM',prev_m),balance)#>>'{horizons,destination,liters}')::float8;
    end if;
    if next_m is not null and new_doc->>'provider'='HERE' then
      next_f:=(truckbox_trip_v1.terrain_forecast_v1(new.truck_id,new.trip_id,new_doc||
        jsonb_build_object('remainingM',next_m),balance)#>>'{horizons,destination,liters}')::float8;
    end if;
  exception when others then
    raise warning 'route forecast audit unavailable for trip %: %',new.trip_id,sqlstate;
  end;
  insert into truckbox_trip_v1.route_revisions(truck_id,trip_id,previous_route_id,previous_attached_at,new_route_id,revision,
    revised_at,gps_at,latitude,longitude,accuracy_m,reason,previous_remaining_m,new_remaining_m,
    previous_forecast_l,new_forecast_l,here_result)
  values(new.truck_id,new.trip_id,old.plan_id,old.attached_at,new.plan_id,new.route_revision,
    new.attached_at,gps.ts,gps.lat,gps.lon,gps.accuracy_m,reason,prev_m,next_m,prev_f,next_f,
    case when reason='DEVIATION' then 'HERE_OK' when new.provider='HERE' then 'LINKED_HERE' else 'LEGACY_LINKED' end);
  return null;
end $$;
create trigger audit_route_revision_v2 after update on truckbox_trip_v1.bindings
for each row execute function truckbox_trip_v1.audit_route_revision_v2();

create function truckbox_trip_v1.encode_polyline_delta_v2(p_delta bigint)
returns text language plpgsql immutable strict set search_path to '' as $$
declare n bigint:=case when p_delta<0 then -2*p_delta-1 else 2*p_delta end; result text:='';
begin
  while n>=32 loop result:=result||chr(95+(n&31)::int); n:=n>>5; end loop;
  return result||chr(63+n::int);
end $$;

-- Keep the truck's measured track on the map after the plan starts at a
-- new origin. Separate runs across GPS gaps instead of drawing a connector.
create function truckbox_trip_v1.driven_polylines_v2(p_truck uuid,p_trip uuid,p_end timestamptz)
returns jsonb language sql stable set search_path to '' as $$
with samples as (
  select g.ts,g.id,round(g.lat*100000)::bigint y,round(g.lon*100000)::bigint x,
    lag(g.ts) over (order by g.ts,g.id) previous,
    make_interval(secs=>greatest(15,ceil(extract(epoch from p_end-t.started_at)/2500))) stride
  from public.trips t join public.gps_samples g on g.truck_id=t.truck_id and g.ts between t.started_at and p_end
  join public.devices d on d.id=g.device_id and d.truck_id=t.truck_id
  where t.id=p_trip and t.truck_id=p_truck and g.source in ('ANDROID_MULTIMEDIA','ANDROID_PHONE')
    and g.accuracy_m between 0 and 50 and g.lat between -85 and 85 and g.lon between -180 and 180
    and (g.lat<>0 or g.lon<>0)
), runs as (
  select *,sum(case when ts-previous>interval '45 seconds' then 1 else 0 end) over (order by ts,id) run
  from samples
), reduced as (
  select distinct on(run,date_bin(stride,ts,'2024-01-01'::timestamptz)) run,ts,id,y,x
  from runs order by run,date_bin(stride,ts,'2024-01-01'::timestamptz),ts desc,id desc
), deltas as (
  select *,y-lag(y,1,0::bigint) over w dy,x-lag(x,1,0::bigint) over w dx
  from reduced window w as(partition by run order by ts,id)
), encoded as (
  select run,string_agg(truckbox_trip_v1.encode_polyline_delta_v2(dy)||truckbox_trip_v1.encode_polyline_delta_v2(dx),
    '' order by ts,id) as line from deltas group by run having count(*)>=2
), bounded as (
  select *,sum(length(line)) over (order by run desc) bytes,row_number() over (order by run desc) n
  from encoded
)
select coalesce(jsonb_agg(line order by run) filter (where n<=32 and bytes<=42000),'[]'::jsonb) from bounded
$$;

create function public.truckbox_route_finish_v2(p_attempt uuid,p_route jsonb,p_result text,p_retention_hours integer,p_retry_after integer default 0)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  a truckbox_trip_v1.route_attempts%rowtype; st truckbox_trip_v1.route_monitor_state%rowtype;
  b truckbox_trip_v1.bindings%rowtype; cooldown integer; max_retry integer; next_plan uuid;
  v_now timestamptz := clock_timestamp(); status text := left(p_result,80);
begin
  select * into a from truckbox_trip_v1.route_attempts where id=p_attempt;
  if not found then return jsonb_build_object('result','UNKNOWN_ATTEMPT'); end if;
  select binding.* into b from truckbox_trip_v1.bindings binding
    join public.operation_state o on o.truck_id=binding.truck_id and o.active_trip_id=binding.trip_id and o.mode='LOADED_TRIP'
    join public.trips t on t.id=binding.trip_id and t.truck_id=binding.truck_id and t.status='ACTIVE'
    where binding.trip_id=a.trip_id and binding.truck_id=a.truck_id for update of binding;
  select * into st from truckbox_trip_v1.route_monitor_state where truck_id=a.truck_id for update;
  select * into a from truckbox_trip_v1.route_attempts where id=p_attempt for update;
  if a.result is not null then return jsonb_build_object('result',a.result,'routeId',a.new_route_id); end if;
  select cooldown_seconds into cooldown from truckbox_trip_v1.route_monitor_settings
    where truck_id=a.truck_id and monitor_enabled and automatic_enabled;
  if cooldown is null or b.plan_id is distinct from a.route_id or b.attached_at is distinct from a.route_attached_at
    or st.attempt_id is distinct from p_attempt or st.deviation_id is distinct from a.deviation_id
    or st.attempt_until<=v_now then status:='SUPERSEDED';
  elsif status='HERE_OK' then
    if jsonb_typeof(p_route) is distinct from 'object' or p_route->>'provider' is distinct from 'HERE'
      or p_route->>'profile' is distinct from 'TRUCK' or p_route->>'elevationSource' is distinct from 'HERE_ROUTING_V8'
      or length(p_route->>'polyline') not between 4 and 42000 or length(p_route::text)>114000
      or p_retention_hours is null or p_retention_hours not between 1 and 720 then
      status:='INVALID_PROVIDER_ROUTE';
    else
      insert into truckbox_trip_v1.plans(truck_id,trip_id,client_id,valid_until,route)
      values(a.truck_id,a.trip_id,p_attempt,v_now+make_interval(hours=>p_retention_hours),
        p_route||jsonb_build_object('drivenPolylines',truckbox_trip_v1.driven_polylines_v2(a.truck_id,a.trip_id,a.gps_at)))
      returning id into next_plan;
      update truckbox_trip_v1.bindings set plan_id=next_plan,reroute_attempt_id=p_attempt
      where trip_id=a.trip_id and truck_id=a.truck_id;
    end if;
  end if;
  update truckbox_trip_v1.route_attempts set finished_at=v_now,result=coalesce(status,'WORKER_ERROR'),new_route_id=next_plan where id=p_attempt;
  if st.attempt_id=p_attempt then
    select max_retry_seconds into max_retry from truckbox_trip_v1.route_runtime;
    update truckbox_trip_v1.route_monitor_state set
      attempt_id=null,attempt_until=null,
      failures=case when next_plan is not null or status='SUPERSEDED' then 0 else least(12,st.failures+1) end,
      retry_at=case when next_plan is null and status is distinct from 'SUPERSEDED' then
        v_now+make_interval(secs=>greatest(cooldown,least(max_retry,cooldown*(2^least(7,st.failures))::int),
          least(86400,coalesce(p_retry_after,0)))) end
    where truck_id=a.truck_id;
  end if;
  return jsonb_build_object('result',status,'routeId',next_plan);
end $$;

create function truckbox_trip_v1.dispatch_route_monitor_v2()
returns void language plpgsql set search_path to '' as $$
declare ready integer; url text; token text;
begin
  ready:=truckbox_trip_v1.route_monitor_tick_v2();
  if ready=0 then return; end if;
  select worker_url into url from truckbox_trip_v1.route_runtime where singleton;
  if url is null then return; end if;
  select decrypted_secret into token from vault.decrypted_secrets where name='truckbox_route_worker_v2';
  if token is null then return; end if;
  perform net.http_post(url:=url,headers:=jsonb_build_object('Content-Type','application/json','X-Truckbox-Route-Worker',token),
    body:='{}'::jsonb,timeout_milliseconds:=60000);
end $$;

revoke all on function public.truckbox_route_manual_reserve_v2(text,text,jsonb),
  public.truckbox_route_manual_finish_v2(uuid,uuid,uuid),public.truckbox_here_reserve_v2(uuid,text,boolean,uuid),
  public.truckbox_here_finish_v2(bigint,integer,text),public.truckbox_route_claim_v2(text),
  public.truckbox_route_remaining_waypoints_v2(uuid,jsonb),public.truckbox_route_finish_v2(uuid,jsonb,text,integer,integer)
  from public,anon,authenticated;
grant execute on function public.truckbox_route_manual_reserve_v2(text,text,jsonb),
  public.truckbox_route_manual_finish_v2(uuid,uuid,uuid),public.truckbox_here_reserve_v2(uuid,text,boolean,uuid),
  public.truckbox_here_finish_v2(bigint,integer,text),public.truckbox_route_claim_v2(text),
  public.truckbox_route_remaining_waypoints_v2(uuid,jsonb),public.truckbox_route_finish_v2(uuid,jsonb,text,integer,integer)
  to service_role;
revoke all on function truckbox_trip_v1.audit_route_revision_v2(),truckbox_trip_v1.dispatch_route_monitor_v2(),
  truckbox_trip_v1.encode_polyline_delta_v2(bigint),truckbox_trip_v1.driven_polylines_v2(uuid,uuid,timestamptz)
  from public,anon,authenticated;
