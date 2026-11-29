export type Point = Readonly<{lat: number; lon: number; altitudeM?: number}>;
export type TruckProfile = Readonly<{
  heightCm: number; widthCm: number; lengthCm: number; grossKg: number; weightKg: number; axles: number;
}>;
type Json = Record<string,unknown>;
const object=(v: unknown): Json => v && typeof v==='object' && !Array.isArray(v)?v as Json:{};
const array=(v: unknown): unknown[] => Array.isArray(v)?v:[];
const label=(v: unknown): string|null => typeof v==='string'&&v.trim()?v.trim().slice(0,160):null;
const integer=(v: unknown,min: number,max: number): v is number=>typeof v==='number'&&Number.isInteger(v)&&v>=min&&v<=max;
const degrees=Math.PI/180;

export class RouteError extends Error {
  readonly code: string;
  readonly status: number;
  constructor(code: string,status=422) {super(code);this.code=code;this.status=status;}
}

export function profile(v: unknown): TruckProfile {
  const {heightCm,widthCm,lengthCm,grossKg,weightKg,axles}=object(v);
  if(!integer(heightCm,100,550)||!integer(widthCm,100,450)||!integer(lengthCm,250,3600)||
     !integer(grossKg,3000,120000)||!integer(weightKg,2000,grossKg)||!integer(axles,2,12))
    throw new RouteError('invalid_truck_profile',400);
  return {heightCm,widthCm,lengthCm,grossKg,weightKg,axles};
}

function point(lat: unknown,lon: unknown): Point|null {
  return typeof lat==='number'&&Number.isFinite(lat)&&Math.abs(lat)<=85&&
    typeof lon==='number'&&Number.isFinite(lon)&&Math.abs(lon)<=180?{lat,lon}:null;
}
function brazil(p: Point|null): p is Point {
  return p!==null&&p.lat>=-34.5&&p.lat<=6&&p.lon>=-74.1&&p.lon<=-28;
}

const flexAlphabet='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
export function decodeHereGeometry(encoded: unknown): Point[] {
  if(typeof encoded!=='string'||encoded.length<4||encoded.length>500000)throw new RouteError('invalid_route_geometry');
  let index=0;
  function unsigned(): number {
    let value=0;
    for(let exp=0;exp<=35;exp+=5) {
      const digit=flexAlphabet.indexOf(encodedString.charAt(index++));
      if(digit<0||index>encodedString.length)break;
      value+=(digit&31)*2**exp;
      if(digit<32)return value;
    }
    throw new RouteError('invalid_route_geometry');
  }
  const encodedString=encoded;
  if(unsigned()!==1)throw new RouteError('invalid_route_geometry');
  const header=unsigned();
  if(header>2047 || (header&15)>7)throw new RouteError('invalid_route_geometry');
  const precision=10**(header&15), third=(header>>4)&7, altitude=third!==0, zPrecision=10**((header>>7)&15);
  const signed=()=>{const n=unsigned();return n%2===0?n/2:-(n+1)/2;};
  const points: Point[]=[];
  let lat=0, lon=0, z=0;
  while(index<encoded.length) {
    lat+=signed();lon+=signed();
    if(altitude)z+=signed();
    const p=point(lat/precision,lon/precision);
    if(!p)throw new RouteError('invalid_route_geometry');
    points.push(third===3 && Number.isFinite(z/zPrecision) && z/zPrecision>=-500 && z/zPrecision<=9000 ? {...p,altitudeM:z/zPrecision}:p);
  }
  if(points.length<2)throw new RouteError('invalid_route_geometry');
  return points;
}

function wirePolyline(points: Point[]): string {
  let lat=0,lon=0,out='';
  function append(diff: number) {
    let n=diff<0?-diff*2-1:diff*2;
    while(n>=32){out+=String.fromCharCode(63+(n%32|32));n=Math.floor(n/32);}
    out+=String.fromCharCode(63+n);
  }
  for(const p of points){
    const y=Math.round(p.lat*1e5),x=Math.round(p.lon*1e5);
    append(y-lat);append(x-lon);lat=y;lon=x;
  }
  return out;
}

