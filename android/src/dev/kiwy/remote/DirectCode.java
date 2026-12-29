package dev.kiwy.remote;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.security.SecureRandom;
import java.util.Base64;
import java.util.Locale;
import java.util.zip.DataFormatException;
import java.util.zip.Deflater;
import java.util.zip.Inflater;

/** Desktop-compatible invitation and answer. Never save either string. */
final class DirectCode {
    // One stalled interface must not discard routes discovered on another.
    // Export a single snapshot. There is no service to deliver late candidates.
    static final int PUBLIC_PROBE_MS=500, GATHER_BUDGET_MS=5000;
    static boolean usableSnapshot(String sdp,boolean allowLocal){
        if(sdp==null || sdp.length()>65536)return false;
        boolean found=false;
        for(String line:sdp.split("\\r?\\n")){
            if(!line.startsWith("a=candidate:"))continue;
            String[] fields=line.toLowerCase(Locale.ROOT).split("\\s+");
            if(fields.length<8 || !"typ".equals(fields[6]) || "relay".equals(fields[7]))return false;
            if(!"1".equals(fields[1]) || !"udp".equals(fields[2]) ||
               "0.0.0.0".equals(fields[4]) || "::".equals(fields[4]))continue;
            try{
                int port=Integer.parseInt(fields[5]);
                if(port<1 || port>65535)continue;
            }catch(NumberFormatException bad){continue;}
            if("srflx".equals(fields[7]) || allowLocal && "host".equals(fields[7]))found=true;
        }
        return found;
    }
    static final int MAX=24576,SDP_MAX=32768;
    static final String LABEL="kiwy-direct-v1",STUN="stun:stun.cloudflare.com:3478";
    final String code,sdp;
    final long expires;
    private DirectCode(String value,String session,long until){code=value;sdp=session;expires=until;}
    static long now(){return System.currentTimeMillis()/1000;}
    static MessageDigest digest(){
        try{return MessageDigest.getInstance("SHA-256");}
        catch(NoSuchAlgorithmException impossible){throw new IllegalStateException(impossible);}
    }
    static String hex(byte[] value){
        StringBuilder out=new StringBuilder(value.length*2);
        for(byte b:value)out.append(Character.forDigit((b&255)>>>4,16)).append(Character.forDigit(b&15,16));
        return out.toString();
    }
    static String hash(String text){return hex(digest().digest(text.getBytes(StandardCharsets.UTF_8)));}
    static String id(){byte[] random=new byte[16];new SecureRandom().nextBytes(random);return hex(random);}
    static String compare(String invite,String reply){
        String value=hash(invite+"\n"+reply).substring(0,20).toUpperCase(Locale.ROOT);
        return value.replaceAll("(.{4})(?!$)","$1 ");
    }
    static boolean matches(String value){
        if(value==null || value.length()>MAX+64)return false;
        String s=value.trim();
        return s.length()<=MAX && (s.startsWith("K1O.") || s.startsWith("K1A."));
    }
    private static void require(boolean value){if(!value)throw new IllegalArgumentException();}
    // Only a negotiated batchAccept may carry a single array of scalar IDs.
    static boolean flat(String source){return shape(source,false);}
    static boolean shape(String source,boolean requireArray){
        boolean quoted=false,escaped=false,open=false,done=false,array=false,found=false;
        for(int i=0;i<source.length();i++){
            char c=source.charAt(i);
            if(escaped){escaped=false;continue;}
            if(quoted && c=='\\'){escaped=true;continue;}
            if(c=='"'){quoted=!quoted;continue;}
            if(quoted)continue;
            if(c=='['){
                if(!open || !requireArray || found)return false;
                found=array=true;continue;
            }
            if(c==']'){if(!array)return false;array=false;continue;}
            if(c=='{'){if(open || done)return false;open=true;}
            else if(c=='}'){if(!open || array)return false;open=false;done=true;}
            else if(!open && !Character.isWhitespace(c))return false;
        }
        return done && !quoted && !escaped && found==requireArray;
    }
    static boolean video(String sdp){
        return PairingPolicy.videoOffer(sdp) && !sdp.toLowerCase(Locale.ROOT).contains("typ relay");
    }
    static void validate(String text){
        require(text!=null && text.length()<=SDP_MAX && text.getBytes(StandardCharsets.UTF_8).length<=SDP_MAX &&
            text.startsWith("v=0") && text.indexOf(0)<0);
        int media=0,fingerprints=0,candidates=0;
        String[] lines=text.split("\\r?\\n");
        require(lines.length>0 && "v=0".equals(lines[0]));
        for(String line:lines){
            require(line.indexOf('\r')<0 && !line.toLowerCase(Locale.ROOT).matches(".*\\btyp\\s+relay\\b.*"));
            if(line.startsWith("m=")){
                require(++media==1 && line.matches("m=application [0-9]{1,5} UDP/DTLS/SCTP webrtc-datachannel"));
                int port=Integer.parseInt(line.split(" ")[1]);require(port>0 && port<=65535);
            }else if(line.startsWith("a=fingerprint:")){
                if(line.matches("(?i)a=fingerprint:sha-256 ([0-9a-f]{2}:){31}[0-9a-f]{2}"))fingerprints++;
                else require(line.matches("(?i)a=fingerprint:sha-384 ([0-9a-f]{2}:){47}[0-9a-f]{2}") ||
                    line.matches("(?i)a=fingerprint:sha-512 ([0-9a-f]{2}:){63}[0-9a-f]{2}"));
            }else if(line.startsWith("a=candidate:")){
                require(line.matches("(?i)a=candidate:[^ ]+ [1-2] (udp|tcp) [0-9]+ [^ ]+ [0-9]+ typ (host|srflx|prflx)( .*)?"));
                candidates++;
            }
        }
        require(media==1 && candidates!=0 && fingerprints!=0);
    }
    static DirectCode create(String sdp,DirectCode invite,long now){
        validate(sdp);
        long expires=invite==null?now+300:invite.expires;
        require(expires>now && expires<=now+360);
        Deflater zip=new Deflater(Deflater.DEFAULT_COMPRESSION,true);
        try{
            zip.setInput(sdp.getBytes(StandardCharsets.UTF_8));zip.finish();
            byte[] data=new byte[MAX];
            int n=zip.deflate(data);
            require(zip.finished());
            String encoded=Base64.getUrlEncoder().withoutPadding().encodeToString(java.util.Arrays.copyOf(data,n));
            String value=(invite==null?"K1O."+expires+".":"K1A."+expires+"."+hash(invite.code)+".")+encoded;
            require(value.length()<=MAX);
            return new DirectCode(value,sdp,expires);
        }finally{zip.end();}
    }
    static DirectCode parse(String input,DirectCode invite,long now){
        require(matches(input));
        String s=input.trim();
        String[] parts=s.split("\\.",-1);
        require(parts.length==(invite==null?3:4) && parts[0].equals(invite==null?"K1O":"K1A"));
        require(parts[1].matches("[0-9]{10}"));
        long expires=Long.parseLong(parts[1]);
        require(expires>now && expires<=now+360);
        if(invite!=null)require(expires==invite.expires && parts[2].equals(hash(invite.code)));
        String payload=parts[parts.length-1];
        require(payload.matches("[A-Za-z0-9_-]+"));
        byte[] compressed=Base64.getUrlDecoder().decode(payload);
        require(Base64.getUrlEncoder().withoutPadding().encodeToString(compressed).equals(payload));
        Inflater zip=new Inflater(true);
        try{
            zip.setInput(compressed);
            byte[] plain=new byte[SDP_MAX+1];
            int n=zip.inflate(plain);
            require(n>0 && n<=SDP_MAX && zip.finished() && zip.getRemaining()==0);
            String sdp=StandardCharsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(plain,0,n)).toString();
            validate(sdp);
            return new DirectCode(s,sdp,expires);
        }catch(IOException|DataFormatException e){throw new IllegalArgumentException();}
        finally{zip.end();}
    }
}
