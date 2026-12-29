package dev.kiwy.remote;

import android.content.*;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.provider.DocumentsContract;
import android.system.*;
import java.io.*;

/** Only a new, empty ACTION_CREATE_DOCUMENT result is ever used as a streaming sink. */
final class StreamDestination {
    private final ContentResolver resolver;
    private final Uri uri;
    private final SharedPreferences pending;
    private final String key;
    private static final int RIGHTS=Intent.FLAG_GRANT_READ_URI_PERMISSION|Intent.FLAG_GRANT_WRITE_URI_PERMISSION;
    private static boolean started;
    private boolean temporaryGrant;
    private volatile boolean committed,discarded;
    private volatile OutputStream out;
    StreamDestination(Context context,Uri target){this(context,target,DirectCode.id());}
    private StreamDestination(Context context,Uri target,String id){
        resolver=context.getContentResolver();uri=target;key=id;
        pending=context.getSharedPreferences("unfinished",Context.MODE_PRIVATE);
    }
    static synchronized void coldStart(Context context){
        if(started)return;
        started=true;
        Context app=context.getApplicationContext();
        SharedPreferences prefs=app.getSharedPreferences("unfinished",Context.MODE_PRIVATE);
        java.util.Map<String,?> stale=prefs.getAll();
        if(stale.isEmpty())return;
        new Thread(()->{
            for(java.util.Map.Entry<String,?> item:stale.entrySet()){
                if(!item.getKey().matches("[0-9a-f]{32}") || !(item.getValue() instanceof String))continue;
                StreamDestination dest=new StreamDestination(app,Uri.parse((String)item.getValue()),item.getKey());
                dest.temporaryGrant=true;dest.discard();
            }
        },"Kiwy-stream-cleanup").start();
    }
    synchronized void open(long expected)throws IOException{
        if(discarded)throw new InterruptedIOException();
        // Keep the grant only until commit, rollback or crash recovery. Providers without
        // persistent single-document grants still support normal in-process rollback.
        try{
            resolver.takePersistableUriPermission(uri,RIGHTS);temporaryGrant=true;
            if(!pending.edit().putString(key,uri.toString()).commit())release();
        }catch(SecurityException ignored){}
        ParcelFileDescriptor descriptor=resolver.openFileDescriptor(uri,"w");
        if(descriptor==null)throw new IOException();
        try{
            if(descriptor.getStatSize()>0)throw new IOException();
            try{
                if(OsConstants.S_ISREG(Os.fstat(descriptor.getFileDescriptor()).st_mode)){
                    StructStatVfs disk=Os.fstatvfs(descriptor.getFileDescriptor());
                    if(disk.f_frsize>0 && disk.f_bavail>=0 && disk.f_bavail<(expected+disk.f_frsize-1)/disk.f_frsize)
                        throw new IOException("Sin espacio suficiente");
                }
            }catch(ErrnoException unknown){}
            out=new BufferedOutputStream(new ParcelFileDescriptor.AutoCloseOutputStream(descriptor),65536);
        }catch(IOException|RuntimeException error){descriptor.close();throw error;}
    }
    OutputStream output(){return out;}
    synchronized void commit()throws IOException{
        if(discarded)throw new InterruptedIOException();
        out.close();out=null;
        if(temporaryGrant && !pending.edit().remove(key).commit())throw new IOException();
        committed=true;release();
    }
    synchronized void discard(){
        if(committed || discarded)return;
        discarded=true;
        if(out!=null)try{out.close();}catch(Exception ignored){}
        try{DocumentsContract.deleteDocument(resolver,uri);}
        catch(Exception ignored){}
        release();
    }
    private void release(){
        if(!temporaryGrant)return;
        pending.edit().remove(key).commit();
        try{resolver.releasePersistableUriPermission(uri,RIGHTS);}catch(Exception ignored){}
        temporaryGrant=false;
    }
}
