import {sha256,uuid} from './security.ts';
import {HereTruckRouter,profile,RouteError} from './truck-route.ts';
import type {RouteOperations} from './route-operations.ts';

type Json = Record<string,unknown>;
type DriverRpc=(uid: string,hash: string,action: string,payload: Json)=>Promise<Json>;
const bodyObject=(v: unknown): Json|null=> v && typeof v==='object' && !Array.isArray(v)?v as Json:null;
const validStamp=(v: unknown): v is string=>typeof v==='string'&&
  /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d{1,3})?Z$/.test(v)&&Number.isFinite(Date.parse(v));
const json=(status: number,body: Json)=>new Response(JSON.stringify(body),{
  status,headers:{'content-type':'application/json','cache-control':'no-store'}});

export function supabaseDriverRpc(base: string,serviceKey: string,fetcher: typeof fetch=fetch): DriverRpc {
  return async(uid,hash,action,payload)=>{
    const r=await fetcher(base+'/rest/v1/rpc/truckbox_driver_trip_v1',{method:'POST',redirect:'error',
      headers:{apikey:serviceKey,authorization:'Bearer '+serviceKey,'content-type':'application/json'},
      body:JSON.stringify({p_uid:uid,p_hash:hash,p_action:action,p_payload:payload}),signal:AbortSignal.timeout(12000)});
    if(r.ok)return await r.json();
    const body=bodyObject(await r.json());
    const tag=typeof body?.message==='string'?body.message:'';
    const known: Record<string,number>={
      driver_unauthorized:401,driver_trip_changed:409,driver_plan_unavailable:409,driver_stop_has_motion:409,
      driver_stop_conflict:409,driver_invalid_stop:400,driver_route_limit:429,driver_payment_conflict:409,driver_invalid_route:400,
    };
    if(Object.hasOwn(known,tag))throw new RouteError(tag,known[tag]);
    throw new RouteError('trip_service_unavailable',503);
  };
}

async function readBody(req: Request): Promise<Json> {
  const reader=req.body?.getReader();
  if(!reader)throw new RouteError('invalid_request',400);
  const decoder=new TextDecoder();
  let bytes=0,raw='';
  try {
    while(true){
      const {value,done}=await reader.read();
      if(done)break;
      bytes+=value.length;
      if(bytes>4096){await reader.cancel();throw new RouteError('invalid_request',413);}
      raw+=decoder.decode(value,{stream:true});
    }
    const json=bodyObject(JSON.parse(raw+decoder.decode()));
    if(json)return json;
  } catch(e) {if(e instanceof RouteError)throw e;}
  finally {reader.releaseLock();}
  throw new RouteError('invalid_request',400);
}

