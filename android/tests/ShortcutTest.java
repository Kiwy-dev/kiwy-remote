package dev.kiwy.remote;

import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.*;

final class ShortcutTest {
    private static List<String> events(Shortcut item){
        List<String> result=new ArrayList<>();
        for(ByteBuffer b:Shortcut.chord(item.code,item.mods)){
            int tag=b.get(),mods=b.get();
            assert tag==5 || tag==6;
            assert b.get()==0;
            int size=Byte.toUnsignedInt(b.get());
            assert b.remaining()==size;
            byte[] bytes=new byte[size];b.get(bytes);
            result.add((tag==5?"+":"-")+new String(bytes,StandardCharsets.US_ASCII)+":"+mods);
        }
        return result;
    }
    private static List<String> ids(List<Shortcut> list){
        List<String> ids=new ArrayList<>();
        for(Shortcut item:list){
            assert !item.secure && item.code!=null;
            assert !ids.contains(item.id());
            ids.add(item.id());
        }
        return ids;
    }
    private static void remoteShortcuts(){
        assert Shortcut.compatible("android").isEmpty();
        assert Shortcut.remote("Android",Set.of("KeyC.2","Tab.0")).isEmpty();
        for(String platform:new String[]{null,"","other"}){
            assert ids(Shortcut.compatible(platform)).equals(List.of("Escape.0","Tab.0","Enter.0",
                "ArrowLeft.0","ArrowUp.0","ArrowDown.0","ArrowRight.0"));
            assert ids(Shortcut.remote(platform,null)).equals(List.of("Escape.0","Tab.0","Enter.0"));
            assert ids(Shortcut.remote(platform,Set.of("ArrowUp.0","Delete.0","KeyC.8"))).equals(List.of("ArrowUp.0"));
        }
        for(String platform:List.of("macos","windows")){
            boolean mac=platform.equals("macos");
            List<Shortcut> all=Shortcut.compatible(platform);
            List<String> valid=ids(all);
            assert valid.size()==(mac?22:18);
            assert valid.containsAll(ids(Arrays.asList(Shortcut.editing(mac))));
            assert valid.containsAll(ids(Arrays.asList(Shortcut.keys())));
            for(Shortcut item:all){
                assert mac || (item.mods&Shortcut.META)==0;
                List<String> packets=events(item);
                assert packets.get(packets.size()-1).endsWith(":0");
                assert mac || packets.stream().noneMatch(event->event.contains("MetaLeft"));
            }
            List<String> defaults=ids(Shortcut.remote(platform,null));
            assert defaults.equals(mac
                ?List.of("KeyC.8","KeyV.8","Tab.8","Space.8","Escape.0","Enter.0")
                :List.of("KeyC.2","KeyV.2","Tab.4","Escape.3","Escape.0","Enter.0"));
            assert valid.containsAll(defaults);
            assert ids(Shortcut.remote(platform,Set.of("sas","KeyD.8","invalid"))).equals(defaults);
            assert ids(Shortcut.remote(platform,Set.of("sas","Tab.0","KeyD.8"))).equals(List.of("Tab.0"));
            assert ids(Shortcut.remote(platform,new HashSet<>(valid))).equals(valid.subList(0,Shortcut.LIMIT));
        }
    }
    public static void main(String[] args){
        remoteShortcuts();
        assert events(Shortcut.editing(false)[0]).equals(List.of("+ControlLeft:2","+KeyC:2","-KeyC:2","-ControlLeft:0"));
        assert events(Shortcut.editing(true)[1]).equals(List.of("+MetaLeft:8","+KeyV:8","-KeyV:8","-MetaLeft:0"));
        assert events(Shortcut.system(true)[0]).equals(List.of("+AltLeft:4","+MetaLeft:12","+Escape:12","-Escape:12","-MetaLeft:4","-AltLeft:0"));
        assert Shortcut.system(false)[0].secure;
        assert Shortcut.SAS_MESSAGE.equals("{\"type\":\"sas\"}");
        for(boolean mac:new boolean[]{true,false}){
            assert !Shortcut.preference(mac).equals(Shortcut.preference(!mac));
            List<Shortcut> defaults=Shortcut.selected(mac,null);
            assert defaults.size()==4 && defaults.get(2).secure==!mac;
            assert defaults.get(0).mods==(mac?Shortcut.META:Shortcut.CTRL);
            java.util.Set<String> ids=new java.util.HashSet<>();
            for(Shortcut item:Shortcut.choices(mac))assert ids.add(item.id());
            assert Shortcut.selected(mac,ids).size()==Shortcut.LIMIT;
            assert Shortcut.selected(mac,java.util.Set.of("invalid")).size()==4;
            assert Shortcut.selected(mac,java.util.Set.of("Tab.0")).get(0).title.equals("Tab");
            int secure=0;
            for(Shortcut[] group:new Shortcut[][]{Shortcut.editing(mac),Shortcut.system(mac),Shortcut.keys()}){
                for(Shortcut item:group){
                    if(item.secure){secure++;continue;}
                    List<String> packets=events(item);
                    assert packets.get(packets.size()-1).endsWith(":0");
                    for(int i=0;i<packets.size()/2;i++){
                        String down=packets.get(i),up=packets.get(packets.size()-1-i);
                        assert down.startsWith("+") && up.startsWith("-");
                        assert down.substring(1,down.indexOf(':')).equals(up.substring(1,up.indexOf(':')));
                    }
                }
            }
            assert secure==(mac?0:1);
        }
        System.out.println("Shortcut sequences, modifier releases, SAS and remote platform filters passed");
    }
}
