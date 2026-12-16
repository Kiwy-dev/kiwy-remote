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
        System.out.println("Streaming, file names, lengths and transfer token checks passed");
    }
}
