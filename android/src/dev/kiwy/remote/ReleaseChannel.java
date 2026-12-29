package dev.kiwy.remote;

import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Only the installed application ID selects the update. Java package names are shared. */
final class ReleaseChannel {
    static final String REPO="Kiwy-dev/kiwy-remote";
    private static final Pattern VERSION=Pattern.compile("(?i)Android\\s+v?(\\d+)\\.(\\d+)\\.(\\d+)");
    private static final String NUMBER="v\\d+\\.\\d+\\.\\d+(-preview\\.\\d+)?";

    static String asset(String packageName){
        if("dev.kiwy.remote".equals(packageName))return "Kiwy-Remote-Android-arm64.apk";
        return null;
    }
    static boolean newer(String tag,String name,String current){
        String title;
        if(tag.matches("android-"+NUMBER))title="Android "+tag.substring(8);
        else if(tag.matches(NUMBER))title=name;
        else return false;
        Matcher m=VERSION.matcher(title);
        String[] v=current.split("\\.");
        if(!m.find() || v.length!=3)return false;
        try{
            for(int i=0;i<3;i++){
                int cmp=Integer.compare(Integer.parseInt(m.group(i+1)),Integer.parseInt(v[i]));
                if(cmp!=0)return cmp>0;
            }
        }catch(NumberFormatException invalid){return false;}
        return false;
    }
    static boolean matches(String tag,String asset,String url,String digest){
        return asset!=null && ("https://github.com/"+REPO+"/releases/download/"+tag+"/"+asset).equals(url)
            && digest.matches("sha256:[a-f0-9]{64}");
    }
}
