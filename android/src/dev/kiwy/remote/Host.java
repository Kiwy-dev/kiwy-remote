package dev.kiwy.remote;

import android.content.*;
import android.database.Cursor;
import android.net.Uri;
import android.provider.OpenableColumns;
import android.security.keystore.*;
import android.util.Base64;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.util.Locale;
import javax.crypto.*;
import javax.crypto.spec.GCMParameterSpec;
import javax.net.ssl.HttpsURLConnection;
import org.json.*;

final class Host {
    static final class Expired extends IOException {
        Expired(){super("La sesión terminó. Vuelve a iniciar sesión.");}
    }
    final String origin;
    private final SharedPreferences prefs;
    private final Context context;
    private volatile String cookie;
    private static final String ALIAS = "KiwySessionV1";

    Host(Context c, String address) {
        context = c.getApplicationContext();
        prefs = context.getSharedPreferences("kiwy", Context.MODE_PRIVATE);
        origin = Address.normalize(address,prefs.getString("last",null));
        String saved = prefs.getString(origin,null);
        if (saved!=null) {
            try { cookie = protect(saved,false); }
            catch (Exception ignored) { forget(); }
        }
    }

    private String protect(String data, boolean save) throws Exception {
        KeyStore store = KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        if (!store.containsAlias(ALIAS)) {
            KeyGenerator gen = KeyGenerator.getInstance("AES","AndroidKeyStore");
            gen.init(new KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT|KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build());
            gen.generateKey();
        }
        Cipher box = Cipher.getInstance("AES/GCM/NoPadding");
        java.security.Key key = store.getKey(ALIAS, null);
        byte[] aad = origin.getBytes(StandardCharsets.UTF_8);
        if (save) {
            box.init(Cipher.ENCRYPT_MODE,key);
            box.updateAAD(aad);
            return Base64.encodeToString(box.getIV(),Base64.NO_WRAP)+"."+
                   Base64.encodeToString(box.doFinal(data.getBytes(StandardCharsets.UTF_8)),Base64.NO_WRAP);
        }
        String[] parts = data.split("[.]");
        box.init(Cipher.DECRYPT_MODE,key,new GCMParameterSpec(128,Base64.decode(parts[0],Base64.NO_WRAP)));
        box.updateAAD(aad);
        return new String(box.doFinal(Base64.decode(parts[1],Base64.NO_WRAP)),StandardCharsets.UTF_8);
    }