export function createDriverTripApp(rpc: DriverRpc,router: HereTruckRouter,retentionHours: number,
  now: ()=>Date=()=>new Date(),routeOps?: RouteOperations) {
  const retentionConfigured=Number.isFinite(retentionHours)&&retentionHours>=1&&retentionHours<=720;
  return async(req: Request): Promise<Response>=>{
    try {
      const path = new URL(req.url).pathname;
      if (path.endsWith('/internal/reroute') && routeOps) return routeOps.reroute(req,router,retentionHours);
      if(req.method==='GET'&&path.endsWith('/health')) {
        const ready=router.configured&&retentionConfigured;
        return json(ready?200:503,{ready,hereCredentialConfigured:router.configured,retentionConfigured});
      }
      if(req.method!=='POST')return json(405,{error:'method_not_allowed'});
      const body=await readBody(req);
      const {device_uid:uid,token,action}=body,payload=bodyObject(body.payload);
      if(typeof uid!=='string'||!/^[-A-Za-z0-9_]{1,128}$/.test(uid)||typeof token!=='string'||
        token.length<12||token.length>512||!payload||typeof action!=='string')
        return json(401,{error:'driver_unauthorized'});
      const hash=await sha256(new TextEncoder().encode(token));
      if(action==='journey')return json(200,await rpc(uid,hash,action,{}));
      if(action==='mark_stop'){
        const {clientId,startAt,endAt,kind}=payload;
        if(!uuid(clientId)||!validStamp(startAt)||!validStamp(endAt)||
          !['REST_CONFIRMED','WAITING','OTHER_STOP'].includes(String(kind)))throw new RouteError('driver_invalid_stop',400);
        return json(200,await rpc(uid,hash,action,{clientId,startAt,endAt,kind}));
      }
      const {tripClientUid}=payload;
      if(typeof tripClientUid!=='string'||!/^[-A-Za-z0-9_]{1,128}$/.test(tripClientUid))
        throw new RouteError('invalid_trip_reference',400);
      if(action==='plans')return json(200,{...await rpc(uid,hash,action,{tripClientUid}),capabilities:{version:1,waypoints:true}});
      if(action==='attach'){
        const {id,provider}=payload;
        if(!uuid(id)||(provider!=='GOOGLE'&&provider!=='HERE'))throw new RouteError('invalid_route_reference',400);
        return json(200,await rpc(uid,hash,action,{tripClientUid,id,provider}));
      }
      if(action==='mark_payment'){
        const {id,key,cents,proof}=payload;
        if(!uuid(id)||typeof key!=='string'||!/^here-[1-9][0-9]{0,2}$/.test(key)||typeof cents!=='number'||
          !Number.isSafeInteger(cents)||cents<0||cents>1000000||typeof proof!=='string'||
          !proof.trim()||proof.length>120)throw new RouteError('invalid_payment',400);
        return json(200,await rpc(uid,hash,action,{tripClientUid,id,key,cents,proof:proof.trim()}));
      }
      if(action==='plan_truck'){
        const {clientId,origin,destination,useGps}=payload;
        const alternatives=payload.alternatives??1, waypoints=payload.waypoints??[], tollPayer=payload.tollPayer??'UNKNOWN';
        if(typeof alternatives!=='number'||!Number.isInteger(alternatives)||alternatives<0||alternatives>3||!Array.isArray(waypoints)||waypoints.length>5||waypoints.some(x=>typeof x!=='string'||!x.trim()||x.length>160)||!['CARRIER','DRIVER','UNKNOWN'].includes(String(tollPayer)))throw new RouteError('invalid_route_request',400);
        if(!uuid(clientId)||typeof useGps!=='boolean'||[origin,destination].some(x=>x!==undefined&&
          (typeof x!=='string'||x.length>160)))throw new RouteError('invalid_route_request',400);
        const truck=profile(payload.profile);
        if(!router.configured||!retentionConfigured)
          throw new RouteError('truck_routing_not_configured',503);
        const requestHash=await sha256(new TextEncoder().encode(JSON.stringify({tripClientUid,origin:origin??null,destination:destination??null,useGps,truck,alternatives,waypoints,tollPayer})));
        const common={tripClientUid,clientId,requestHash};
        const existing=await rpc(uid,hash,'get_route_batch',common);
        if(existing.found===true)return json(200,existing);
        const context=routeOps ? await routeOps.reserveManual(uid,hash,common) : await rpc(uid,hash,'reserve_route',{tripClientUid});
        if (context.found===true) return json(200,context);
        const [truckId,leaseId,kind]=[context.truckId,context.leaseId,context.kind];
        const leased=uuid(truckId)&&uuid(leaseId)&&(kind==='INITIAL_ROUTE'||kind==='MANUAL_REROUTE');
        if (routeOps&&!leased) throw new RouteError('route_service_unavailable',503);
        try {
          const accounting=routeOps&&leased ? routeOps.accounting(truckId,kind) : undefined;
          const routes=await router.plan(context,{origin,destination,useGps,alternatives,waypoints},truck,accounting);
          return json(200,await rpc(uid,hash,'save_routes',{...common,routes,appliedWaypoints:waypoints,
            validUntil:new Date(now().getTime()+retentionHours*3600000).toISOString()}));
        } finally {
          if (routeOps&&leased) await routeOps.finishManual(truckId,clientId,leaseId).catch(() => {});
        }
      }
      return json(404,{error:'unknown_action'});
    } catch(e) {
      return e instanceof RouteError?json(e.status,{error:e.code}):json(503,{error:'trip_service_unavailable'});
    }
  };
}