function xy(p: Point,origin: Point): [number,number] {
  return [(p.lon-origin.lon)*degrees*6371000*Math.cos(origin.lat*degrees),(p.lat-origin.lat)*degrees*6371000];
}
function metres(a: Point,b: Point): number {return Math.hypot(...xy(a,b));}
function projection(p: Point,a: Point,b: Point): {fraction: number; error: number} {
  const [x,y]=xy(p,a),[dx,dy]=xy(b,a);
  const length=dx*dx+dy*dy;
  const fraction=length>0?Math.min(1,Math.max(0,(x*dx+y*dy)/length)):0;
  return {fraction,error:Math.hypot(x-fraction*dx,y-fraction*dy)};
}
function simplify(points: Point[],tolerance: number): Point[] {
  const keep=new Uint8Array(points.length), todo: [number,number][]=[[0,points.length-1]];
  keep[0]=keep[points.length-1]=1;
  while(todo.length) {
    const [a,b]=todo.pop()!;
    let index=-1,best=tolerance;
    for(let i=a+1;i<b;i++) {
      const {error}=projection(points[i],points[a],points[b]);
      if(error>best){index=i;best=error;}
    }
    if(index>=0){keep[index]=1;todo.push([a,index],[index,b]);}
  }
  return points.filter((_,i)=>keep[i]===1);
}
function along(p: Point,points: Point[],routedMetres: number): number|null {
  let total=0,best=Infinity,at=0,ambiguous=false;
  for(let i=1;i<points.length;i++){
    const a=points[i-1],b=points[i],segment=metres(a,b),match=projection(p,a,b);
    const found=total+segment*match.fraction;
    if(match.error<best-10){at=found;best=match.error;ambiguous=false;}
    else if(match.error<=best+10 && Math.abs(found-at)>500)ambiguous=true;
    total+=segment;
  }
  return total>0&&best<=150&&!ambiguous?Math.round(at*routedMetres/total):null;
}
const fareCents=(v: unknown): number|null=>{
  const {type,value,currency}=object(v);
  return (type==='value'||type===undefined)&&currency==='BRL'&&typeof value==='number'&&
    Number.isFinite(value)&&value>=0&&value<=10000?Math.round(value*100):null;
};
type Toll = {key: string; name: string; atM: number|null; lat: number|null; lon: number|null;
  lowCents: number|null; highCents: number|null; kind: 'TOLL'|'FREE_FLOW'};

