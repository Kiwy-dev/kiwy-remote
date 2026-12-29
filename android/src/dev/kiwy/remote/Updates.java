package dev.kiwy.remote;

import android.app.*;
import android.content.*;
import android.net.Uri;
import android.widget.Toast;
import java.io.*;
import java.net.*;
import java.security.MessageDigest;
import org.json.*;

final class Updates {
    private boolean busy;

    private void notice(Activity app,String text){
        app.runOnUiThread(()->{
            if(!app.isFinishing() && !app.isDestroyed())Toast.makeText(app,text,Toast.LENGTH_LONG).show();
        });
    }
    void check(Activity app,boolean manual){
        if(busy)return;
        String asset=ReleaseChannel.asset(app.getPackageName());
        if(asset==null){if(manual)notice(app,"Edición sin canal de actualizaciones.");return;}
        busy=true;
        if(manual)notice(app,"Buscando actualizaciones en GitHub…");
        new Thread(()->{
            try{
                HttpURLConnection c=(HttpURLConnection)new URL("https://api.github.com/repos/"+ReleaseChannel.REPO+"/releases?per_page=100").openConnection();
                c.setUseCaches(false);
                c.setConnectTimeout(8000);c.setReadTimeout(10000);
                c.setRequestProperty("User-Agent","KiwyRemote-Android");
                StringBuilder json=new StringBuilder();
                try(BufferedReader reader=new BufferedReader(new InputStreamReader(c.getInputStream(),"UTF-8"))){
                    String line;
                    while((line=reader.readLine())!=null)json.append(line);
                }finally{c.disconnect();}
                String current=app.getPackageManager().getPackageInfo(app.getPackageName(),0).versionName;
                JSONArray releases=new JSONArray(json.toString());
                for(int i=0;i<releases.length();i++){
                    JSONObject r=releases.getJSONObject(i);
                    String tag=r.optString("tag_name");
                    if(!ReleaseChannel.newer(tag,r.optString("name"),current))continue;
                    JSONArray assets=r.getJSONArray("assets");
                    for(int j=0;j<assets.length();j++){
                        JSONObject a=assets.getJSONObject(j);
                        String url=a.optString("browser_download_url");
                        String hash=a.optString("digest");
                        if(!ReleaseChannel.matches(tag,asset,url,hash))continue;
                        app.runOnUiThread(()->{
                            if(app.isDestroyed() || app.isFinishing() || !app.hasWindowFocus())return;
                            new AlertDialog.Builder(app).setTitle("Actualización de Kiwy Remote").setMessage(r.optString("name")+"\n¿Descargar la APK y comprobarla antes de instalar?")
                                .setPositiveButton("Descargar",(d,k)->download(app,url,hash)).setNegativeButton("Después",null).show();
                        });
                        return;
                    }
                }
                if(manual)notice(app,"No hay una versión más reciente para Android.");
            }catch(Exception e){if(manual)notice(app,"No se pudo consultar GitHub.");}
            finally{app.runOnUiThread(()->busy=false);}
        },"KiwyReleases").start();
    }
    private void download(Activity app,String url,String hash){
        if(busy)return;
        busy=true;
        new Thread(()->{
            DownloadManager dm=app.getSystemService(DownloadManager.class);
            long id=-1;
            try{
                notice(app,"Descargando la actualización…");
                id=dm.enqueue(new DownloadManager.Request(Uri.parse(url)).setTitle("Kiwy Remote · Actualización")
                    .setMimeType("application/vnd.android.package-archive"));
                Uri file=null;
                for(int i=0;i<300 && file==null;i++){
                    Thread.sleep(1000);
                    file=dm.getUriForDownloadedFile(id);
                    try(android.database.Cursor rows=dm.query(new DownloadManager.Query().setFilterById(id))){
                        if(!rows.moveToFirst() || rows.getInt(rows.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS))==DownloadManager.STATUS_FAILED)throw new IOException();
                    }
                }
                if(file==null)throw new IOException();
                notice(app,"Verificando la descarga…");
                MessageDigest digest=MessageDigest.getInstance("SHA-256");
                try(InputStream in=app.getContentResolver().openInputStream(file)){
                    byte[] buf=new byte[65536];int n;
                    while((n=in.read(buf))!=-1)digest.update(buf,0,n);
                }
                StringBuilder actual=new StringBuilder("sha256:");
                for(byte b:digest.digest())actual.append(String.format("%02x",b&255));
                if(!hash.contentEquals(actual))throw new IOException();
                Intent install=new Intent(Intent.ACTION_VIEW).setDataAndType(file,"application/vnd.android.package-archive")
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                app.runOnUiThread(()->{
                    if(!app.isDestroyed() && !app.isFinishing())try{app.startActivity(install);}
                    catch(RuntimeException e){notice(app,"Android no pudo abrir el instalador.");}
                });
            }catch(Exception error){
                if(id>=0)dm.remove(id);
                notice(app,"No se pudo descargar o verificar la APK.");
            }finally{app.runOnUiThread(()->busy=false);}
        },"KiwyDownload").start();
    }
}
