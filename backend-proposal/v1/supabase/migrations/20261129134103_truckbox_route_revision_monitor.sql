set local lock_timeout = '3s';
alter table truckbox_trip_v1.bindings
  add column route_revision integer not null default 1 check (route_revision > 0);

create table truckbox_trip_v1.route_monitor_settings (
  truck_id uuid primary key references public.trucks(id) on delete cascade,
  monitor_enabled boolean not null default true,
  automatic_enabled boolean not null default false,
  check_seconds integer not null default 10 check (check_seconds between 5 and 120 and check_seconds % 5 = 0),
  minimum_off_route_m integer not null default 500 check (minimum_off_route_m between 100 and 5000),
  confirmation_seconds integer not null default 60 check (confirmation_seconds between 10 and 600),
  minimum_speed_kmh integer not null default 20 check (minimum_speed_kmh between 5 and 100),
  maximum_accuracy_m integer not null default 50 check (maximum_accuracy_m between 5 and 100),
  sample_max_age_seconds integer not null default 30 check (sample_max_age_seconds between 10 and 180),
  sample_gap_seconds integer not null default 25 check (sample_gap_seconds between 10 and 300),
  cooldown_seconds integer not null default 300 check (cooldown_seconds between 60 and 7200),
  vehicle_profile jsonb check (vehicle_profile is null or jsonb_typeof(vehicle_profile) = 'object'),
  here_daily_limit integer not null default 80 check (here_daily_limit between 1 and 100000),
  here_monthly_limit integer not null default 500 check (here_monthly_limit between 1 and 1000000),
  check (sample_gap_seconds >= check_seconds and sample_max_age_seconds >= check_seconds)
);

create table truckbox_trip_v1.route_deviations (
  id uuid primary key default gen_random_uuid(),
  truck_id uuid not null,
  trip_id uuid not null,
  route_id uuid not null,
  route_attached_at timestamptz not null,
  route_revision integer not null,
  started_at timestamptz not null,
  confirmed_at timestamptz not null,
  ended_at timestamptz,
  check (started_at <= confirmed_at and (ended_at is null or ended_at >= started_at)),
  unique (truck_id, trip_id, route_attached_at, started_at)
);
create index route_deviations_binding_idx
  on truckbox_trip_v1.route_deviations (truck_id, trip_id, route_attached_at, started_at);

create table truckbox_trip_v1.route_monitor_state (
  truck_id uuid primary key references public.trucks(id) on delete cascade,
  trip_id uuid not null,
  route_id uuid not null,
  route_attached_at timestamptz not null,
  checked_at timestamptz,
  sample_at timestamptz,
  sample_id bigint,
  distinct_at timestamptz,
  latitude double precision,
  longitude double precision,
  accuracy_m double precision,
  heading_deg double precision,
  off_route_m double precision,
  outside_since timestamptz,
  distinct_outside integer not null default 0,
  last_on_at timestamptz,
  last_remaining_m double precision,
  deviation_id uuid references truckbox_trip_v1.route_deviations(id),
  last_attempt_at timestamptz,
  attempt_id uuid,
  attempt_until timestamptz,
  retry_at timestamptz,
  failures integer not null default 0
);
create index route_monitor_state_deviation_idx on truckbox_trip_v1.route_monitor_state(deviation_id);

create table truckbox_trip_v1.route_revisions (
  id uuid primary key default gen_random_uuid(),
  truck_id uuid not null,
  trip_id uuid not null,
  previous_route_id uuid not null,
  previous_attached_at timestamptz not null,
  new_route_id uuid not null,
  revision integer not null check (revision > 1),
  revised_at timestamptz not null,
  gps_at timestamptz,
  latitude double precision,
  longitude double precision,
  accuracy_m double precision,
  reason text not null check (reason in ('DEVIATION', 'MANUAL')),
  previous_remaining_m double precision,
  new_remaining_m double precision,
  previous_forecast_l double precision,
  new_forecast_l double precision,
  distance_change_m double precision generated always as (new_remaining_m - previous_remaining_m) stored,
  forecast_change_l double precision generated always as (new_forecast_l - previous_forecast_l) stored,
  here_result text not null,
  unique (truck_id, trip_id, revision)
);
create index route_revisions_previous_binding_idx
  on truckbox_trip_v1.route_revisions (truck_id, trip_id, previous_attached_at);

