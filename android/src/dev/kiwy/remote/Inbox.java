package dev.kiwy.remote;

import android.content.*;
import android.database.Cursor;
import android.net.Uri;
import android.provider.DocumentsContract;
import android.provider.DocumentsContract.Document;
import java.io.*;
import java.util.Map;

/** Android's system folder grant is granted by the user, scoped in Kiwy to a
 * single account, tailnet and host. Never assume a provider exposes a disk path. */
final class Inbox {
    private final ContentResolver resolver;
    private final SharedPreferences prefs;
    private final String key;
    private static final String PREFIX="inbox/";
    private static final int ACCESS=Intent.FLAG_GRANT_READ_URI_PERMISSION|Intent.FLAG_GRANT_WRITE_URI_PERMISSION;

    Inbox(Context context,SharedPreferences prefs,String scope,String origin){
        resolver=context.getContentResolver();this.prefs=prefs;
        key=PREFIX+Uri.encode(scope)+"/"+Uri.encode(origin);
    }
    private Uri stored(){
        String raw=prefs.getString(key,null);
        return raw==null?null:Uri.parse(raw);
    }
    boolean configured(){return prefs.contains(key);}
    String location(){return prefs.getString("label/"+key,"Preguntar cada vez");}
    private static Uri root(Uri tree){
        return DocumentsContract.buildDocumentUriUsingTree(tree,DocumentsContract.getTreeDocumentId(tree));
    }
    void choose(Intent result)throws IOException{
        Uri tree=result.getData();
        int flags=result.getFlags();
        if(tree==null || !"content".equals(tree.getScheme()) || !DocumentsContract.isTreeUri(tree) ||
           (flags&ACCESS)!=ACCESS || (flags&Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)==0)
            throw new IOException("El proveedor no permite guardar el acceso. Elige otra carpeta o usa Preguntar cada vez.");
        String label;
        try(Cursor c=resolver.query(root(tree),new String[]{Document.COLUMN_DISPLAY_NAME,Document.COLUMN_FLAGS},null,null,null)){
            if(c==null || !c.moveToFirst() || c.isNull(0) || (c.getInt(1)&Document.FLAG_DIR_SUPPORTS_CREATE)==0)
                throw new IOException("Elige una carpeta en la que puedas crear archivos.");
            label=c.getString(0);
        }
        if("com.android.externalstorage.documents".equals(tree.getAuthority())){
            String id=DocumentsContract.getTreeDocumentId(tree);
            label=id.startsWith("primary:")?"Almacenamiento interno / "+id.substring(8):id;
        }
        Uri previous=stored();
        resolver.takePersistableUriPermission(tree,ACCESS);
        prefs.edit().putString(key,tree.toString()).putString("label/"+key,label).apply();
        releaseIfUnused(previous);
    }
    void forget(){
        Uri previous=stored();
        prefs.edit().remove(key).remove("label/"+key).apply();
        releaseIfUnused(previous);
    }
    private void releaseIfUnused(Uri previous){
        if(previous==null)return;
        for(Map.Entry<String,?> entry:prefs.getAll().entrySet())
            if(entry.getKey().startsWith(PREFIX) && previous.toString().equals(entry.getValue()))return;
        try{resolver.releasePersistableUriPermission(previous,ACCESS);}catch(SecurityException ignored){}
    }
    Intent open(){
        Uri tree=stored();
        if(tree==null)return null;
        return new Intent(Intent.ACTION_VIEW).setDataAndType(root(tree),Document.MIME_TYPE_DIR)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
    }
    String save(Host target,IncomingFile file,File verified)throws IOException{
        Uri tree=stored();
        if(tree==null)throw new IOException("Vuelve a elegir la carpeta de recepción.");
        Uri created;
        try{
            created=DocumentsContract.createDocument(resolver,root(tree),"application/octet-stream",file.name);
        }catch(SecurityException|FileNotFoundException|IllegalArgumentException e){
            throw new IOException("No hay acceso a la carpeta. Elige otra desde Pasar datos.",e);
        }
        if(created==null)throw new IOException("No se pudo crear un archivo nuevo. Elige otra carpeta en Pasar datos.");
        target.publish(file,verified,created);
        return target.displayName(created);
    }
}
