package dev.kiwy.remote;
final class GestureAndAddressTest {
    public static void main(String[] args){
        String previous="https://mac.network.ts.net:7443";
        assert Address.normalize("mac.network.ts.net",null).equals(previous);
        assert Address.normalize("Mac",previous).equals(previous);
        assert Address.normalize("https://mac.network.ts.net:7443/equipos",null).equals(previous);
        for(String bad:new String[]{"mac","mac.net","notts.net","http://mac.network.ts.net",
            "mac.network.ts.net:7444","mac.network.ts.net/?token=test","a@mac.network.ts.net","mac.network.ts.net.example.com"}){
            try{Address.normalize(bad,null);throw new AssertionError(bad);}
            catch(IllegalArgumentException expected){}
        }
        assert Address.windowsName("https://pc.network.ts.net:7443/equipos").equals("pc.network.ts.net");
        for(String bad:new String[]{"pc.network.ts.net&user=x","pc.network.ts.net:3389","https://user@pc.network.ts.net"}){
            try{Address.windowsName(bad);throw new AssertionError(bad);}
            catch(IllegalArgumentException expected){}
        }
        assert Address.fromQR(previous+"/").equals(previous);
        for(String invalid:new String[]{null,"mac.network.ts.net","http://mac.network.ts.net",previous+"#bad",previous+"?key=1",previous+"/other"}){
            try{Address.fromQR(invalid);throw new AssertionError(invalid);}
            catch(IllegalArgumentException expected){}
        }
        Pinch p=new Pinch();
        p.start(180,350,780,1);
        assert p.move(193,352,781,18)==Pinch.Mode.PENDING;
        assert p.move(216,353,787,18)==Pinch.Mode.ZOOM;
        assert p.scale(360)==2 && p.scale(1100)==4;
        assert p.move(216,500,500,18)==Pinch.Mode.ZOOM;
        p.start(300,250,780,3);
        assert p.move(185,253,778,18)==Pinch.Mode.ZOOM;
        assert p.scale(150)==1.5f && p.scale(40)==1;
        p.start(240,250,780,2);
        assert p.move(242,251,705,18)==Pinch.Mode.SCROLL;
        assert p.move(330,251,700,18)==Pinch.Mode.SCROLL;
        assert Pinch.anchor(100,0,2,300,600)==-100;
        assert Pinch.anchor(200,-100,.5f,300,300)==0;
        System.out.println("Pinch in/out, zoom limits, gesture separation, DNS validation passed");
    }
}