alter table truckbox_trip_v1.route_monitor_settings enable row level security;
alter table truckbox_trip_v1.route_deviations enable row level security;
alter table truckbox_trip_v1.route_monitor_state enable row level security;
alter table truckbox_trip_v1.route_revisions enable row level security;

insert into truckbox_trip_v1.route_monitor_settings(truck_id)
select id from public.trucks on conflict do nothing;

create function truckbox_trip_v1.polyline_points_v2(p_encoded text)
returns table (seq int, lat float8, lon float8)
language plpgsql immutable strict set search_path to '' as $$
declare
  i int := 1; idx int := 0; n int := length(p_encoded);
  coord int; shift int; digit int; value bigint; delta bigint;
  y bigint := 0; x bigint := 0;
begin
  if n not between 4 and 42000 then return; end if;
  while i <= n loop
    for coord in 1..2 loop
      value := 0; shift := 0;
      loop
        if i > n or shift > 30 then raise exception 'invalid_route_geometry'; end if;
        digit := ascii(substr(p_encoded,i,1))-63;
        if digit not between 0 and 63 then raise exception 'invalid_route_geometry'; end if;
        i := i+1;
        value := value | ((digit & 31)::bigint << shift);
        exit when digit < 32;
        shift := shift+5;
      end loop;
      delta := (value >> 1) # -(value & 1);
      if coord = 1 then y := y+delta; else x := x+delta; end if;
    end loop;
    if y not between -9000000 and 9000000 or x not between -18000000 and 18000000 then
      raise exception 'invalid_route_geometry';
    end if;
    idx := idx+1;
    seq := idx; lat := y / 100000.0; lon := x / 100000.0;
    return next;
  end loop;
end $$;

create function truckbox_trip_v1.gps_distance_v2(a_lat float8, a_lon float8, b_lat float8, b_lon float8)
returns float8 language sql immutable strict set search_path to '' as $$
  select 12742000 * asin(sqrt(least(1,
    power(sin(radians(b_lat-a_lat)/2),2)+cos(radians(a_lat))*cos(radians(b_lat))*
    power(sin(radians(b_lon-a_lon)/2),2))))
$$;

-- Segment projection in a local tangent plane; normalize the along-route
-- coordinate to the HERE length used by the stored elevation profile.
create function truckbox_trip_v1.project_route_v2(p_encoded text, p_lat float8, p_lon float8, p_length float8)
returns table (error_m float8, position_m float8, geometry_m float8, ambiguous boolean)
language sql immutable strict set search_path to '' as $$
  with vertices as (
    select seq, lat, lon, lead(lat) over w as next_lat, lead(lon) over w as next_lon
    from truckbox_trip_v1.polyline_points_v2(p_encoded) window w as (order by seq)
  ), vectors as (
    select seq,
      111195.0*(next_lon-lon)*cos(radians((lat+next_lat)/2)) dx, 111195.0*(next_lat-lat) dy,
      111195.0*(p_lon-lon)*cos(radians((lat+next_lat)/2)) px, 111195.0*(p_lat-lat) py
    from vertices where next_lat is not null
  ), distances as (
    select *, sqrt(dx*dx+dy*dy) len,
      greatest(0,least(1,(px*dx+py*dy)/nullif(dx*dx+dy*dy,0))) fraction from vectors
  ), projected as materialized (
    select seq, sqrt(power(px-dx*fraction,2)+power(py-dy*fraction,2)) err,
      sum(len) over (order by seq)-len+fraction*len as at, sum(len) over () as total
    from distances where len > 0
  ), best as (
    select * from projected order by err,seq limit 1
  )
  select b.err,b.at*p_length/b.total,b.total,
    exists(select 1 from projected other where other.err<=b.err+10 and abs(other.at-b.at)>500)
  from best b where p_length>0
$$;

create function truckbox_trip_v1.guard_route_revision_v2()
returns trigger language plpgsql set search_path to '' as $$
begin
  if new.truck_id <> old.truck_id then raise exception 'route_truck_changed'; end if;
  if (new.plan_id,new.provider) is not distinct from (old.plan_id,old.provider) then
    new.attached_at := old.attached_at;
    new.route_revision := old.route_revision;
  else
    new.attached_at := clock_timestamp();
    new.route_revision := old.route_revision+1;
  end if;
  return new;
