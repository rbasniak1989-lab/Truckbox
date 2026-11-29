import {createDriverTripApp,supabaseDriverRpc} from '../../../cloud/driver-trip.ts';
import {HereTruckRouter} from '../../../cloud/truck-route.ts';
import {RouteOperations,routeRpc} from '../../../cloud/route-operations.ts';

const url=Deno.env.get('SUPABASE_URL');
const serviceRole=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
if(!url||!serviceRole)throw new Error('missing_server_configuration');

Deno.serve(createDriverTripApp(
  supabaseDriverRpc(url,serviceRole),
  new HereTruckRouter(Deno.env.get('HERE_ROUTING_API_KEY')??''),
  Number(Deno.env.get('HERE_ROUTE_RETENTION_HOURS')??0),
  undefined,
  new RouteOperations(routeRpc(url,serviceRole)),
));