export function normalizeHereRoute(raw: unknown,truck: TruckProfile,origin: string,destination: string) {
  const variants=array(object(raw).routes).map(object);
  function notices(entry: Json) {return array(entry.notices).map(object);}
  const chosen=variants.find(route=>{
    const sections=array(route.sections).map(object);
    return sections.length>0&&[...notices(route),...sections.flatMap(notices)].every(n=>n.severity!=='critical');
  });
  if(!chosen)throw new RouteError(variants.length?'truck_route_restriction':'route_not_found');
  const sections=array(chosen.sections).map(object);
  if(sections.length>32)throw new RouteError('invalid_route_geometry');
  const points: Point[]=[],tolls: Toll[]=[],fareIds=new Set<string>();
  const warnings=[...new Set([...notices(chosen),...sections.flatMap(notices)].map(x=>label(x.title)??label(x.code)).filter(x=>x!==null))].slice(0,6);
  let distanceM=0,durationSec=0,allSectionsReported=true;
  const terrainPoints: {distanceM:number;altitudeM:number}[]=[];
  let terrainComplete=true;
  for(const section of sections) {
    const shape=decodeHereGeometry(section.polyline);
    if(points.length&&metres(points.at(-1)!,shape[0])>75)throw new RouteError('disconnected_route_geometry');
    for(const p of shape)if(!points.length||metres(p,points.at(-1)!)>0.25)points.push(p);
    if(points.length>80000)throw new RouteError('invalid_route_geometry');
    const summary=object(section.summary),length=summary.length,time=summary.duration;
    if(!integer(length,0,25000000)||!integer(time,0,1209600))throw new RouteError('invalid_route_summary');
    if(!Array.isArray(section.tolls))allSectionsReported=false;
    if(shape.some(p=>p.altitudeM===undefined)) terrainComplete=false;
    if(terrainComplete){
      const cumulative=[0];
      for(let i=1;i<shape.length;i++)cumulative.push(cumulative[i-1]+metres(shape[i-1],shape[i]));
      const total=cumulative.at(-1)!;
      if(total<=0&&length>0)terrainComplete=false;
      else if(total>0){for(let i=0;i<shape.length;i++){
        const at=distanceM+cumulative[i]/total*length;
        if(!terrainPoints.length||at>terrainPoints.at(-1)!.distanceM)terrainPoints.push({distanceM:at,altitudeM:shape[i].altitudeM!});
      }}
    }
    for(const entry of array(section.tolls).map(object)) {
      if(tolls.length>=100)throw new RouteError('too_many_tolls');
      const fares=array(entry.fares).map(object);
      const ids=fares.map(f=>label(f.id)).filter(id=>id!==null);
      if(ids.length>0&&ids.every(id=>fareIds.has(id)))continue;
      ids.forEach(id=>fareIds.add(id));
      const places=array(entry.tollCollectionLocations).map(object).map(place=>{
        const loc=object(place.location),p=point(loc.lat,loc.lng);
        const at=p?along(p,shape,length):null;
        return {name:label(place.name),p,at};
      }).filter(x=>x.p!==null&&x.at!==null).sort((a,b)=>a.at!-b.at!);
      // Pórticos de entrada/saída podem representar uma única cobrança.
      const last=places.at(-1);
      const payable=fares.map(f=>fareCents(f.price)).filter(c=>c!==null);
      const complete=entry.countryCode==='BRA'&&payable.length>0&&payable.length===fares.length;
      tolls.push({key:'here-'+(tolls.length+1),name:last?.name??label(entry.tollSystem)??'Pedágio da rota',
        atM:last?distanceM+last.at!:null,lat:last?.p?.lat??null,lon:last?.p?.lon??null,
        lowCents:complete?Math.min(...payable):null,highCents:complete?Math.max(...payable):null,
        kind:array(entry.tollCollectionLocations).some(location=>object(location).type==='freeFlow')?'FREE_FLOW':'TOLL'});
    }
    distanceM+=length;durationSec+=time;
  }
  if(points.length<2||!integer(distanceM,1,25000000)||!integer(durationSec,1,1209600))throw new RouteError('invalid_route_summary');
  const polyline=wirePolyline(simplify(points,10));
  if(polyline.length>42000)throw new RouteError('route_geometry_too_large');
  tolls.sort((a,b)=>(a.atM??Infinity)-(b.atM??Infinity));
  const coverage=allSectionsReported&&tolls.every(t=>t.lowCents!==null&&t.atM!==null)?'ESTIMATED':
    tolls.length?'PARTIAL':'UNAVAILABLE';
  const base={provider:'HERE',profile:'TRUCK',origin,destination,distanceM,durationSec,polyline,
    tollCoverage:coverage,tolls,warnings,axles:truck.axles,revision:1,truckWeightKg:truck.weightKg};
  if(!terrainComplete||terrainPoints.length<2||terrainPoints[0].distanceM!==0||Math.abs(terrainPoints.at(-1)!.distanceM-distanceM)>1)return base;
  const step=Math.max(1000,Math.ceil(distanceM/1198));
  let cursor=1;
  const elevation: {distanceM:number;altitudeM:number}[]=[];
  for(let at=0;;at=Math.min(distanceM,at+step)){
    while(cursor<terrainPoints.length-1&&terrainPoints[cursor].distanceM<at)cursor++;
    const a=terrainPoints[cursor-1],b=terrainPoints[cursor];
    const fraction=Math.max(0,Math.min(1,(at-a.distanceM)/(b.distanceM-a.distanceM)));
    elevation.push({distanceM:at,altitudeM:Math.round((a.altitudeM+(b.altitudeM-a.altitudeM)*fraction)*10)/10});
    if(at===distanceM)break;
  }
  let ascentM=0,descentM=0;
  for(let i=1;i<elevation.length;i++){
    const change=elevation[i].altitudeM-elevation[i-1].altitudeM;
    ascentM+=Math.max(0,change);descentM+=Math.max(0,-change);
  }
  const enriched={...base,elevation,ascentM:Math.round(ascentM*10)/10,descentM:Math.round(descentM*10)/10,elevationSource:'HERE_ROUTING_V8'};
  return new TextEncoder().encode(JSON.stringify(enriched)).length<=95000?enriched:base;
}

