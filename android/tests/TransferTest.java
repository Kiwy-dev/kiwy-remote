package dev.kiwy.remote;

import java.io.*;
import java.util.Arrays;

final class TransferTest {
    public static void main(String[] args)throws Exception{
        String token=java.util.UUID.randomUUID().toString();
        byte[] raw=new byte[192073];new java.util.Random(11).nextBytes(raw);
        IncomingFile f=new IncomingFile(token,"Datos y música.zip",raw.length);
        ByteArrayOutputStream out=new ByteArrayOutputStream();
        f.copy(new ByteArrayInputStream(raw),out);
        assert Arrays.equals(out.toByteArray(),raw);
        for(String invalid:new String[]{"..","../hola","x\\f","a\rb","a\u202eexe"}){
            try{new IncomingFile(token,invalid,1);throw new AssertionError();}catch(IllegalArgumentException expected){}
        }
        for(int n:new int[]{raw.length+1,raw.length-1}){
            try{f.copy(new ByteArrayInputStream(Arrays.copyOf(raw,n)),out);throw new AssertionError();}catch(IOException expected){}
        }
        try{new IncomingFile("x&param=y","file",1);throw new AssertionError();}catch(IllegalArgumentException expected){}
        File cache=java.nio.file.Files.createTempDirectory("kiwy-test").toFile();
        try{
            for(int n:new int[]{raw.length/10,raw.length*95/100}){
                try{f.stage(new ByteArrayInputStream(Arrays.copyOf(raw,n)),cache);throw new AssertionError();}
                catch(EOFException expected){}
                assert cache.list().length==0;
            }
            Thread.currentThread().interrupt();
            try{f.stage(new ByteArrayInputStream(raw),cache);throw new AssertionError();}
            catch(InterruptedIOException expected){}finally{Thread.interrupted();}
            assert cache.list().length==0;
            File done=f.stage(new ByteArrayInputStream(raw),cache);
            assert Arrays.equals(java.nio.file.Files.readAllBytes(done.toPath()),raw);
            assert done.delete();
        }finally{assert cache.delete();}
        TransferBatch<Integer> batch=new TransferBatch<>(Arrays.asList(1,2,3));
        java.util.List<Integer> attempts=new java.util.ArrayList<>();
        try{
            batch.submit((item,index,total)->{attempts.add(item);if(index==2)throw new IOException();});
            throw new AssertionError();
        }catch(IOException expected){}
        assert batch.confirmed()==1;
        batch.submit((item,index,total)->attempts.add(item));
        assert attempts.equals(Arrays.asList(1,2,2,3));
        assert batch.confirmed()==3;
        System.out.println("Streaming, file names, lengths and transfer token checks passed");
    }
}
