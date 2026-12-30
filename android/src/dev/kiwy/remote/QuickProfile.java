package dev.kiwy.remote;

import java.net.URI;
import java.util.Locale;

/** A number identifies a device only within a particular trusted service. */
final class QuickProfile {
    final String id,tag,name,platform;
    String alias="",videoProfile="";
    long time;
    boolean saved;
    QuickProfile(String id,String tag,String name,String platform){
        if(!id.equals(number(tag)) || !name.equals(clean(name)) || !platform.matches("macos|windows|android"))
            throw new IllegalArgumentException();
        this.id=id;this.tag=tag;this.name=name;this.platform=platform;
    }
    static String clean(String text){
        String value=text.trim();
        if(value.isEmpty() || value.length()>48 || value.matches("(?s).*[\\p{Cc}\\p{Cf}].*"))throw new IllegalArgumentException();
        return value;
    }
    static String number(String tag){
        if(!tag.matches("[0-9a-f]{64}"))throw new IllegalArgumentException();
        long value=Long.parseLong(tag.substring(0,12),16)%1_000_000_000_000L;
        return String.format(Locale.ROOT,"%012d",value);
    }
    static String destination(String input,String own){
        String digits=input.replaceAll("[ \u00a0\u202f-]","");
        if(!digits.matches("[0-9]{12}"))throw new IllegalArgumentException("Escribe los 12 dígitos del otro equipo.");
        if(digits.equals(own))throw new IllegalArgumentException("Es tu propio código. Usa el del otro equipo.");
        return digits;
    }
    static String group(String id){
        if(!id.matches("[0-9]{12}"))throw new IllegalArgumentException();
        return id.substring(0,4)+" "+id.substring(4,8)+" "+id.substring(8);
    }
    static String origin(String value){
        URI u=URI.create(value.trim());
        if(value.length()>512 || !"https".equalsIgnoreCase(u.getScheme()) || u.getHost()==null || u.getRawUserInfo()!=null ||
           !u.getRawPath().matches("/?") || u.getQuery()!=null || u.getFragment()!=null || u.getRawAuthority().endsWith(":") ||
           u.getPort()==0 || u.getPort()>65535)throw new IllegalArgumentException();
        return "https://"+u.getHost().toLowerCase(Locale.ROOT)+(u.getPort()==-1 || u.getPort()==443?"":":"+u.getPort());
    }
    String title(){return alias.isEmpty()?name:alias;}
}