export class HereTruckRouter {
  private readonly key: string;
  private readonly fetcher: typeof fetch;
  constructor(key: string,fetcher: typeof fetch=fetch) {this.key=key;this.fetcher=fetcher;}
  get configured(): boolean {return this.key.length>0;}
  private async json(host: string,path: string,params: Record<string,string>,via: Point[]=[]): Promise<Json> {
    const url=new URL('https://'+host+path);
    url.search=new URLSearchParams({...params,apiKey:this.key}).toString();
    for(const waypoint of via)url.searchParams.append('via',waypoint.lat+','+waypoint.lon);
    const result=await this.fetcher(url,{redirect:'error',signal:AbortSignal.timeout(9000)});
    if(!result.ok)throw new RouteError('route_provider_unavailable',503);
    const data=await result.text();
    if(data.length>6_000_000)throw new RouteError('invalid_provider_response',502);
    return object(JSON.parse(data));
  }
  private async geocode(query: string): Promise<Point> {
    const match=/^(-?\d{1,2}(?:\.\d{1,8})?),\s*(-?\d{1,3}(?:\.\d{1,8})?)$/.exec(query);
    if(match) {
      const p=point(Number(match[1]),Number(match[2]));
      if(brazil(p))return p;
      throw new RouteError('route_address_not_found');
    }
    const data=await this.json('geocode.search.hereapi.com','/v1/geocode',{q:query,in:'countryCode:BRA',limit:'1'});
    const item=object(array(data.items)[0]),loc=object(item.position);
    const p=point(loc.lat,loc.lng);
    if(!brazil(p)||!['houseNumber','place','street','locality'].includes(String(item.resultType)))
      throw new RouteError('route_address_not_found');
    return p;
  }
  async plan(context: Json,request: Json,truck: TruckProfile) {
    if(!this.key)throw new RouteError('truck_routing_not_configured',503);
    const origin=request.useGps===true?'Posição do caminhão':label(request.origin)??label(context.origin);
    const destination=label(request.destination)??label(context.destination);
    if(!origin||!destination)throw new RouteError('missing_route_address',400);
    const gps=object(context.gps),fix=point(gps.lat,gps.lon);
    if(request.useGps===true&&!brazil(fix))throw new RouteError('fresh_gps_required');
    const viaLabels=array(request.waypoints).map(x=>String(x));
    const [from,to,...via]=await Promise.all([request.useGps===true?fix!:this.geocode(origin),this.geocode(destination),...viaLabels.map(x=>this.geocode(x))]);
    const alternatives=integer(request.alternatives,0,3)?request.alternatives:1;
    const data=await this.json('router.hereapi.com','/v8/routes',{
      transportMode:'truck',routingMode:'fast',origin:from.lat+','+from.lon,destination:to.lat+','+to.lon,
      return:'summary,polyline,tolls,elevation,routeLabels',currency:'BRL',lang:'pt-BR',
      'vehicle[height]':String(truck.heightCm),'vehicle[width]':String(truck.widthCm),'vehicle[length]':String(truck.lengthCm),
      'vehicle[grossWeight]':String(truck.grossKg),'vehicle[currentWeight]':String(truck.weightKg),
      'vehicle[axleCount]':String(truck.axles),alternatives:String(alternatives),
    },via);
    const variants=array(data.routes).map(object);
    const routes: ReturnType<typeof normalizeHereRoute>[]=[];
    const seen=new Set<string>();
    for(const variant of variants) {
      if(routes.length>=1+alternatives)break;
      try {
        if(via.length) {
          const sections=array(variant.sections).map(object);
          const matched=sections.map(s=>object(object(s.arrival).place)).filter(s=>integer(s.waypoint,0,via.length-1));
          if(matched.length!==via.length||matched.some((s,i)=>{
            const loc=object(s.location), p=point(loc.lat,loc.lng);
            return s.waypoint!==i||!p||metres(p,via[i])>3000;
          }))continue;
        }
        const route=normalizeHereRoute({routes:[variant]},truck,origin,destination);
        if(seen.has(route.polyline))continue;
        seen.add(route.polyline);
        routes.push(route);
      } catch(e) {if(!(e instanceof RouteError))throw e;}
    }
    if(!routes.length)throw new RouteError(via.length?'waypoints_unconfirmed':variants.length?'truck_route_restriction':'route_not_found');
    return routes;
  }
}
