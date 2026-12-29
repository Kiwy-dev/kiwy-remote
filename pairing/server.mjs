// Kiwy rendezvous v1. Trusted signaling only. Never handles capture, input,
// system credentials, files, or the media stream. One host, one viewer.
import http from 'node:http';
import https from 'node:https';
import { readFileSync } from 'node:fs';
import { randomBytes, randomInt, createHmac } from 'node:crypto';
import { pathToFileURL } from 'node:url';

const random = bytes => randomBytes(bytes).toString('base64url');
const digits = n => String(randomInt(10 ** n)).padStart(n,'0');
const fail = (status, message) => { throw Object.assign(new Error(message), {status}); };
const minute = 60;
const abandonedAfter = 30 * minute; // Only when a peer stops polling.
function peerInfo(body) {
  const name = typeof body.name === 'string' ? body.name.trim() : '';
  if (!name || name.length > 64 || /[\p{Cc}\p{Cf}]/u.test(name)) fail(400,'Nombre inválido.');
  const platform = ['android','macos','windows'].includes(body.platform) ? body.platform : 'unknown';
  return { name, platform, control:body.control === true, token:random(32), approved:false };
}

export function service({clock=()=>Math.floor(Date.now()/1000), ice=()=>[]}={}) {
  const rooms = new Map(), active = new Map(), invitations = new Map(), limits = new Map();
  function close(room) {
    rooms.delete(room.id);
    invitations.delete(room.code); invitations.delete(room.invite);
    active.delete(room.host.token);
    if (room.guest) active.delete(room.guest.token);
  }
  function cleanup(now) {
    for (const room of rooms.values()) if (room.expires <= now) close(room);
    for (const [k, entry] of limits) if (entry.until <= now) limits.delete(k);
  }
  const timer = setInterval(()=>cleanup(clock()), 15000);
  timer.unref();
  function request(path,body,token,source) {
    const now=clock();
    cleanup(now);
    if (!body || typeof body !== 'object' || Array.isArray(body)) fail(400,'Solicitud inválida.');
    const publicRoute = path === 'rooms' || path === 'join';
    const k=source+(publicRoute?'/invite':'/poll');
    if (!limits.has(k) && limits.size >= 4096) fail(503,'Servicio ocupado.');
    const limit = limits.get(k) ?? {count:0, until:now+minute};
    limits.set(k,limit);
    if (++limit.count > (publicRoute ? 20 : 900)) fail(429,'Espera un minuto.');
    if (path === 'rooms') {
      if (rooms.size >= 256) fail(503,'No hay espacio para otra sesión.');
      const host=peerInfo(body);
      let code;
      do { code=digits(12); } while (invitations.has(code));
      const room={id:random(16),host,code,invite:random(24),expires:now+3*minute,
        check:digits(6),status:'waiting',offer:null,answer:null};
      rooms.set(room.id,room);
      for (const key of [code,room.invite]) invitations.set(key,room);
      active.set(host.token,{room,own:host});
      return {id:room.id,token:host.token,code,invite:room.invite,expires:room.expires};
    }
    if (path === 'join') {
      const room=invitations.get(body.code);
      if (!room || room.status!=='waiting') fail(404,'Invitación no disponible o vencida.');
      const guest=peerInfo(body);
      invitations.delete(room.code); invitations.delete(room.invite);
      room.guest=guest;
      room.status='verify';
      active.set(guest.token,{room,own:guest});
      return {id:room.id,token:guest.token};
    }
    const entry=active.get(token);
    if (!entry) fail(401,'Sesión cerrada o vencida.');
    const {room,own}=entry;
    const isHost=own===room.host;
    const peer=isHost?room.guest:room.host;
    if (path==='close') { close(room); return {status:'closed'}; }
    if (path==='approve') {
      if (!peer) fail(409,'Falta el otro equipo.');
      own.approved=true;
      if (peer.approved && room.status!=='ready') {
        room.status='ready';
        room.host.lastSeen=room.guest.lastSeen=now;
      }
    } else if (path==='signal') {
      if (room.status!=='ready') fail(409,'Falta la confirmación de ambos equipos.');
      const type=isHost?'offer':'answer';
      if (body.type!==type || (!isHost && !room.offer)) fail(409,'Orden de señalización inválido.');
      if (typeof body.sdp!=='string' || !body.sdp.startsWith('v=0') || body.sdp.length>65536) fail(400,'Descripción inválida.');
      if (room[type] && room[type]!==body.sdp) fail(409,'Ya existe una descripción. Crea otra sesión.');
      room[type]=body.sdp;
      return {ok:true};
    } else if (path!=='state') fail(404,'Ruta no disponible.');
    const ready=room.status==='ready';
    if (ready) {
      own.lastSeen=now;
      room.expires=Math.min(own.lastSeen,peer.lastSeen)+abandonedAfter;
    }
    const description=isHost?room.answer:room.offer;
    return {status:room.status,peer:peer?.name ?? '',peerPlatform:peer?.platform ?? '',
      peerControl:peer?.control === true,check:peer?room.check:'',approved:own.approved,expires:room.expires,
      ...(ready ? {ice:ice(room.id,room.expires),sdp:body.received?'':(description??'')} : {})};
  }
  async function handle(req,res) {
    res.setHeader('Cache-Control','no-store');
    res.setHeader('Content-Type','application/json; charset=utf-8');
    res.setHeader('X-Content-Type-Options','nosniff');
    try {
      const match=/^\/v1\/(rooms|join|state|approve|signal|close)$/.exec(req.url);
      if (!match || req.method!=='POST') fail(404,'Ruta no disponible.');
      if (req.headers.origin || !/^application\/json(?:;|$)/i.test(req.headers['content-type'] || '')) fail(415,'Se requiere JSON nativo.');
      let size=0;const chunks=[];
      for await (const part of req) {
        size+=part.length;
        if (size>98304) fail(413,'Solicitud demasiado grande.');
        chunks.push(part);
      }
      const auth=/^Bearer ([\w-]{43})$/.exec(req.headers.authorization||'');
      const result=request(match[1],JSON.parse(Buffer.concat(chunks)),auth?.[1],req.socket.remoteAddress);
      res.end(JSON.stringify(result));
    } catch (err) {
      res.statusCode=err.status || (err instanceof SyntaxError?400:500);
      res.end(JSON.stringify({error:err.status?err.message:'No se completó la solicitud.'}));
    }
  }
  handle.dispose=()=>{clearInterval(timer);for(const room of rooms.values()) close(room);};
  return handle;
}

