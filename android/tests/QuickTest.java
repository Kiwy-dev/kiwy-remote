package dev.kiwy.remote;

import java.io.*;
import java.util.*;

/** Exercises Java wire formats with a bounded heap and no device, sockets or credentials. */
final class QuickTest {
    private interface Op { void run()throws IOException; }
    private static void rejects(Op op)throws IOException{
        try{op.run();throw new AssertionError("Invalid input was accepted");}
        catch(IllegalArgumentException|IllegalStateException|IOException expected){}
    }
    static final class SyntheticInput extends InputStream {
        long remaining;
        SyntheticInput(long n){remaining=n;}
        public int read(){if(remaining==0)return -1;remaining--;return 255;}
        public int read(byte[] buffer,int offset,int length){
            if(remaining==0)return -1;
            int count=(int)Math.min(length,remaining);Arrays.fill(buffer,offset,offset+count,(byte)255);
            remaining-=count;return count;
        }
    }
    public static void main(String[] args)throws Exception{
        String tag=DirectCode.hash("kiwy-quick-v2:"+"0".repeat(63)+"f");
        String id=QuickProfile.number(tag);
        assert id.equals("086665399748");
        assert QuickProfile.group(id).equals("0866 6539 9748");
        assert QuickProfile.destination("0866 6539 9748",null).equals(id);
        assert QuickProfile.destination("0866-6539-9748","111111111111").equals(id);
        assert QuickProfile.destination("0866\u202f6539\u00a09748",null).equals(id);
        rejects(()->QuickProfile.destination("0866 6539 9748",id));
        for(String invalid:new String[]{"","12345","0000111122223","00001111222X","0000/1111/2222","0000\n1111 2222"})
            rejects(()->QuickProfile.destination(invalid,null));
        QuickProfile p=new QuickProfile(id,tag,"Prueba","android");p.alias="Oficina";assert p.title().equals("Oficina");
        rejects(()->new QuickProfile("086665399747",tag,"Prueba","android"));
        rejects(()->new QuickProfile(id,tag,"n\u202Etxt","android"));
        rejects(()->new QuickProfile(id,tag,"Prueba","other"));
        assert QuickProfile.origin(" HTTPS://ExAmple.org:443/ ").equals("https://example.org");
        assert QuickProfile.origin("https://example.org:9000").equals("https://example.org:9000");
        for(String s:new String[]{"","http://example.org","https://example.org:0","https://x:65536","https://x:","https://x/path",
            "https://x#part","https://x?a=3","https://user@example.org","wss://example.org"})rejects(()->QuickProfile.origin(s));
        long cap=300000000000L;
        DirectFile max=DirectFile.stream(DirectCode.id(),"big.bin",cap);
        assert (long)(max.total-1)*max.chunk+max.length(max.total-1)==cap;
        assert max.length(2_000_000)==36864 && max.chunk==36864 && max.total>8_000_000;
        rejects(()->DirectFile.stream(DirectCode.id(),"big.bin",cap+1));
        rejects(()->DirectFile.stream(DirectCode.id(),"big.bin",0));
        rejects(()->max.length(max.total));
        assert max.chunk*4/3*DirectFile.WINDOW<1048576;
        for(long size:new long[]{1L,2L,3L,36864,36865,64L*1024*1024+7}){
            DirectFile file=DirectFile.stream(DirectCode.id(),"video.bin",size);
            DirectFile.Receiver sink=new DirectFile.Receiver(file);DirectFile.Sender src=new DirectFile.Sender(file);
            try(DataInputStream input=new DataInputStream(new SyntheticInput(file.size))){
                for(int n=0;n<file.total;n++){
                    String text=src.read(input,n);
                    assert text.length()<=49152;
                    boolean complete=sink.append(OutputStream.nullOutputStream(),n,text);
                    assert complete==(n==file.total-1);
                }
                sink.verify(src.digest());
            }
        }
        DirectFile shortFile=DirectFile.stream(DirectCode.id(),"a.bin",2);
        rejects(()->new DirectFile.Sender(shortFile).read(new DataInputStream(new SyntheticInput(1)),0));
        rejects(()->new DirectFile.Sender(shortFile).read(new DataInputStream(new SyntheticInput(3)),0));
        DirectFile.Receiver receiver=new DirectFile.Receiver(shortFile);
        rejects(()->receiver.verify(DirectCode.hash("")));
        receiver.append(OutputStream.nullOutputStream(),0,"AQI=");
        rejects(()->receiver.verify(DirectCode.hash("bad")));
        System.out.println("Quick · device ID, HTTPS origins, 300 GB boundaries, 64 MiB stream under 24 MiB heap, truncation, growth and wrong digest passed");
    }
}
