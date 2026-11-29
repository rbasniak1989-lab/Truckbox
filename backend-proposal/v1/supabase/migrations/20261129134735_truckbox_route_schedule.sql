do $$
begin
  if not exists(select 1 from vault.secrets where name='truckbox_route_worker_v2') then
    perform vault.create_secret(encode(extensions.gen_random_bytes(32),'hex'),
      'truckbox_route_worker_v2','Authentication for the TruckBox route monitor');
  end if;
end $$;

select cron.schedule('truckbox-route-monitor-v2','5 seconds',
  'select truckbox_trip_v1.dispatch_route_monitor_v2()');

select cron.schedule('truckbox-here-retention-v2','*/5 * * * *',
  'select public.truckbox_trip_expire_provider_data_v1()');
