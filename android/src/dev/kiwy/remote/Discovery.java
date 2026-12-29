package dev.kiwy.remote;

import android.net.*;
import android.os.Handler;
import android.os.Looper;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicInteger;
import javax.net.ssl.HttpsURLConnection;

/** Only probe the public Kiwy portal of individual Tailscale VPN routes. Never log in. */
final class Discovery {
    interface Listener { void update(String status,List<String> hosts); }
    private final Handler main=new Handler(Looper.getMainLooper());
    private final ConnectivityManager manager;
    private final ExecutorService pool=Executors.newFixedThreadPool(4);
    private final Listener listener;
    private final Set<String> found=new TreeSet<>();
    private Set<String> known=Collections.emptySet();
    private boolean started,registered;
    private volatile int generation;
    private final Runnable scan=this::scan;
    private final ConnectivityManager.NetworkCallback networkEvents=new ConnectivityManager.NetworkCallback(){
        @Override public void onAvailable(Network network){schedule();}
        @Override public void onLost(Network network){schedule();}
        @Override public void onLinkPropertiesChanged(Network network,LinkProperties properties){schedule();}
    };
    Discovery(ConnectivityManager manager,Listener listener){
        this.manager=manager;this.listener=listener;
    }
    void start(Set<String> hints){
        known=new HashSet<>(hints);
        if(!started){
            started=true;
            try{
                manager.registerDefaultNetworkCallback(networkEvents,main);
                registered=true;
            }catch(RuntimeException ignored){}
        }
        schedule();
    }
    void stop(){
        if(!started)return;
        started=false;generation++;
        main.removeCallbacks(scan);
        if(registered){
            manager.unregisterNetworkCallback(networkEvents);
            registered=false;
        }
    }
    void close(){stop();pool.shutdownNow();}
    private void schedule(){
        if(!started)return;
        generation++;
        main.removeCallbacks(scan);
        main.postDelayed(scan,350);
    }
    private void scan(){
        if(!started)return;
        int round=++generation;
        found.clear();
        Network net=manager.getActiveNetwork();
        NetworkCapabilities caps=net==null?null:manager.getNetworkCapabilities(net);
        LinkProperties links=net==null?null:manager.getLinkProperties(net);
        if(caps==null || !caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) || links==null ||
            links.getLinkAddresses().stream().noneMatch(a->Address.tailIP(a.getAddress().getAddress()))){
            publish("Conecta Tailscale para buscar computadoras automáticamente.");
            main.postDelayed(scan,15000);
            return;
        }
        Set<InetAddress> peers=new LinkedHashSet<>();
        for(RouteInfo route:links.getRoutes()){
            IpPrefix dest=route.getDestination();
            if(dest.getPrefixLength()==32 && Address.tailIP(dest.getAddress().getAddress()))
                peers.add(dest.getAddress());
        }
        for(LinkAddress local:links.getLinkAddresses())peers.remove(local.getAddress());
        peers.removeAll(links.getDnsServers());
        // On large tailnets Android may expose one aggregate route instead of per-peer routes.
        Set<String> hints=new HashSet<>(known);
        int total=peers.size()+hints.size();
        android.util.Log.i("KiwyDiscovery","Routes="+peers.size()+" known="+hints.size());
        if(total==0){
            publish("Tailscale está conectado. Si falta tu equipo, usa el QR o el nombre MagicDNS.");
            main.postDelayed(scan,30000);
            return;
        }
        publish("Buscando Kiwy Remote en Tailscale…");
        AtomicInteger resolved=new AtomicInteger();
        AtomicInteger pending=new AtomicInteger(total);
        Set<String> attempted=ConcurrentHashMap.newKeySet();
        for(InetAddress address:peers)probe(round,net,address,null,attempted,pending,resolved);
        for(String url:hints)probe(round,net,null,url,attempted,pending,resolved);
    }
    private void probe(int round,Network net,InetAddress ip,String hint,Set<String> attempted,
                       AtomicInteger pending,AtomicInteger resolved){
        pool.execute(()->{
            if(round!=generation)return;
            String result=null;
            try{
                String origin=ip==null?Address.normalize(hint,null):Address.fromReverse(ip.getCanonicalHostName());
                String name=Address.windowsName(origin);
                InetAddress[] answers=net.getAllByName(name);
                boolean matches=false;
                for(InetAddress answer:answers){
                    if(!Address.tailIP(answer.getAddress()))return;
                    if(ip==null || ip.equals(answer))matches=true;
                }
                if(matches && attempted.add(origin) && generation==round){
                    resolved.incrementAndGet();
                    if(portal(net,origin))result=origin;
                }
            }catch(IOException | IllegalArgumentException | SecurityException ignored){
                // A VPN peer may be offline or may not run Kiwy.
            }finally{
                String host=result;
                main.post(()->{
                    if(round!=generation)return;
                    boolean changed=host!=null && found.add(host);
                    if(pending.decrementAndGet()==0){
                        if(!net.equals(manager.getActiveNetwork())){schedule();return;}
                        publish(found.isEmpty()?"Sin equipos disponibles. Abre Kiwy en la computadora y autoriza este teléfono.":
                            found.size()==1?"1 equipo con Kiwy Remote":"Equipos con Kiwy Remote · "+found.size());
                        android.util.Log.i("KiwyDiscovery","Resolved="+resolved.get()+" available="+found.size());
                        main.postDelayed(scan,30000);
                    }else if(changed)publish("Buscando más equipos…");
                });
            }
        });
    }
    private void publish(String label){listener.update(label,new ArrayList<>(found));}
    private static boolean portal(Network net,String origin)throws IOException{
        HttpsURLConnection conn=(HttpsURLConnection)net.openConnection(new URL(origin+"/equipos"),java.net.Proxy.NO_PROXY);
        conn.setInstanceFollowRedirects(false);conn.setUseCaches(false);
        conn.setConnectTimeout(2500);conn.setReadTimeout(3000);
        conn.setRequestProperty("Accept","text/html");
        try{
            if(conn.getResponseCode()!=200)return false;
            try(InputStream in=conn.getInputStream()){
                byte[] bytes=new byte[4096];int n=0;
                while(n<bytes.length){
                    int read=in.read(bytes,n,bytes.length-n);
                    if(read<0)break;
                    n+=read;
                    if(n>=512)break;
                }
                return Address.kiwyPortal(new String(bytes,0,n,StandardCharsets.UTF_8));
            }
        }finally{conn.disconnect();}
    }
}
