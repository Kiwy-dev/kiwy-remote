package dev.kiwy.remote;

public final class ReleaseChannelTest {
    public static void main(String[] args){
        String trial=ReleaseChannel.asset("dev.kiwy.remote.trial");
        String mainAsset=ReleaseChannel.asset("dev.kiwy.remote");
        assert trial==null;
        assert mainAsset.equals("Kiwy-Remote-Android-arm64.apk");
        assert ReleaseChannel.asset("dev.kiwy.remote.qa")==null;
        String tag="android-v0.20.0";
        assert ReleaseChannel.newer(tag,"Kiwy Remote","0.19.0");
        assert !ReleaseChannel.newer(tag,"Kiwy Remote","0.20.0");
        assert !ReleaseChannel.newer("windows-v0.21.0","Android 0.21.0","0.20.0");
        assert ReleaseChannel.newer("v0.21.0-preview.1","Kiwy Remote Android 0.21.0","0.20.0");
        String url="https://github.com/Kiwy-dev/kiwy-remote/releases/download/"+tag+"/";
        String hash="sha256:"+"a".repeat(64);
        assert !ReleaseChannel.matches(tag,trial,url+mainAsset,hash);
        assert ReleaseChannel.matches(tag,mainAsset,url+mainAsset,hash);
        assert !ReleaseChannel.matches(tag,mainAsset,url+"wrong.apk",hash);
        assert !ReleaseChannel.matches(tag,mainAsset,url+mainAsset,"");
        assert !ReleaseChannel.matches(tag,mainAsset,url.replace("Kiwy-dev","other")+mainAsset,hash);
        System.out.println("ReleaseChannel OK");
    }
}
