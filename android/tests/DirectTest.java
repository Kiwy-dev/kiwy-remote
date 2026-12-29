package dev.kiwy.remote;

import java.io.*;
import java.nio.file.Files;
import java.util.*;
import java.util.zip.*;

final class DirectTest {
    private interface Op {void run()throws Exception;}
    private static void rejects(Op fn)throws Exception{
        try{fn.run();throw new AssertionError("Invalid Direct input accepted");}
        catch(IllegalArgumentException|IOException expected){}
    }
    private static String raw(byte[] data,boolean deflated)throws IOException{
        ByteArrayOutputStream bytes=new ByteArrayOutputStream();
        Deflater zip=new Deflater(6,deflated);
        try(DeflaterOutputStream out=new DeflaterOutputStream(bytes,zip)){out.write(data);}
        finally{zip.end();}
        return "K1O.1800000300."+Base64.getUrlEncoder().withoutPadding().encodeToString(bytes.toByteArray());
    }
    public static void main(String[] args)throws Exception{
        String array="{\"t\":\"batchAccept\",\"ids\":[\"one\",\"two\"]}";
        assert !DirectCode.flat(array) && DirectCode.shape(array,true);
        for(String invalid:new String[]{"{\"ids\":[[]]}","{\"ids\":[{}]}","{\"a\":[],\"b\":[]}","{\"ids\":[}","[{}]","{}"})
            assert !DirectCode.shape(invalid,true);
        Map<DirectFile,String> proposed=new LinkedHashMap<>();
        DirectFile first=DirectFile.stream(DirectCode.id(),"first.pdf",30);
        DirectFile skipped=DirectFile.stream(DirectCode.id(),"second.pdf",10);
        DirectFile last=DirectFile.stream(DirectCode.id(),"last.pdf",DirectFile.STREAM_LIMIT);
        proposed.put(first,"first");rejects(()->new DirectBatch<>(proposed));
        proposed.put(skipped,"skipped");proposed.put(last,"last");
        DirectBatch<String> group=new DirectBatch<>(proposed);
        assert group.id.matches("[0-9a-f]{32}") && group.items().size()==3;
        rejects(()->group.accept(List.of()));
        rejects(()->group.accept(List.of(first.id,first.id)));
        rejects(()->group.accept(List.of(first.id,group.id)));
        rejects(()->group.accept(List.of(DirectCode.id())));
        group.accept(List.of(last.id,first.id));
        rejects(()->group.accept(List.of(skipped.id)));
        assert group.current()==last && group.source().equals("last") && group.selected()==2;
        rejects(()->group.markSaved(first.id));
        assert group.saved()==0 && !group.markSaved(last.id);
        assert group.current()==first && group.source().equals("first");
        rejects(()->group.markSaved(last.id));
        assert group.markSaved(first.id) && group.saved()==2;
        rejects(()->group.markSaved(first.id));
        while(proposed.size()<DirectBatch.MAX)proposed.put(DirectFile.stream(DirectCode.id(),"same.pdf",1),"file");
        assert new DirectBatch<>(proposed).items().size()==50;
        proposed.put(DirectFile.stream(DirectCode.id(),"too-many.pdf",1),"extra");
        rejects(()->new DirectBatch<>(proposed));
        System.out.println("Direct batch metadata, limits, selection, duplicate rejection and save ordering passed");
        long now=1800000000;
        String app="m=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n";
        String hash="a=fingerprint:sha-256 "+"0A:".repeat(31)+"0B\r\n";
        String route="a=candidate:832 1 udp 2100000000 192.0.2.13 61245 typ host generation 0\r\n";
        String sdp="v=0\r\n"+app+hash+route;
        assert !DirectCode.usableSnapshot(sdp,false);
        assert DirectCode.usableSnapshot(sdp,true);
        assert DirectCode.usableSnapshot(sdp.replace("typ host","typ srflx"),false);
        assert !DirectCode.usableSnapshot("v=0\r\n"+app+hash,true);
        assert !DirectCode.usableSnapshot(null,true);
        assert !DirectCode.usableSnapshot(sdp.replace(" udp "," tcp "),true);
        assert !DirectCode.usableSnapshot(sdp.replace("61245","0"),true);
        assert !DirectCode.usableSnapshot(sdp+route.replace("typ host","typ relay"),true);
        DirectCode invite=DirectCode.create(sdp,null,now);
        assert invite.code.startsWith("K1O.1800000300.");
        assert DirectCode.parse(" \n"+invite.code+"\r",null,now).sdp.equals(sdp);
        DirectCode reply=DirectCode.create(sdp,invite,now+12);
        assert DirectCode.parse(reply.code,invite,now+20).sdp.equals(sdp);
        assert DirectCode.compare("K1O.example","K1A.example").equals("0297 EA3C 65A0 B3CF 3989");
        assert DirectCode.compare(invite.code,reply.code).matches("[0-9A-F]{4}( [0-9A-F]{4}){4}");
        rejects(()->DirectCode.parse(invite.code,null,now+300));
        rejects(()->DirectCode.parse(invite.code,null,now-61));
        rejects(()->DirectCode.parse(reply.code,null,now));
        rejects(()->DirectCode.parse(reply.code.replace("1800000300","1800000301"),invite,now));
        rejects(()->DirectCode.parse(reply.code,DirectCode.create(sdp.replace("61245","61244"),null,now),now));
        rejects(()->DirectCode.parse(invite.code+"=",null,now));
        rejects(()->DirectCode.parse(invite.code+"A".repeat(24576),null,now));
        rejects(()->DirectCode.parse("https://example.invalid",null,now));
        rejects(()->DirectCode.parse(raw(new byte[65536],true),null,now));
        rejects(()->DirectCode.parse(raw(sdp.getBytes(),false),null,now));
        rejects(()->DirectCode.parse(raw(new byte[]{-127,-2,-1},true),null,now));
        for(String bad:new String[]{sdp+"\0",sdp+app,sdp+"m=audio 9\r\n",sdp.replace(hash,""),
            sdp.replace(route,""),sdp.replace("typ host","typ relay"),sdp.replace("v=0","v=3"),sdp.replace("sha-256","sha-1")})
            rejects(()->DirectCode.validate(bad));
        for(String bad:new String[]{"..","../a","a\\c"," B","a/one","COM2.bin","foo.","c:dir","a\u202Eexe.txt","a\n",""}){
            assert !DirectFile.safe(bad);
        }
        assert DirectCode.flat("{\"t\":\"file\",\"name\":\"[{}]\",\"size\":123}");
        assert !DirectCode.flat("[{}]");
        assert !DirectCode.flat("{\"obj\":{}}");
        assert !DirectCode.flat("{}{}");
        String id=DirectCode.id(),sha=DirectCode.hash("data");
        rejects(()->new DirectFile(id,"ok.pdf",0,sha));
        rejects(()->new DirectFile(id,"ok.pdf",DirectFile.LIMIT+1,sha));
        rejects(()->new DirectFile("01","ok.pdf",128,sha));
        rejects(()->new DirectFile(id,"ok.pdf",128,"1"));
        File cache=Files.createTempDirectory("direct-test").toFile();
        File stale=new File(cache,"kiwy-direct-stale.part"),path=new File(cache,"direct.bin");
        try{
            assert stale.createNewFile() && path.createNewFile();
            DirectFile.coldStart(cache);
            assert !stale.exists() && path.exists();
            for(int length:new int[]{1,2,3,DirectFile.CHUNK,DirectFile.CHUNK*DirectFile.WINDOW+5,DirectFile.LIMIT}){
                byte[] data=new byte[length];new Random(11).nextBytes(data);
                DirectFile f=DirectFile.stage("fichéro.bin",new ByteArrayInputStream(data),path);
                DirectFile.Receiver copy=new DirectFile.Receiver(f);
                try(OutputStream sink=OutputStream.nullOutputStream()){
                    for(int n=0;n<f.total;n++)assert copy.append(sink,n,f.read(path,n))==(n==f.total-1);
                }
            }
            DirectFile small=DirectFile.stage("ok.bin",new ByteArrayInputStream(new byte[]{1}),path);
            OutputStream sink=OutputStream.nullOutputStream();
            rejects(()->new DirectFile.Receiver(small).append(sink,1,"AQ=="));
            rejects(()->new DirectFile.Receiver(small).append(sink,0,"Ag=="));
            rejects(()->new DirectFile.Receiver(small).append(sink,0,"AQ"));
            rejects(()->new DirectFile.Receiver(small).append(sink,0,"%%%%"));
        }finally{path.delete();stale.delete();cache.delete();}
        System.out.println("Direct · codes, expiry, fingerprint, SDP limits, safe names, SHA-256, 25 MiB and stale cache cleanup passed");
    }
}
