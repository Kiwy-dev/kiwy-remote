package dev.kiwy.remote;

import java.io.*;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import javax.net.ssl.HttpsURLConnection;
import org.json.JSONObject;

final class PairAPI {
    private PairAPI(){}
    static JSONObject json(Object... fields){
        JSONObject j=new JSONObject();
        try{for(int i=0;i<fields.length;i+=2)j.put((String)fields[i],fields[i+1]);}
        catch(org.json.JSONException e){throw new IllegalArgumentException(e);}
        return j;
    }
    static JSONObject request(String host,String path,String key,JSONObject body)throws Exception{
        HttpsURLConnection c=(HttpsURLConnection)URI.create(host+"/v1/"+path).toURL().openConnection();
        try{
            c.setInstanceFollowRedirects(false);c.setUseCaches(false);c.setConnectTimeout(7000);c.setReadTimeout(9000);
            c.setRequestMethod("POST");c.setRequestProperty("Content-Type","application/json");c.setDoOutput(true);
            if(key!=null)c.setRequestProperty("Authorization","Bearer "+key);
            byte[] bytes=body.toString().getBytes(StandardCharsets.UTF_8);c.setFixedLengthStreamingMode(bytes.length);
            try(OutputStream out=c.getOutputStream()){out.write(bytes);}
            int http=c.getResponseCode();
            if(http!=200)throw new IOException(String.valueOf(http));
            try(InputStream input=c.getInputStream();ByteArrayOutputStream out=new ByteArrayOutputStream()){
                byte[] buf=new byte[4096];int n;
                while((n=input.read(buf))!=-1){if(n+out.size()>98304)throw new IOException();out.write(buf,0,n);}
                return new JSONObject(out.toString("UTF-8"));
            }
        }finally{c.disconnect();}
    }
    static void revoke(String host,String key){
        if(key!=null && key.matches("[A-Za-z0-9_-]{43}"))new Thread(()->{
            try{request(host,"close",key,json());}catch(Exception ignored){}
        },"Kiwy-close").start();
    }
}
