package dev.kiwy.remote;

import android.content.ContentResolver;
import android.database.Cursor;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.provider.OpenableColumns;
import android.provider.DocumentsContract;
import java.io.*;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.json.JSONObject;
import static dev.kiwy.remote.PairAPI.json;

/** Single active item in either direction. File I/O is serialized off the main thread. */
final class DirectTransfer {
    interface Listener {
        void progress(String message);
        void offered(DirectFile file);
        void finished(String message);
    }
    private final Listener listener;
    private final ContentResolver resolver;
    private final android.content.Context app;
    private final File cache;
    private final Handler main=new Handler(Looper.getMainLooper());
    private final ExecutorService io=Executors.newSingleThreadExecutor();
    private final DirectLink link;
    private final boolean sending;
    private volatile boolean closed,newDocument,wrote;
    private DirectFile file;
    private DirectFile.Receiver receiver;
    private volatile File temp;
    private Uri target;
    private boolean accepted;
    private int queued,completed,acknowledged,lastPercent=-1;
    private final Runnable timeout=()->cancel("Se agotó el tiempo de transferencia.");
    DirectTransfer(android.content.Context app,DirectLink session,Listener listener,boolean sending){
        this.sending=sending;this.listener=listener;link=session;
        this.app=app.getApplicationContext();cache=app.getCacheDir();resolver=app.getContentResolver();
        restart();
    }
    private void restart(){main.removeCallbacks(timeout);main.postDelayed(timeout,120000);}
    private void ui(Runnable action){main.post(()->{if(!closed)action.run();});}
    private interface Task {void work()throws IOException;}
    private void async(Task task){
        io.execute(()->{
            if(closed)return;
            try{task.work();}
            catch(IOException|RuntimeException error){ui(()->cancel("No se pudo verificar o guardar el archivo. Comprueba el tamaño, el nombre y el espacio disponible."));}
            finally{if(closed && temp!=null)temp.delete();}
        });
    }
    private File create()throws IOException{
        File out=File.createTempFile("kiwy-direct-", ".part",cache);
        temp=out;
        if(closed){out.delete();throw new InterruptedIOException();}
        return out;
    }
    void send(Uri uri){
        if(!sending || file!=null || closed)return;
        listener.progress("Verificando archivo…");
        async(()->{
            String name=null;
            try(Cursor c=resolver.query(uri,new String[]{OpenableColumns.DISPLAY_NAME,OpenableColumns.SIZE},null,null,null)){
                if(c!=null && c.moveToFirst()){
                    name=c.getString(0);
                    if(!c.isNull(1) && c.getLong(1)>DirectFile.LIMIT)throw new IOException();
                }
            }
            try(InputStream in=resolver.openInputStream(uri)){
                DirectFile item=DirectFile.stage(name,in,create());
                ui(()->{
                    file=item;
                    if(!link.send(json("t","file","name",file.name,"size",file.size,"sha",file.sha,"id",file.id))){
                        cancel("La conexión se cerró.");return;
                    }
                    listener.progress("Esperando que acepten "+file.name+"…");
                });
            }
        });
    }
    void receive(DirectFile item){
        file=item;receiver=new DirectFile.Receiver(file);listener.offered(item);
    }
    void save(Uri uri){
        if(closed || accepted || sending)return;
        target=uri;
        async(()->{
            requireNewDestination(uri);
            newDocument=true;create();
            ui(()->{
                accepted=true;restart();
                if(!link.send(json("t","accept","id",file.id)))cancel("La conexión se cerró.");
                else listener.progress("Recibiendo "+file.name+"…");
            });
        });
    }
    private void pump(){
        while(!closed && queued<file.total && queued-acknowledged<DirectFile.WINDOW){
            int n=queued++;
            async(()->{
                String bytes=file.read(temp,n);
                ui(()->{
                    if(n!=completed || !link.send(json("t","chunk","id",file.id,"n",n,"data",bytes))){
                        cancel("Se interrumpió el envío.");return;
                    }
                    completed++;
                });
            });
        }
    }
    private void show(int n){
        int percent=100*n/file.total;
        if(percent!=lastPercent && (percent%5==0 || percent==100)){
            listener.progress((sending?"Enviando ":"Recibiendo ")+file.name+" · "+percent+" %");
            lastPercent=percent;
        }
    }
    private void chunk(int n,String data){
        if(n!=queued || n>=file.total || queued-completed>=DirectFile.WINDOW){cancel("Secuencia inesperada.");return;}
        queued++;
        async(()->{
            boolean done;
            try(OutputStream out=new FileOutputStream(temp,true)){done=receiver.append(out,n,data);}
            ui(()->{
                completed++;show(completed);
                if(!link.send(json("t","ack","id",file.id,"n",n))){cancel("La conexión se cerró.");return;}
                if(done)publish();
            });
        });
    }
    private void requireNewDestination(Uri uri)throws IOException{
        // CREATE_DOCUMENT normally supplies a fresh, unique name. Refuse provider collisions too.
        if(!DocumentsContract.isDocumentUri(app,uri))throw new IOException();
        try(Cursor c=resolver.query(uri,new String[]{OpenableColumns.SIZE},null,null,null)){
            if(c==null || !c.moveToFirst() || c.isNull(0) || c.getLong(0)!=0)throw new IOException();
        }
    }
    private void publish(){
        listener.progress("Integridad comprobada. Guardando…");
        async(()->{
            // All bytes and the complete SHA-256 have matched before opening this URI.
            requireNewDestination(target);
            if(closed)return;
            boolean opened=false;
            try(InputStream in=new FileInputStream(temp);OutputStream out=resolver.openOutputStream(target,"w")){
                if(out==null)throw new IOException();
                opened=true;byte[] buffer=new byte[65536];int written=0;
                for(int n;(n=in.read(buffer))!=-1;){
                    if(closed || (written+=n)>file.size)throw new InterruptedIOException();
                    out.write(buffer,0,n);
                }
                if(written!=file.size)throw new EOFException();
            }catch(IOException|RuntimeException failure){
                if(opened)try{DocumentsContract.deleteDocument(resolver,target);}catch(Exception ignored){}
                throw failure;
            }
            wrote=true;
            ui(()->{
                link.send(json("t","saved","id",file.id));
                finish("Archivo verificado y guardado en el destino elegido. No se abrió automáticamente.");
            });
        });
    }
    void message(JSONObject msg){
        if(closed || file==null || !file.id.equals(msg.opt("id")))return;
        String t=msg.optString("t");Object value=msg.opt("n");
        int n=value instanceof Integer?(Integer)value:-1;
        restart();
        if(t.equals("cancel")){finish("El otro equipo canceló la transferencia.");return;}
        if(sending){
            if(t.equals("accept") && !accepted){accepted=true;pump();return;}
            if(t.equals("ack") && accepted && n==acknowledged && n<completed){
                acknowledged++;show(acknowledged);pump();return;
            }
            if(t.equals("saved") && accepted && acknowledged==file.total){finish("El otro equipo guardó "+file.name+".");return;}
        }else if(t.equals("chunk") && accepted && msg.opt("data") instanceof String){chunk(n,msg.optString("data"));return;}
        cancel("Transferencia no válida.");
    }
    void cancel(String reason){
        if(closed)return;
        if(file!=null)link.send(json("t","cancel","id",file.id));
        finish(reason);
    }
    private void finish(String text){
        if(closed)return;closed=true;main.removeCallbacksAndMessages(null);io.shutdownNow();
        File path=temp;if(path!=null)path.delete();
        if(newDocument && !wrote){
            // Only the empty document just created by the system picker may be discarded.
            new Thread(()->{
                try{
                    if(io.awaitTermination(5,java.util.concurrent.TimeUnit.SECONDS) && !wrote){
                        requireNewDestination(target);DocumentsContract.deleteDocument(resolver,target);
                    }
                }catch(Exception ignored){}
            },"Kiwy-direct-cleanup").start();
        }
        listener.finished(text);
    }
}