    void forgetSaved(){prefs.edit().remove(origin).apply();}
    boolean savedSession(){return cookie!=null && prefs.contains(origin);}
    void forget() { cookie=null; prefs.edit().remove(origin).apply(); }
    JSONObject get(String route)throws Exception { return call(route,"GET",null,null); }
    JSONObject post(String route,JSONObject body)throws Exception { return call(route,"POST",body,null); }
    JSONObject upload(Uri source)throws Exception { return call("/api/files/upload","POST",null,source); }
    JSONObject uploadFolder(Uri tree)throws Exception{
        File zip=File.createTempFile("Kiwy-",".zip",context.getCacheDir());
        try{
            new FolderZip(context.getContentResolver(),tree).create(zip);
            TransferBatch.checkCancelled();return upload(Uri.fromFile(zip));
        }finally{zip.delete();}
    }
    void disconnect(String id)throws Exception {
        call("/api/sessions/"+URLEncoder.encode(id,"UTF-8"),"DELETE",null,null);
    }
    File download(IncomingFile file)throws Exception{
        HttpsURLConnection conn=(HttpsURLConnection)new URL(origin+"/api/files/download?token="+file.token).openConnection();
        conn.setInstanceFollowRedirects(false);conn.setUseCaches(false);
        conn.setConnectTimeout(10000);conn.setReadTimeout(30000);
        conn.setRequestProperty("Origin",origin);
        conn.setRequestProperty("Accept-Encoding","identity");
        conn.setRequestProperty("User-Agent","KiwyAndroid/0.20");
        if(cookie!=null)conn.setRequestProperty("Cookie",cookie);
        try{
            int code=conn.getResponseCode();
            if(code==401){forget();throw new Expired();}
            if(code!=200 || conn.getContentLengthLong()!=file.bytes)
                throw new IOException("El archivo cambió o caducó. Vuelve a copiarlo en la computadora.");
            File staged=null;
            try(InputStream in=conn.getInputStream()){
                staged=file.stage(in,context.getCacheDir());
                return staged;
            }catch(Exception e){if(staged!=null)staged.delete();throw e;}
        }finally{conn.disconnect();}
    }
    // Only called on a fresh ACTION_CREATE_DOCUMENT result. Existing documents
    // are never opened by this path; refuse providers that cannot report size.
    void publish(IncomingFile file,File staged,Uri target)throws IOException{
        ContentResolver resolver=context.getContentResolver();
        if(!android.provider.DocumentsContract.isDocumentUri(context,target))
            throw new IOException("Elige un proveedor de documentos compatible.");
        try(Cursor meta=resolver.query(target,new String[]{OpenableColumns.SIZE},null,null,null)){
            if(meta==null || !meta.moveToFirst() || meta.isNull(0) || meta.getLong(0)!=0)
                throw new IOException("Elige un destino nuevo que permita comprobar el tamaño.");
        }
        try(InputStream source=new FileInputStream(staged);OutputStream out=resolver.openOutputStream(target,"w")){
            if(out==null)throw new IOException("No se puede guardar aquí.");
            file.copy(source,out);
        }catch(Exception e){
            boolean removed=false;
            try{removed=android.provider.DocumentsContract.deleteDocument(resolver,target);}
            catch(Exception ignored){}
            throw new IOException(removed?"No se completó el guardado. Se retiró el archivo parcial.":
                "El proveedor no retiró el archivo incompleto. Elimínalo antes de reintentar.",e);
        }
    }
    String displayName(Uri uri){
        try(Cursor row=context.getContentResolver().query(uri,new String[]{OpenableColumns.DISPLAY_NAME},null,null,null)){
            if(row!=null && row.moveToFirst() && !row.isNull(0))return row.getString(0);
        }catch(RuntimeException ignored){}
        return "Archivo";
    }
    private JSONObject call(String route,String method,JSONObject body,Uri upload)throws Exception {
        HttpsURLConnection conn = (HttpsURLConnection)new URL(origin+route).openConnection();
        conn.setInstanceFollowRedirects(false);
        boolean pairing=route.equals("/kiwy/me") || route.equals("/kiwy/login");
        conn.setConnectTimeout(pairing?7000:10000); conn.setReadTimeout(pairing?10000:25000);
        conn.setUseCaches(false); conn.setRequestMethod(method);
        conn.setRequestProperty("Origin",origin);
        conn.setRequestProperty("User-Agent","KiwyAndroid/0.20");
        if(cookie!=null) conn.setRequestProperty("Cookie",cookie);
        try {
            if (upload!=null) {
                ContentResolver resolver=context.getContentResolver();
                String filename="archivo"; long size=-1;
                if("file".equals(upload.getScheme())){
                    File zip=new File(upload.getPath()).getCanonicalFile();
                    if(!zip.getParentFile().equals(context.getCacheDir().getCanonicalFile()) ||
                        !zip.getName().matches("Kiwy-[0-9]+[.]zip"))throw new IOException("ZIP no válido.");
                    filename="Carpeta.zip";size=zip.length();
                }else try(Cursor row=resolver.query(upload,new String[]{OpenableColumns.DISPLAY_NAME,OpenableColumns.SIZE},null,null,null)){
                    if(row!=null && row.moveToFirst()){
                        if(!row.isNull(0)) filename=row.getString(0);
                        if(!row.isNull(1)) size=row.getLong(1);
                    }
                }
                if(size<0) throw new IOException("Descarga el archivo al teléfono antes de enviarlo.");
                conn.setRequestProperty("X-Filename",Uri.encode(filename));
                conn.setRequestProperty("X-Destination","downloads");
                conn.setRequestProperty("Content-Type","application/octet-stream");
                conn.setDoOutput(true); conn.setFixedLengthStreamingMode(size);
                try(InputStream input=resolver.openInputStream(upload);OutputStream output=conn.getOutputStream()){
                    if(input==null)throw new IOException("No se pudo leer el archivo.");
                    byte[] buffer=new byte[65536]; int n;
                    while((n=input.read(buffer))!=-1){TransferBatch.checkCancelled();output.write(buffer,0,n);}
                }
            }else if(body!=null) {
                conn.setRequestProperty("Content-Type","application/json");
                conn.setDoOutput(true);
                byte[] bytes=body.toString().getBytes(StandardCharsets.UTF_8);
                conn.setFixedLengthStreamingMode(bytes.length);
                try(OutputStream out=conn.getOutputStream()){out.write(bytes);}
            }
            int status=conn.getResponseCode();
            StringBuilder response=new StringBuilder();
            try(InputStream stream=status>=400?conn.getErrorStream():conn.getInputStream()){
                if(stream!=null){
                    BufferedReader reader=new BufferedReader(new InputStreamReader(stream,StandardCharsets.UTF_8));
                    char[] buffer=new char[8192]; int n;
                    while((n=reader.read(buffer))!=-1){
                        if(response.length()+n>12587008)throw new IOException("Respuesta demasiado grande.");
                        response.append(buffer,0,n);
                    }
                }
            }
            if(status==401){forget();throw new Expired();}
            if(status==403 && route.startsWith("/kiwy/")){
                forget();
                throw new IOException("Sin permiso. En la computadora abre Compartir y autoriza este teléfono. Después toca Reintentar.");
            }
            if(status>=200 && status<300 && route.equals("/kiwy/logout"))forget();
            if(status<200 || status>=300) {
                String error="No se pudo conectar. Revisa Tailscale y Kiwy Remote en el equipo.";
                try{error=new JSONObject(response.toString()).optString("error",error);}catch(JSONException ignored){}
                throw new IOException(error);
            }
            JSONObject result=response.length()==0?new JSONObject():new JSONObject(response.toString());
            if(route.equals("/kiwy/me") || route.equals("/kiwy/login") || route.equals("/kiwy/favorite")){
                if(!(result.opt("authenticated") instanceof Boolean) || result.optBoolean("local",true))
                    throw new IOException("No se encontró un anfitrión Kiwy Remote compatible.");
                if(result.optBoolean("authenticated")){
                    JSONArray rows=result.optJSONArray("devices");
                    JSONObject self=null;
                    if(rows!=null)for(int i=0;i<rows.length();i++){
                        JSONObject item=rows.optJSONObject(i);
                        if(item!=null && item.optBoolean("host"))self=item;
                    }
                    if(self==null || self.optString("id").isEmpty() || result.optString("login").isEmpty() ||
                       result.optString("tailnet").isEmpty() || !origin.equals(result.optString("url")))
                        throw new IOException("El anfitrión no pudo confirmar su identidad y su enlace.");
                }else if(route.equals("/kiwy/me"))forget();
            }
            if(route.equals("/kiwy/login")){
                String raw=conn.getHeaderField("Set-Cookie");
                if(raw==null || !raw.startsWith("__Host-kiwy=") || !result.optBoolean("authenticated"))
                    throw new IOException("El anfitrión no confirmó tu sesión.");
                forget();
                cookie=raw.split(";",2)[0];
                if(body.optBoolean("remember") && result.optBoolean("canRemember",!result.optBoolean("temporaryHost"))){
                    try{
                        String encrypted=protect(cookie,true);
                        if(!prefs.edit().putString(origin,encrypted).commit())prefs.edit().remove(origin).apply();
                    }catch(Exception unavailable){
                        // Keep this session in memory only if Android Keystore is unavailable.
                        prefs.edit().remove(origin).apply();
                    }
                }
            }
            return result;
        }finally{conn.disconnect();}
    }
}
