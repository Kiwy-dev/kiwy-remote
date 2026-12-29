package dev.kiwy.remote;

import java.io.*;
import java.security.MessageDigest;
import java.util.Base64;
import java.util.Locale;

/** A private snapshot prevents a changing provider from replacing the selected data. */
final class DirectFile {
    static final int LIMIT=25*1024*1024,CHUNK=12288,WINDOW=16;
    final String id,name,sha;
    final int size,total;
    DirectFile(String id,String name,long length,String sha){
        if(!id.matches("[0-9a-f]{32}") || !safe(name) || length<=0 || length>LIMIT ||
           !sha.matches("[0-9a-f]{64}"))throw new IllegalArgumentException();
        this.id=id;this.name=name;this.sha=sha;size=(int)length;total=(size+CHUNK-1)/CHUNK;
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
        return Math.min(CHUNK,size-CHUNK*n);
    }
    String read(File file,int n)throws IOException{
        byte[] data=new byte[length(n)];
        try(RandomAccessFile in=new RandomAccessFile(file,"r")){
            in.seek((long)n*CHUNK);in.readFully(data);
        }
        return Base64.getEncoder().encodeToString(data);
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
            if(!file.sha.equals(DirectCode.hex(hash.digest())))throw new IOException();
            return true;
        }
    }
}
