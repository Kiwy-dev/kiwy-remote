package dev.kiwy.remote;

final class QualityTest {
    public static void main(String[] args){
        Quality.Decoder modern=(w,h,l)->true;
        Quality.Size retina=Quality.HIGH.fit(3420,2214,modern);
        assert retina.width==3420 && retina.height==2214 && retina.level==51;
        Quality.Size portrait=Quality.HIGH.fit(2214,3420,modern);
        assert portrait.width==2214 && portrait.height==3420 && portrait.level==51;
        Quality.Size fhd=Quality.HIGH.fit(1920,1080,modern);
        assert fhd.level==40 && fhd.width==1920 && fhd.height==1080;
        Quality.Size old=Quality.HIGH.fit(3420,2214,(w,h,l)->false);
        assert old.level==31 && Quality.blocks(old.width,old.height)<=3600;
        for(Quality mode:Quality.values()){
            for(int[] pair:new int[][]{{1920,1080},{1080,1920},{3840,2400},{2400,3840},{1920,1920},{3440,1440}}){
                Quality.Size fit=mode.fit(pair[0],pair[1],(w,h,l)->false);
                assert fit.level==31 && Quality.blocks(fit.width,fit.height)<=3600;
                assert Math.abs((double)fit.width/fit.height - (double)pair[0]/pair[1])<.01;
                assert fit.width%2==0 && fit.height%2==0;
                if(pair[0]==1920 && pair[1]==1080)assert fit.width==1280 && fit.height==720;
            }
        }
        Quality.Size mid=Quality.BALANCED.fit(3420,2214,modern);
        assert mid.width<=2560 && mid.height<=1600 && mid.level==50;
        Quality.Size limited=Quality.HIGH.fit(3420,2214,(w,h,l)->l<=40 && w<=1920);
        assert limited.level==40 && limited.width<1920;
        assert Quality.profile("42e01f",51).equals("42e033");
        assert Quality.profile("640c1f",50).equals("640c32");
        assert Quality.profile("640033",40).equals("640033");
        assert Quality.profile("invalid",40).equals("invalid");
        assert Quality.profile(null,40)==null;
        System.out.println("AVC profiles, decoder fallback, Retina, portrait and 1080p passed");
    }
}
