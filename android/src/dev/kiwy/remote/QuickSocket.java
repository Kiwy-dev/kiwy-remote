package dev.kiwy.remote;

import java.net.URI;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.Collections;
import java.util.concurrent.atomic.AtomicInteger;
import javax.net.ssl.SSLParameters;
import org.java_websocket.client.WebSocketClient;
import org.java_websocket.drafts.Draft_6455;
import org.java_websocket.handshake.ServerHandshake;
import org.json.JSONObject;
import static dev.kiwy.remote.PairAPI.json;

/** Only authenticates to the user-chosen origin. No credentials in request URLs or logs. */
final class QuickSocket extends WebSocketClient {
    private final QuickLobby lobby;
    private final QuickStore vault;
    private final String name;
    private final AtomicInteger queued=new AtomicInteger();
    volatile String expectedTag;
    volatile boolean ended;
    QuickSocket(QuickLobby lobby,QuickStore store,String origin,String name){
        super(URI.create("wss"+origin.substring(5)+"/v2/live"),new Draft_6455(Collections.emptyList(),32768),null,10000);
        this.lobby=lobby;vault=store;this.name=name;
        setConnectionLostTimeout(30);
    }
    @Override protected void onSetSSLParameters(SSLParameters params){params.setEndpointIdentificationAlgorithm("HTTPS");}
    @Override public void onOpen(ServerHandshake handshake){
        if(ended || handshake.getHttpStatus()!=101){close();return;}
        try{
            String key=vault.secret();
            expectedTag=DirectCode.hash("kiwy-quick-v2:"+key);
            if(!ended)send(json("t","hello","key",key,"name",name,"platform","android").toString());
        }catch(Exception error){failed("No se pudo proteger el número de este equipo. Revisa el bloqueo seguro de Android.");}
    }
    @Override public void onMessage(String text){
        if(ended)return;
        if(text.getBytes(StandardCharsets.UTF_8).length>32768 || queued.incrementAndGet()>16){
            failed("El servidor envió demasiados datos.");return;
        }
        try{
            JSONObject event=new JSONObject(text);
            lobby.ui(()->{queued.decrementAndGet();lobby.message(this,event);});
        }catch(Exception|StackOverflowError malformed){failed("El servidor envió datos no válidos.");}
    }
    @Override public void onMessage(ByteBuffer data){failed("El servidor envió datos incompatibles.");}
    @Override public void onClose(int code,String reason,boolean remote){failed("Se cerró la conexión con el servidor. Vuelve a intentarlo.");}
    @Override public void onError(Exception error){failed("No se pudo conectar de forma segura. Comprueba el servidor HTTPS y tu red.");}
    private void failed(String reason){
        if(ended)return;ended=true;lobby.ui(()->lobby.failed(this,reason));close();
    }
    void retire(){ended=true;close();}
}
