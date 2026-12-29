package dev.kiwy.remote;

import java.io.*;

final class IncomingFile {
    final String token,name;
    final long bytes;
    IncomingFile(String id,String filename,long size){
        if(!id.matches("(?i)[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}") || size<=0 ||
           filename.trim().isEmpty() || filename.equals(".") || filename.equals("..") || filename.length()>255 ||
           filename.matches("(?s).*[\\p{Cc}\\p{Cf}/\\\\].*"))throw new IllegalArgumentException();
        token=id;name=filename;bytes=size;
    }
    File stage(InputStream in,File directory)throws IOException{
        if(directory.getUsableSpace()<bytes)throw new IOException("No hay espacio para verificar el archivo.");
        File temp=File.createTempFile("kiwy-in-", ".partial",directory);
        try{
            try(OutputStream out=new FileOutputStream(temp)){copy(in,out);}
            return temp;
        }catch(IOException|RuntimeException e){temp.delete();throw e;}
    }
    void copy(InputStream in,OutputStream out)throws IOException{
        long left=bytes;
        byte[] data=new byte[65536];
        while(left>0){
            TransferBatch.checkCancelled();
            int n=in.read(data,0,(int)Math.min(left,data.length));
            if(n<0)throw new EOFException("Descarga incompleta");
            out.write(data,0,n);left-=n;
        }
        if(in.read()!=-1)throw new IOException("El archivo cambió durante la transferencia.");
    }
}
