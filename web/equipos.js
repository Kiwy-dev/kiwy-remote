'use strict';
const byId = id => document.getElementById(id);
const create = (tag, cls, text) => {
  const el = document.createElement(tag);
  if (cls) el.className = cls;
  if (text) el.textContent = text;
  return el;
};
const button = (text, fn, cls) => {
  const b = create('button', cls, text);
  b.onclick = fn;
  return b;
};
function notice(text = '', error = false) {
  byId('notice').textContent = text;
  byId('notice').classList.toggle('error', error);
}
let state, tab = 'all', busy = false;
const wantViewer = location.pathname === '/conectar' || location.pathname.startsWith('/display/');
const osName = os => ({windows:'Windows', macos:'macOS', android:'Android', linux:'Linux', ios:'iOS'})[os.toLowerCase()] || os;
function icon(mobile) {
  const el = create('div', 'glyph');
  const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  svg.setAttribute('viewBox','0 0 24 24');
  svg.setAttribute('aria-hidden','true');
  const line = document.createElementNS(svg.namespaceURI,'path');
  line.setAttribute('d', mobile ? 'M7 2H17Q18 2 18 3V21Q18 22 17 22H7Q6 22 6 21V3Q6 2 7 2M11 19H13'
    : 'M4 4H20Q22 4 22 6V15Q22 17 20 17H4Q2 17 2 15V6Q2 4 4 4M12 17V21M7 21H17');
  svg.append(line); el.append(svg);
  return el;
}
function confirmAction(title, detail, action, fn) {
  byId('actionTitle').textContent = title;
  byId('actionText').textContent = detail;
  byId('accept').textContent = action;
  byId('accept').onclick = () => { byId('confirm').close(); fn(); };
  byId('confirm').showModal();
}
function showDevices() {
  const list = byId('devices');
  list.replaceChildren();
  const q = byId('search').value.trim().toLowerCase();
  const rows = state.devices.filter(d => (tab === 'all' || (tab === 'star' ? d.favorite : !d.mine)) &&
    [d.name, d.ip, d.os].some(s => s.toLowerCase().includes(q)));
  rows.sort((a,b) => Number(b.favorite)-Number(a.favorite) || Number(b.host)-Number(a.host) ||
    Number(b.online)-Number(a.online) || a.name.localeCompare(b.name));
  if (!rows.length) list.append(create('p','empty',q ? 'No hay coincidencias.' : tab === 'star'
    ? 'Marca la estrella de un equipo para verlo aquí.' : 'No hay equipos compartidos.'));
  for (const d of rows) {
    const row = create('article','row');
    const mobile = ['ios','android'].includes(d.os.toLowerCase());
    const star = button(d.favorite ? '★' : '☆', () => request('favorite',{id:d.id,enabled:!d.favorite}),'star');
    star.setAttribute('aria-pressed',String(d.favorite));
    star.setAttribute('aria-label',(d.favorite?'Quitar de favoritos ':'Guardar en favoritos ')+d.name+' '+d.ip);
    star.title = star.getAttribute('aria-label');
    const details = create('div','details');
    details.append(create('b','',d.name),create('span',d.online?'online':'offline',d.online?(d.host?'Kiwy disponible':'En VPN'):'Sin conexión'));
    const labels = [osName(d.os), d.ip, d.viewer ? 'Este equipo' : d.mine ? 'Propio' : 'Compartido'];
    if (mobile) labels.push('Visor');
    details.append(create('small','',labels.join(' · ')));
    const controls = create('div','buttons');
    if (state.local && !d.host && d.mine) {
      controls.append(button(d.allowed ? 'Retirar acceso' : 'Permitir en mi Mac', () => confirmAction(
        d.allowed ? 'Retirar acceso a la Mac' : 'Permitir acceso a la Mac',
        d.name + ' (' + d.ip + ')' + (d.allowed ? ' perderá sus sesiones y no podrá volver a entrar hasta que lo autorices.'
        : ' podrá iniciar sesión con tu identidad de Tailscale, controlar esta Mac y transferir archivos.'),
        d.allowed ? 'Retirar' : 'Permitir', () => request('allow',{id:d.id,enabled:!d.allowed})),
        d.allowed ? 'danger' : ''));
    }
    if (d.online && !d.viewer && d.url) {
      const link = create('a','link',d.host ? 'Conectar' : 'Abrir anfitrión');
      link.href = d.host ? '/conectar' : d.url;
      link.title = d.host ? 'Controlar este escritorio' : 'Requiere Kiwy Remote o un anfitrión compatible con HTTPS en este equipo';
      if (!d.host) {
        link.target = '_blank'; link.rel = 'noopener noreferrer';
      }
      link.setAttribute('aria-label',link.textContent+' · '+d.name);
      controls.append(link);
    }
    row.append(star,icon(mobile),details,controls);
    list.append(row);
  }
}
let folderEpoch=0, uploading=false;
async function showFolder() {
  const epoch=++folderEpoch;
  try {
    const res=await fetch('/api/exchange',{cache:'no-store'});
    if (!res.ok) throw Error('No se pudo abrir la carpeta. Comprueba el permiso.');
    const {files}=await res.json();
    if (epoch!==folderEpoch || !state?.filesOnly) return;
    const list=byId('folderItems');
    list.replaceChildren();
    if (!files.length) list.append(create('p','empty','Aún no hay archivos. Envía el primero.'));
    for (const file of files) {
      const row=create('article','row');
      const link=create('a','link','Descargar');
      link.href='/api/exchange/file?name='+encodeURIComponent(file.name);
      link.download=file.name;
      link.onclick=()=>notice('Recibiendo archivo · '+file.name);
      row.append(create('div','details',file.name+' · '+file.size.toLocaleString()+' bytes'),link);
      list.append(row);
    }
  } catch(e) { if(epoch===folderEpoch) notice(e.message,true); }
}
byId('reloadFolder').onclick=showFolder;
byId('chooseFile').onclick=()=>byId('sendFile').click();
byId('sendFile').onchange=async e=>{
  const files=Array.from(e.target.files);
  e.target.value='';
  if(!files.length || uploading)return;
  uploading=byId('chooseFile').disabled=true;
  try {
    for(const file of files){
      notice('Enviando archivo · '+file.name);
      const res=await fetch('/api/exchange/file?name='+encodeURIComponent(file.name),{
        method:'POST',body:file,headers:{'Content-Type':'application/octet-stream'}});
      if(!res.ok || (await res.json()).size!==file.size)
        throw Error('No se pudo enviar '+file.name+'. Revisa el nombre, el permiso y si ya existe.');
    }
    notice('Archivos enviados · '+files.length);
  }catch(e){notice(e.message,true);}
  finally{uploading=byId('chooseFile').disabled=false;await showFolder();}
};
function showDashboard() {
  const logged = !!state?.authenticated;
  const remember = byId('remember');
  remember.parentElement.hidden = !!state?.filesOnly;
  remember.disabled = !!state?.filesOnly || state?.temporaryHost === true || state?.canRemember === false;
  if (remember.disabled) remember.checked = false;
  const until = state?.grantExpires ? new Date(state.grantExpires*1000).toLocaleString('es-MX') : '';
  remember.parentElement.lastChild.textContent = (remember.disabled
    ? ' Autorización temporal. Sesión de hasta 8 horas, sin guardar.'
    : ' Recordar este navegador hasta 30 días.') + (until ? ' El permiso vence el '+until+'.' : '');
  byId('welcome').hidden = logged;
  byId('dashboard').hidden = byId('logout').hidden = !logged;
  if (!logged) {
    ++folderEpoch;
    byId('folderItems').replaceChildren();
    byId('devices').replaceChildren(); byId('sessions').replaceChildren();
    byId('network').textContent = byId('identity').textContent = byId('hostname').textContent = '';
    return;
  }
  byId('identity').textContent = [state.name, state.login].filter(Boolean).join(' · ');
  byId('network').textContent = 'Tailscale  /  '+state.tailnet;
  const host = state.devices.find(d => d.host);
  byId('hostname').textContent = 'Acceso privado · '+host.name;
  byId('accessHint').textContent = !state.url ? 'Esperando HTTPS de Tailscale. Actualiza en unos segundos.'
    : state.local ? 'Autoriza abajo los equipos que podrán entrar con tu cuenta.' : 'El enlace solo funciona desde equipos autorizados.';
  byId('copy').hidden = !state.url;
  byId('share').hidden = false;
  byId('exchange').hidden=!state.filesOnly;
  byId('devices').hidden=document.querySelector('.filters').hidden=!!state.filesOnly;
  if (state.filesOnly) {
    byId('devices').replaceChildren();
    showFolder();
  } else {
    ++folderEpoch;
    byId('folderItems').replaceChildren();
    showDevices();
  }
  const sessions = byId('sessions'); sessions.replaceChildren();
  for (const s of state.sessions) {
    const row = create('div','row');
    const info = create('div','details');
    const date = new Date(s.expires * 1000).toLocaleString('es-MX',{dateStyle:'medium',timeStyle:'short'});
    info.append(create('b','',s.name+' · '+s.browser),
      create('small','',(s.remember?'Recordada hasta el ':'Temporal, hasta el ')+date));
    row.append(info);
    if (s.current) row.append(create('strong','subtle','En uso'));
    else if (state.local) row.append(button('Cerrar',()=>confirmAction('Cerrar sesión',
      'Se cerrará el acceso de este navegador. Para impedir que vuelva a entrar, retira el acceso del equipo.',
      'Cerrar sesión',()=>request('revoke',{id:s.id})),'danger'));
    sessions.append(row);
  }
  byId('revocation').textContent = state.local ? 'Cerrar una sesión desconecta ese navegador. Retirar acceso también impide iniciar otra sesión desde el equipo.'
    : 'La computadora anfitriona administra los permisos de acceso.';
}
async function request(action='me', data={}) {
  if (busy || uploading) return;
  busy = true;
  notice();
  byId('login').disabled = true;
  try {
    const res = await fetch('/kiwy/'+action,{cache:'no-store', credentials:'same-origin',
      ...(action==='me'?{}:{method:'POST', headers:{'Content-Type':'application/json'}, body:JSON.stringify(data)})});
    const result = await res.json();
    if (!res.ok) {
      if ([401,403,503].includes(res.status)) { state=null; showDashboard(); }
      throw new Error(result.error || 'No se pudo completar la solicitud.');
    }
    state = result;
    if (action==='login' && state.authenticated && !state.filesOnly && wantViewer && !state.local) {
      location.replace('/conectar'); return;
    }
    if (action==='logout') byId('remember').checked=false;
    showDashboard();
    if (action==='logout') notice('Sesión cerrada en este navegador.');
    else if (action==='allow') notice(data.enabled?'Acceso autorizado. Abre el enlace privado desde ese equipo.':'Acceso retirado.');
    else if (action==='revoke') notice('Sesión cerrada.');
    else if (action==='favorite') notice(data.enabled?'Guardado en favoritos.':'Eliminado de favoritos.');
  } catch (err) {
    if (!state) showDashboard();
    notice(err.message || 'Comprueba tu conexión a Tailscale.',true);
  } finally { busy=false; byId('login').disabled=false; }
}
byId('login').onclick = () => request('login',{remember:byId('remember').checked});
byId('logout').onclick = () => request('logout');
byId('cancel').onclick = () => byId('confirm').close();
byId('refresh').onclick = () => request();
byId('search').oninput = () => showDevices();
byId('copy').onclick = async () => {
  if (!state?.url) return;
  const link = state.url+'/';
  try { await navigator.clipboard.writeText(link); notice('Enlace privado copiado.'); }
  catch { window.prompt('Copia el enlace privado',link); }
};
for (const b of document.querySelectorAll('[data-tab]')) b.onclick = () => {
  tab = b.dataset.tab;
  for (const t of byId('tabs').children) t.setAttribute('aria-pressed',String(t===b));
  showDevices();
};
window.addEventListener('pageshow',e=>{if(e.persisted) request();});
document.addEventListener('visibilitychange',()=>{if(!document.hidden && state?.authenticated) request();});
setInterval(()=>{if(!document.hidden && state?.authenticated && !byId('confirm').open && !document.activeElement.closest('button,a,input')) request();},30000);
request();
