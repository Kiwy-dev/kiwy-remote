package dev.kiwy.remote;

import java.net.URI;
import java.util.Locale;

final class Address {
    static boolean tailIP(byte[] ip){
        if(ip.length==4)return ip[0]==100 && (ip[1]&192)==64 &&
            !(ip[1]==100 && ip[2]==100 && ip[3]==100);
        return ip.length==16 && (ip[0]&255)==0xfd && ip[1]==0x7a && ip[2]==0x11 &&
            ip[3]==0x5c && (ip[4]&255)==0xa1 && (ip[5]&255)==0xe0;
    }
    static String fromReverse(String name){
        if(name.endsWith("."))name=name.substring(0,name.length()-1);
        if(!name.matches("[a-zA-Z0-9.-]+"))throw new IllegalArgumentException();
        return normalize(name,null);
    }
    static boolean kiwyPortal(String page){
        return page.contains("Kiwy Remote</title>") && page.contains("/equipos.js") && page.contains("/equipos.css");
    }
    static String windowsName(String address) {
        return URI.create(normalize(address,null)).getHost();
    }
    static String fromQR(String value){
        if(value==null || value.length()>300 || !value.startsWith("https://"))throw new IllegalArgumentException();
        return normalize(value,null);
    }
    // A short MagicDNS name is relative to an already verified tailnet.
    // Never use DNS resolution as proof that a server runs Kiwy Remote.
    static String normalize(String value,String known) {
        String raw=value.trim().toLowerCase(Locale.ROOT);
        if(raw.matches("[a-z0-9][a-z0-9-]{0,62}") && known!=null){
            String previous=URI.create(known).getHost();
            if(previous!=null && previous.endsWith(".ts.net"))raw+=previous.substring(previous.indexOf('.'));
        }
        if(!raw.startsWith("https://"))raw="https://"+raw;
        URI uri=URI.create(raw);
        String h=uri.getHost();
        if(h==null || !h.matches("[a-z0-9-]+([.][a-z0-9-]+)+[.]ts[.]net") ||
           (uri.getPort()!=-1 && uri.getPort()!=7443) || uri.getUserInfo()!=null ||
           uri.getQuery()!=null || uri.getFragment()!=null ||
           !uri.getRawPath().matches("/?(equipos|conectar)?/?"))throw new IllegalArgumentException();
        return "https://"+h+":7443";
    }
    static String pairingQR(String value){
        if(value==null || value.length()>350 || !value.startsWith("https://"))throw new IllegalArgumentException();
        URI uri=URI.create(value);
        if(uri.getHost()==null || uri.getRawUserInfo()!=null || uri.getRawQuery()!=null ||
                uri.getPort()==0 || uri.getPort()>65535 || uri.getRawAuthority().endsWith(":") ||
                !"/".equals(uri.getRawPath()) || uri.getRawFragment()==null ||
                !uri.getRawFragment().matches("kiwy=[A-Za-z0-9_-]{32}"))throw new IllegalArgumentException();
        return value;
    }
    static String draft(String address){
        if(address==null || !address.matches("[a-zA-Z0-9./:-]{0,300}"))return "";
        return address;
    }
}
