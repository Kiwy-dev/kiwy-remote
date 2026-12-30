package dev.kiwy.remote;

import android.content.ContentResolver;
import android.database.Cursor;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.provider.OpenableColumns;
import android.provider.DocumentsContract;
import java.io.*;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.json.JSONObject;
import org.json.JSONArray;
import static dev.kiwy.remote.PairAPI.json;

/** Single active item in either direction. File I/O is serialized off the main thread. */
final class DirectTransfer {
    interface Listener {
        void progress(String message);
        void fileProgress(boolean sending,int percent);
        void offered(DirectFile file);
        void accepted(DirectTransfer transfer);
        void requestPin(DirectTransfer request,String id,String description);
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
    private DirectBatch<Uri> batch;
    private DirectFile.Receiver receiver;
    private volatile File temp;
    private Uri target,source;
    private DirectFile.Sender sender;
    private volatile DataInputStream input;
    private volatile StreamDestination destination;
    private boolean digestSent,digestPending;
    private boolean accepted,saving,pumpScheduled;
    private final PairingPolicy.FileGate gate=new PairingPolicy.FileGate();
    private int queued,completed,acknowledged,lastPercent=-1;
    private final Runnable timeout=()->cancel("Se agotó el tiempo de transferencia.");
    private final Runnable pumpMore=()->{pumpScheduled=false;pump();};
    boolean isSending(){return sending;}
    boolean isAccepted(){return accepted;}
    boolean isSaving(){return saving;}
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
            finally{
                if(closed && temp!=null)temp.delete();
                if(closed && destination!=null && !wrote)destination.discard();
            }
        });
    }
    private File create()throws IOException{
        File out=File.createTempFile("kiwy-direct-", ".part",cache);
        temp=out;
        if(closed){out.delete();throw new InterruptedIOException();}
        return out;
    }
    private DirectFile metadata(Uri uri)throws IOException{
        String name=null;long length=-1;
        try(Cursor c=resolver.query(uri,new String[]{OpenableColumns.DISPLAY_NAME,OpenableColumns.SIZE},null,null,null)){
            if(c!=null && c.moveToFirst()){
                name=c.getString(0);
                if(!c.isNull(1))length=c.getLong(1);
            }
        }
        if(link.streaming()){
            if(length<0)try(android.os.ParcelFileDescriptor parcel=resolver.openFileDescriptor(uri,"r")){
                if(parcel!=null)length=parcel.getStatSize();
            }
            return DirectFile.stream(DirectCode.id(),name,length);
        }
        if(length>DirectFile.LIMIT)throw new IOException();
        try(InputStream in=resolver.openInputStream(uri)){return DirectFile.stage(name,in,create());}
    }
    void send(List<Uri> files){
        if(!sending || file!=null || batch!=null || closed)return;
        if(files.isEmpty() || files.size()>DirectBatch.MAX || (files.size()>1 && !link.macBatch())){
            cancel("No se pudo enviar esta selección de archivos.");return;
        }
        listener.progress(files.size()==1?"Verificando archivo…":"Preparando "+files.size()+" archivos…");
        async(()->{
            if(files.size()==1){
                DirectFile item=metadata(files.get(0));
                ui(()->offer(item,files.get(0)));return;
            }
            LinkedHashMap<DirectFile,Uri> entries=new LinkedHashMap<>();
            for(Uri uri:files){
                if(closed)return;
                entries.put(metadata(uri),uri);
            }
            DirectBatch<Uri> proposed=new DirectBatch<>(entries);
            JSONArray items=new JSONArray();
            for(DirectFile item:proposed.items())items.put(json("id",item.id,"name",item.name,"size",item.size));
            ui(()->{
                batch=proposed;restart();
                if(!link.send(json("t","fileBatch","id",batch.id,"items",items))){cancel("La conexión se cerró.");return;}
                listener.progress("Esperando que la Mac elija qué archivos recibir…");
            });
        });
    }
    private void offer(DirectFile item,Uri uri){
        main.removeCallbacks(pumpMore);pumpScheduled=false;
        file=item;source=uri;sender=null;
        accepted=digestSent=false;queued=completed=acknowledged=0;lastPercent=-1;restart();
        JSONObject meta=item.streaming?json("t","file","v",2,"name",file.name,"size",file.size,"id",file.id):
            json("t","file","name",file.name,"size",file.size,"sha",file.sha,"id",file.id);
        if(!link.send(meta)){cancel("La conexión se cerró.");return;}
        listener.fileProgress(true,0);
        listener.progress(batch==null?"Esperando que acepten "+file.name+"…":position()+file.name);
    }
    private String position(){return batch==null?"":(batch.saved()+1)+" de "+batch.selected()+" · ";}
    private void startBatch(JSONArray ids){
        if(ids==null || ids.length()==0 || ids.length()>DirectBatch.MAX){cancel("La Mac no aceptó archivos.");return;}
        List<String> selected=new ArrayList<>();
        for(int i=0;i<ids.length();i++){
            if(!(ids.opt(i) instanceof String)){cancel("Selección de archivos no válida.");return;}
            selected.add((String)ids.opt(i));
        }
        try{batch.accept(selected);}
        catch(IllegalArgumentException bad){cancel("Selección de archivos no válida.");return;}
        offer(batch.current(),batch.source());
    }
    private String stream(int n)throws IOException{
        if(sender==null){
            sender=new DirectFile.Sender(file);
            InputStream src=resolver.openInputStream(source);
            if(src==null)throw new IOException();
            input=new DataInputStream(new BufferedInputStream(src,65536));
        }
        if(closed)throw new InterruptedIOException();
        String data=sender.read(input,n);
        if(n==file.total-1){
            input.close();input=null;
            try(Cursor c=resolver.query(source,new String[]{OpenableColumns.SIZE},null,null,null)){
                if(c!=null && c.moveToFirst() && !c.isNull(0) && c.getLong(0)!=file.size)throw new IOException();
            }
        }
        return data;
    }
    void receive(DirectFile item){
        file=item;receiver=new DirectFile.Receiver(file);listener.offered(item);
    }
    void save(Uri uri){
        if(closed || accepted || saving || sending)return;
        saving=true;
        target=uri;
        async(()->{
            requireNewDestination(uri);
            newDocument=true;
            if(file.streaming){
                destination=new StreamDestination(app,target);destination.open(file.size);
            }else create();
            ui(()->{
                if(accepted)return;
                saving=false;accepted=true;restart();
                if(!link.send(json("t","accept","id",file.id))){cancel("La conexión se cerró.");return;}
                listener.accepted(this);
                listener.progress("Recibiendo "+file.name+"…");
            });
        });
    }
    private void pump(){
        while(DirectParallelPolicy.canPump(closed,sending,accepted,file!=null) &&
              queued<file.total && queued-acknowledged<DirectFile.WINDOW){
            if(!link.canQueueTransferChunk(queued-completed)){
                if(!pumpScheduled){pumpScheduled=true;main.postDelayed(pumpMore,40);}
                return;
            }
            final DirectFile current=file;
            final int n=queued++;
            async(()->{
                String bytes=current.streaming?stream(n):current.read(temp,n);
                ui(()->{
                    if(current!=file || !accepted)return;
                    if(n!=completed || !link.send(json("t","chunk","id",current.id,"n",n,"data",bytes))){
                        cancel("Se interrumpió el envío.");return;
                    }
                    completed++;
                });
            });
        }
    }
    private void show(int n){
        int percent=(int)(100L*Math.min((long)n*file.chunk,file.size)/file.size);
        if(percent!=lastPercent){
            listener.progress(position()+(sending?"Enviando ":"Recibiendo ")+file.name+" · "+percent+" % de "+
                android.text.format.Formatter.formatFileSize(app,file.size));
            lastPercent=percent;listener.fileProgress(sending,percent);
        }
    }
    private void chunk(int n,String data){
        if(n!=queued || n>=file.total || queued-completed>=DirectFile.WINDOW){cancel("Secuencia inesperada.");return;}
        queued++;
        async(()->{
            boolean done;
            if(file.streaming)done=receiver.append(destination.output(),n,data);
            else try(OutputStream out=new FileOutputStream(temp,true)){done=receiver.append(out,n,data);}
            ui(()->{
                completed++;show(completed);
                if(!link.send(json("t","ack","id",file.id,"n",n))){cancel("La conexión se cerró.");return;}
                if(done && !file.streaming)publish();
                else if(done)listener.progress("Verificando la transferencia…");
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
    private void verifyStream(String digest){
        digestPending=true;
        async(()->{
            receiver.verify(digest);
            if(closed)throw new InterruptedIOException();
            destination.commit();wrote=true;
            ui(()->{
                link.send(json("t","saved","id",file.id));
                finish("Archivo verificado y guardado en el destino elegido.");
            });
        });
    }
    private String gateID(){
        if(batch!=null)return file==null?batch.id:null;
        return file!=null?file.id:null;
    }
    void replyPin(String id,CharSequence digits){
        if(closed || !id.equals(gateID()) || !sending || accepted || !link.macFileGate() || !gate.reply(digits))return;
        restart();
        if(!link.send(json("t","pinReply","id",id,"data",digits.toString()))){
            cancel("La conexión se cerró.");return;
        }
        listener.progress(batch!=null?"Esperando que la Mac elija qué archivos recibir…":"Esperando que la Mac acepte "+file.name+"…");
    }
    void message(JSONObject msg){
        if(closed || !(msg.opt("id") instanceof String))return;
        String id=msg.optString("id");
        boolean group=batch!=null && batch.id.equals(id);
        if(!group && (file==null || !file.id.equals(id)))return;
        String t=msg.optString("t");Object value=msg.opt("n");
        int n=value instanceof Integer?(Integer)value:-1;
        restart();
        if(t.equals("cancel")){
            if(batch!=null && !group)link.send(json("t","cancel","id",batch.id));
            finish(PairingPolicy.FileGate.cancellation(sending && !accepted && !link.host ? msg.optString("name"):""));
            return;
        }
        if(t.equals("pinRequired") && id.equals(gateID()) && gate.request(link.macFileGate(),sending,accepted)){
            listener.requestPin(this,id,group?batch.items().size()+" archivos":file.name);
            return;
        }
        if(gate.pending()){cancel("La solicitud de NIP dejó de ser válida.");return;}
        if(group){
            if(file==null && t.equals("batchAccept"))startBatch(msg.optJSONArray("ids"));
            else cancel("Respuesta no válida para el lote.");
            return;
        }
        if(sending){
            if(t.equals("accept") && !accepted){
                accepted=true;
                listener.accepted(this);
                if(!closed)pump();
                return;
            }
            if(t.equals("ack") && accepted && n==acknowledged && n<completed){
                acknowledged++;show(acknowledged);
                if(file.streaming && acknowledged==file.total){
                    digestSent=link.send(json("t","digest","id",file.id,"sha",sender.digest()));
                    if(!digestSent)cancel("No se pudo verificar el envío.");
                }else pump();
                return;
            }
            if(t.equals("saved") && accepted && acknowledged==file.total && (!file.streaming || digestSent)){
                if(batch==null)finish("El otro equipo guardó "+file.name+".");
                else if(batch.markSaved(file.id))finish("La Mac guardó "+batch.saved()+" de "+batch.items().size()+" archivos.");
                else offer(batch.current(),batch.source());
                return;
            }
        }else if(t.equals("chunk") && accepted && msg.opt("data") instanceof String){chunk(n,msg.optString("data"));return;}
        else if(t.equals("digest") && accepted && file.streaming && !digestPending && completed==file.total){
            verifyStream(msg.optString("sha"));return;
        }
        cancel("Transferencia no válida.");
    }
    void cancel(String reason){
        if(closed)return;
        if(file!=null)link.send(json("t","cancel","id",file.id));
        if(batch!=null)link.send(json("t","cancel","id",batch.id));
        finish(reason);
    }
    private void finish(String text){
        if(closed)return;closed=true;saving=false;pumpScheduled=false;main.removeCallbacksAndMessages(null);io.shutdownNow();
        File path=temp;if(path!=null)path.delete();
        if(file!=null && file.streaming && !wrote){
            new Thread(()->{
                try{
                    if(input!=null)input.close();
                    io.awaitTermination(5,java.util.concurrent.TimeUnit.SECONDS);
                }catch(Exception ignored){}
                if(destination!=null && !wrote)destination.discard();
            },"Kiwy-stream-close").start();
        }else if(newDocument && !wrote){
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
