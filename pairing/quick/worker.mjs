import { DurableObject } from 'cloudflare:workers';
import { Lobby } from './lobby.mjs';

const problem=status=>new Response(null,{status,headers:{'Cache-Control':'no-store'}});
export default {
  async fetch(request,env) {
    const url=new URL(request.url);
    if (url.protocol!=='https:' || request.method!=='GET' || url.search) return problem(400);
    if (url.pathname==='/healthz') return problem(204);
    if (url.pathname!=='/v2/live') return problem(404);
    if (request.headers.get('Upgrade')?.toLowerCase()!=='websocket') return problem(426);
    const origin=request.headers.get('Origin');
    if (origin && origin!==url.origin) return problem(403);
    return env.QUICK.get(env.QUICK.idFromName('pilot-v2')).fetch(request);
  }
};

export class Quick extends DurableObject {
  constructor(ctx,env) {
    super(ctx,env);
    this.lobby=new Lobby(ctx.getWebSockets());
  }
  async schedule() {
    const target=this.lobby.nextDeadline();
    if (target===Infinity) return; // a previous alarm may fire once harmlessly
    const due=await this.ctx.storage.getAlarm();
    if (due===null || due>target) await this.ctx.storage.setAlarm(target);
  }
  async fetch(request) {
    const [client,server]=Object.values(new WebSocketPair());
    this.ctx.acceptWebSocket(server);
    if (!this.lobby.open(server,request.headers.get('CF-Connecting-IP')||'local')) {
      server.close(1008,'limit');
      return problem(429);
    }
    await this.schedule();
    return new Response(null,{status:101,webSocket:client});
  }
  async webSocketMessage(ws,data) {
    this.lobby.message(ws,data);
    await this.schedule();
  }
  webSocketClose(ws,code,reason,clean) {
    this.lobby.close(ws);
    try { ws.close(1000); } catch {}
  }
  webSocketError(ws) { this.webSocketClose(ws); }
  async alarm() {
    this.lobby.sweep();
    await this.schedule();
  }
}