end $$;
create trigger guard_route_revision_v2 before update on truckbox_trip_v1.bindings
for each row execute function truckbox_trip_v1.guard_route_revision_v2();

create function truckbox_trip_v1.route_monitor_tick_v2(p_now timestamptz default clock_timestamp())
returns integer language plpgsql set search_path to '' as $$
declare
  cfg record; st truckbox_trip_v1.route_monitor_state%rowtype; g record; match record;
  resets boolean; off boolean; gap interval; step_m float8; ready integer := 0;
  tick_at timestamptz := date_bin('5 seconds',p_now,'2024-01-01T00:00:00Z'::timestamptz);
begin
  for cfg in
    select s.*,b.trip_id,b.plan_id,b.attached_at,b.route_revision,p.route
    from truckbox_trip_v1.route_monitor_settings s
    join public.operation_state o on o.truck_id=s.truck_id and o.mode='LOADED_TRIP'
    join public.trips t on t.id=o.active_trip_id and t.truck_id=s.truck_id and t.status='ACTIVE'
    join truckbox_trip_v1.bindings b on b.truck_id=s.truck_id and b.trip_id=t.id and b.provider='HERE'
    join truckbox_trip_v1.plans p on p.id=b.plan_id and p.truck_id=b.truck_id and p.trip_id=b.trip_id
    where s.monitor_enabled and p.valid_until>p_now and p.route ? 'polyline'
    order by s.truck_id for share of b skip locked
  loop
    begin
      select * into st from truckbox_trip_v1.route_monitor_state
        where truck_id=cfg.truck_id for update;
      if st.route_id=cfg.plan_id and st.route_attached_at=cfg.attached_at and
         st.checked_at>tick_at-make_interval(secs=>cfg.check_seconds) then continue; end if;
      if st.route_id is distinct from cfg.plan_id or st.route_attached_at is distinct from cfg.attached_at then
        insert into truckbox_trip_v1.route_monitor_state(truck_id,trip_id,route_id,route_attached_at)
        values(cfg.truck_id,cfg.trip_id,cfg.plan_id,cfg.attached_at)
        on conflict (truck_id) do update
          set trip_id=excluded.trip_id, route_id=excluded.route_id, route_attached_at=excluded.route_attached_at,
          checked_at=null,sample_at=null,sample_id=null,distinct_at=null,latitude=null,longitude=null,
          accuracy_m=null,heading_deg=null,off_route_m=null,outside_since=null,distinct_outside=0,
          last_on_at=null,last_remaining_m=null,deviation_id=null,attempt_id=null,attempt_until=null,retry_at=null,failures=0
        returning * into st;
      end if;
      gap := make_interval(secs=>cfg.sample_gap_seconds);
      select gps.* into g
      from public.gps_samples gps join public.devices d on d.id=gps.device_id and d.truck_id=gps.truck_id and d.active
      where gps.truck_id=cfg.truck_id and gps.source in ('ANDROID_MULTIMEDIA','ANDROID_PHONE')
        and gps.ts between greatest(cfg.attached_at,p_now-make_interval(secs=>cfg.sample_max_age_seconds)) and p_now
        and gps.created_at<=p_now and gps.created_at-gps.ts<=make_interval(secs=>cfg.sample_max_age_seconds)
      order by gps.ts desc,gps.id desc limit 1;

      st.checked_at := tick_at;
      if g.id is null or (st.distinct_at is not null and p_now-st.distinct_at>gap and
        (g.ts<=st.sample_at or (st.latitude,st.longitude) is not distinct from (g.lat,g.lon))) then
        st.outside_since := null; st.distinct_outside := 0;
      end if;
      if g.id is not null and (st.sample_at is null or g.ts>st.sample_at) then
        st.sample_at := g.ts; st.sample_id := g.id;
        if g.accuracy_m is null or g.accuracy_m not between 0 and cfg.maximum_accuracy_m
          or g.lat is null or g.lat not between -85 and 85 or g.lon is null or g.lon not between -180 and 180
          or (g.lat=0 and g.lon=0) then
          st.outside_since := null; st.distinct_outside := 0;
        elsif (st.latitude,st.longitude) is distinct from (g.lat,g.lon) then
          step_m := truckbox_trip_v1.gps_distance_v2(st.latitude,st.longitude,g.lat,g.lon);
          resets := st.distinct_at is null or g.ts-st.distinct_at>gap or
            step_m>extract(epoch from g.ts-st.distinct_at)*55 + st.accuracy_m + g.accuracy_m;
          st.distinct_at := g.ts; st.latitude := g.lat; st.longitude := g.lon; st.accuracy_m := g.accuracy_m;
          st.heading_deg := case when g.heading_deg>=0 and g.heading_deg<360 then g.heading_deg end;
          select * into match from truckbox_trip_v1.project_route_v2(
            cfg.route->>'polyline',g.lat,g.lon,(cfg.route->>'distanceM')::float8);
          st.off_route_m := match.error_m;
          off := coalesce(match.error_m-g.accuracy_m>cfg.minimum_off_route_m,false);
          if match.error_m<=least(150,greatest(45,g.accuracy_m*2)) and not match.ambiguous then
            st.last_on_at := g.ts;
            st.last_remaining_m := greatest(0,(cfg.route->>'distanceM')::float8-match.position_m);
            if st.deviation_id is not null then
              update truckbox_trip_v1.route_deviations set ended_at=g.ts
                where id=st.deviation_id and ended_at is null;
              st.deviation_id := null;
            end if;
          end if;
          if not off or g.speed_kmh is null or g.speed_kmh not between cfg.minimum_speed_kmh and 180
            or coalesce(step_m,10)<5 then
            st.outside_since := null; st.distinct_outside := 0;
          else
            if resets or st.outside_since is null then
              st.outside_since := g.ts; st.distinct_outside := 0;
            end if;
            st.distinct_outside := st.distinct_outside+1;
            if st.deviation_id is null and st.distinct_outside>=3 and
               g.ts-st.outside_since>=make_interval(secs=>cfg.confirmation_seconds) then
              insert into truckbox_trip_v1.route_deviations(
                truck_id,trip_id,route_id,route_attached_at,route_revision,started_at,confirmed_at
              ) values (cfg.truck_id,cfg.trip_id,cfg.plan_id,cfg.attached_at,cfg.route_revision,st.outside_since,g.ts)
              on conflict (truck_id,trip_id,route_attached_at,started_at) do update set confirmed_at=excluded.confirmed_at
              returning id into st.deviation_id;
            end if;
          end if;
        elsif g.speed_kmh is null or g.speed_kmh<cfg.minimum_speed_kmh then
          st.outside_since := null; st.distinct_outside := 0;
        end if;
      end if;
      update truckbox_trip_v1.route_monitor_state set
        checked_at=st.checked_at,sample_at=st.sample_at,sample_id=st.sample_id,distinct_at=st.distinct_at,
        latitude=st.latitude,longitude=st.longitude,accuracy_m=st.accuracy_m,heading_deg=st.heading_deg,
        off_route_m=st.off_route_m,outside_since=st.outside_since,distinct_outside=st.distinct_outside,
        last_on_at=st.last_on_at,last_remaining_m=st.last_remaining_m,deviation_id=st.deviation_id
      where truck_id=cfg.truck_id;
      if cfg.automatic_enabled and st.deviation_id is not null and st.distinct_outside>=3
        and st.distinct_at-st.outside_since>=make_interval(secs=>cfg.confirmation_seconds)
        and st.distinct_at>=p_now-make_interval(secs=>cfg.sample_max_age_seconds)
        and coalesce(st.attempt_until,'-infinity')<=p_now and coalesce(st.retry_at,'-infinity')<=p_now
        and coalesce(st.last_attempt_at,'-infinity')<=p_now-make_interval(secs=>cfg.cooldown_seconds) then
        ready := ready+1;
      end if;
    exception when others then
      raise warning 'route monitor failed for truck %: %',cfg.truck_id,sqlstate;
    end;
  end loop;
  return ready;
end $$;

revoke all on function truckbox_trip_v1.polyline_points_v2(text),
  truckbox_trip_v1.gps_distance_v2(float8,float8,float8,float8),
  truckbox_trip_v1.project_route_v2(text,float8,float8,float8),
  truckbox_trip_v1.guard_route_revision_v2(),
  truckbox_trip_v1.route_monitor_tick_v2(timestamptz) from public,anon,authenticated;
