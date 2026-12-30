package dev.kiwy.remote;

import java.net.URI;

/** One screen and at most one optional data transport. No audio or microphone. */
final class PairingPolicy {
    static boolean autoView(boolean outgoingMacCall,boolean visible,boolean host,String platform,Object control,Object autoView){
        return outgoingMacCall && visible && !host && "macos".equals(platform)
            && Boolean.TRUE.equals(control) && Boolean.TRUE.equals(autoView);
    }

    // One challenge per outgoing file. Only the state lives here, never the digits.
    static final class FileGate {
        private boolean requested,pending;
        boolean request(boolean negotiated,boolean sending,boolean accepted){
            if(!negotiated || !sending || accepted || requested)return false;
            requested=pending=true;
            return true;
        }
        boolean pending(){return pending;}
        static boolean validPin(CharSequence digits){
            if(digits==null || digits.length()<6 || digits.length()>12)return false;
            for(int i=0;i<digits.length();i++)if(digits.charAt(i)<'0' || digits.charAt(i)>'9')return false;
            return true;
        }
        boolean reply(CharSequence digits){
            if(!pending || !validPin(digits))return false;
            pending=false;
            return true;
        }
        static String cancellation(String reason){
            switch(reason){
                case "pinMissing":return "Configura un NIP de Kiwy en la Mac antes de enviar archivos.";
                case "pinWrong":return "NIP de Kiwy incorrecto. Vuelve a elegir el archivo para intentarlo de nuevo.";
                case "pinLocked":return "Demasiados intentos de NIP. Espera antes de volver a enviar el archivo.";
                case "update":return "Actualiza Kiwy en ambos equipos para enviar archivos durante la sesión.";
                default:return "El otro equipo canceló la transferencia.";
            }
        }
    }
    static boolean videoOffer(String sdp){
        if(sdp==null || sdp.length()>262144 || sdp.indexOf(0)>=0)return false;
        int video=0,channels=0;
        for(String line:sdp.split("[\r\n]+")){
            if(!line.startsWith("m="))continue;
            if(line.startsWith("m=video ")){if(++video>1)return false;}
            else if(line.startsWith("m=application ") && line.contains("SCTP")){if(++channels>1)return false;}
            else return false;
        }
        return video==1;
    }
    static final class Permission {
        boolean advertised,connected,granted,declined;
        boolean allowed(boolean rendered,boolean open){
            return advertised && connected && granted && !declined && rendered && open;
        }
    }
    static boolean valid(String url,String user,String secret,long now){
        if(url==null || url.length()>512 || user==null || secret==null ||
           user.length()>256 || secret.length()>1024)return false;
        int split=url.indexOf(':');
        if(split<1)return false;
        String scheme=url.substring(0,split),address=url.substring(split+1);
        boolean turn=scheme.equals("turn") || scheme.equals("turns");
        if(!turn && !scheme.equals("stun"))return false;
        try{
            URI server=URI.create("https://"+address);
            if(server.getHost()==null || server.getRawUserInfo()!=null || server.getRawAuthority().endsWith(":") ||
               !server.getRawPath().isEmpty() || server.getRawFragment()!=null ||
               server.getPort()==0 || server.getPort()>65535)return false;
            String query=server.getRawQuery();
            if(!turn)return user.isEmpty() && secret.isEmpty() && query==null;
            if(query!=null && !query.equals("transport=tcp") && !query.equals("transport=udp"))return false;
            if(!user.matches("[0-9]{10}:[A-Za-z0-9._-]{1,128}") || secret.trim().isEmpty() || secret.indexOf(0)>=0)return false;
            long expiry=Long.parseLong(user.substring(0,10));
            return expiry>now && expiry<=now+3600;
        }catch(IllegalArgumentException invalid){return false;}
    }
}
