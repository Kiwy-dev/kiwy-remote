package dev.kiwy.remote;

import java.io.*;
import java.security.MessageDigest;
import java.util.Base64;
import java.util.Locale;

/** v1 snapshots are bounded. v2 reads and hashes only the current chunk. */
final class DirectFile {
    static final int LIMIT=25*1024*1024,CHUNK=12288,WINDOW=16;
    final String id,name,sha;
    static final long STREAM_LIMIT=300_000_000_000L;
    static final int STREAM_CHUNK=36864;
    final long size;
    final int total,chunk;
    final boolean streaming;
    DirectFile(String id,String name,long length,String sha){
        this(id,name,length,sha,false);
    }
    static DirectFile stream(String id,String name,long length){return new DirectFile(id,name,length,"",true);}
    private DirectFile(String id,String name,long length,String sha,boolean v2){
        streaming=v2;chunk=v2?STREAM_CHUNK:CHUNK;
        if(!id.matches("[0-9a-f]{32}") || !safe(name) || length<=0 || length>(v2?STREAM_LIMIT:LIMIT) ||
           (!v2 && !sha.matches("[0-9a-f]{64}")))throw new IllegalArgumentException();
        this.id=id;this.name=name;this.sha=sha;size=length;total=(int)((size+chunk-1)/chunk);
    }
    private static boolean pruned;
    // Android may kill the process without delivering any lifecycle callback.
    static synchronized void coldStart(File cache){
        if(pruned)return;
        pruned=true;
        File[] stale=cache.listFiles((dir,name)->name.startsWith("kiwy-direct-") && name.endsWith(".part"));
        if(stale!=null)for(File f:stale)if(f.isFile())f.delete();
    }
    static boolean safe(String name){
        if(name==null || name.isEmpty() || name.length()>200 || !name.trim().equals(name) ||
           name.startsWith(".") || name.endsWith(".") || name.matches("(?s).*[\\p{Cc}\\p{Cf}/\\\\:*?\"<>|].*"))return false;
        String stem=name.split("\\.",2)[0].trim().toLowerCase(Locale.ROOT);
        return !stem.matches("con|prn|aux|nul|com[0-9]|lpt[0-9]");
    }
    static DirectFile stage(String name,InputStream src,File path)throws IOException{
        if(!safe(name))throw new IOException();
        int count=0;MessageDigest hash=DirectCode.digest();byte[] bytes=new byte[65536];
        try(OutputStream out=new FileOutputStream(path)){
            for(int n;(n=src.read(bytes))!=-1;){
                if(Thread.currentThread().isInterrupted() || (count+=n)>LIMIT)throw new IOException();
                out.write(bytes,0,n);hash.update(bytes,0,n);
            }
        }
        return new DirectFile(DirectCode.id(),name,count,DirectCode.hex(hash.digest()));
    }
    int length(int n){
        if(n<0 || n>=total)throw new IllegalArgumentException();
        return (int)Math.min(chunk,size-(long)chunk*n);
    }
    String read(File file,int n)throws IOException{
        if(streaming)throw new IOException();
        byte[] data=new byte[length(n)];
        try(RandomAccessFile in=new RandomAccessFile(file,"r")){
            in.seek((long)n*CHUNK);in.readFully(data);
        }
        return Base64.getEncoder().encodeToString(data);
    }
    static final class Sender {
        private final DirectFile file;
        private final MessageDigest hash=DirectCode.digest();
        private int next;
        private String result;
        Sender(DirectFile file){this.file=file;}
        String read(DataInputStream input,int index)throws IOException{
            if(!file.streaming || index!=next)throw new IOException();
            byte[] bytes=new byte[file.length(index)];
            input.readFully(bytes);
            hash.update(bytes);
            if(++next==file.total){
                if(input.read()!=-1)throw new IOException("El archivo cambió de tamaño.");
                result=DirectCode.hex(hash.digest());
            }
            return Base64.getEncoder().encodeToString(bytes);
        }
        String digest(){if(result==null)throw new IllegalStateException();return result;}
    }
    static final class Receiver {
        final DirectFile file;
        final MessageDigest hash=DirectCode.digest();
        int next;
        Receiver(DirectFile file){this.file=file;}
        boolean append(OutputStream out,int n,String text)throws IOException{
            if(n!=next || text.length()!=4*((file.length(n)+2)/3))throw new IOException();
            byte[] data=Base64.getDecoder().decode(text);
            if(data.length!=file.length(n) || !Base64.getEncoder().encodeToString(data).equals(text))throw new IOException();
            out.write(data);hash.update(data);next++;
            if(next!=file.total)return false;
            if(!file.streaming)verify(file.sha);
            return true;
        }
        void verify(String expected)throws IOException{
            if(next!=file.total || !expected.matches("[0-9a-f]{64}") || !expected.equals(DirectCode.hex(hash.digest())))
                throw new IOException("No coincide la integridad.");
        }
    }
}