// Optional own STUN and coturn REST credentials. No public provider by default.
export function iceConfig(env) {
  const {KIWY_STUN:stun, KIWY_TURN:turn, KIWY_TURN_SECRET:secret}=env;
  if (stun && !/^stun:[a-z0-9.-]+(:[0-9]+)?$/i.test(stun)) throw new Error('KIWY_STUN inválido');
  if (turn && (!/^turns?:[a-z0-9.-]+(:[0-9]+)?(\?transport=(udp|tcp))?$/i.test(turn) || !secret)) throw new Error('Configuración TURN incompleta');
  return (id,until)=>{
    const result=stun?[{url:stun}]:[];
    if (turn) {
      const username=String(until)+':'+id;
      result.push({url:turn,username,credential:createHmac('sha1',secret).update(username).digest('base64')});
    }
    return result;
  };
}

if (process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href) {
  const env=process.env, handle=service({ice:iceConfig(env)});
  const tls=Boolean(env.KIWY_TLS_CERT || env.KIWY_TLS_KEY);
  const bind=env.KIWY_BIND || '127.0.0.1';
  if (!tls && bind!=='127.0.0.1') throw new Error('Fuera de localhost se requiere TLS.');
  const server=tls ? https.createServer({minVersion:'TLSv1.2',
    cert:readFileSync(env.KIWY_TLS_CERT), key:readFileSync(env.KIWY_TLS_KEY)},handle) : http.createServer(handle);
  server.requestTimeout=15000;
  server.headersTimeout=10000;
  server.listen(Number(env.KIWY_PORT||8787),bind,()=>console.log('Kiwy · '+(tls?'HTTPS':'solo desarrollo local HTTP')+' · '+bind+' · '+server.address().port));
}
