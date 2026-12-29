package dev.kiwy.remote;

import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/** Key codes match the host input protocol. Windows also needs edges for each modifier. */
final class Shortcut {
    static final int SHIFT=1, CTRL=2, ALT=4, META=8;
    static final String SAS_MESSAGE="{\"type\":\"sas\"}";
    private static final String[] MODIFIERS={"ShiftLeft","ControlLeft","AltLeft","MetaLeft"};
    final String title, combo, code;
    final int mods;
    final boolean secure;

    private Shortcut(String title,String combo,String code,int mods){
        this.title=title;this.combo=combo;this.code=code;this.mods=mods;this.secure=code==null;
    }
    static Shortcut[] editing(boolean mac){
        int mod=mac?META:CTRL;
        String prefix=mac?"⌘ + ":"Ctrl + ";
        return new Shortcut[]{
            new Shortcut("Copiar",prefix+"C","KeyC",mod),
            new Shortcut("Pegar",prefix+"V","KeyV",mod),
            new Shortcut("Cortar",prefix+"X","KeyX",mod),
            new Shortcut("Deshacer",prefix+"Z","KeyZ",mod),
            new Shortcut("Seleccionar todo",prefix+"A","KeyA",mod),
            new Shortcut("Guardar",prefix+"S","KeyS",mod),
            new Shortcut("Buscar",prefix+"F","KeyF",mod),
            new Shortcut("Rehacer",mac?"⇧ + ⌘ + Z":"Ctrl + Y",mac?"KeyZ":"KeyY",mac?SHIFT|META:CTRL)
        };
    }
    static Shortcut[] system(boolean mac){
        if(mac)return new Shortcut[]{
            new Shortcut("Forzar salida","⌥ + ⌘ + Esc","Escape",ALT|META),
            new Shortcut("Cambiar app","⌘ + Tab","Tab",META),
            new Shortcut("Spotlight","⌘ + Espacio","Space",META),
            new Shortcut("Mission Control","Ctrl + ↑","ArrowUp",CTRL),
            new Shortcut("Finder","⌥ + ⌘ + Espacio","Space",ALT|META),
            new Shortcut("Minimizar","⌘ + M","KeyM",META)
        };
        return new Shortcut[]{
            new Shortcut("Seguridad","Ctrl + Alt + Supr",null,0),
            new Shortcut("Cambiar app","Alt + Tab","Tab",ALT),
            new Shortcut("Admin. de tareas","Ctrl + Mayús + Esc","Escape",CTRL|SHIFT),
            new Shortcut("Escritorio","Win + D","KeyD",META),
            new Shortcut("Explorador","Win + E","KeyE",META),
            new Shortcut("Buscar en PC","Win + S","KeyS",META)
        };
    }
    static Shortcut[] keys(){
        String[] titles={"Esc","Tab","Enter","Supr","←","↑","↓","→"};
        String[] codes={"Escape","Tab","Enter","Delete","ArrowLeft","ArrowUp","ArrowDown","ArrowRight"};
        Shortcut[] items=new Shortcut[codes.length];
        for(int i=0;i<codes.length;i++)items[i]=new Shortcut(titles[i],"",codes[i],0);
        return items;
    }

    static final int LIMIT=6;
    String id(){return secure?"sas":code+"."+mods;}
    static String preference(boolean mac){return mac?"shortcuts.mac":"shortcuts.windows";}
    static List<Shortcut> choices(boolean mac){
        Shortcut[] e=editing(mac),s=system(mac);
        List<Shortcut> items=new ArrayList<>(java.util.Arrays.asList(e[0],e[1],s[0],s[1]));
        for(int i=2;i<e.length;i++)items.add(e[i]);
        for(int i=2;i<s.length;i++)items.add(s[i]);
        java.util.Collections.addAll(items,keys());
        return items;
    }
    static List<Shortcut> selected(boolean mac,java.util.Set<String> saved){
        List<Shortcut> all=choices(mac),result=new ArrayList<>();
        if(saved!=null)for(Shortcut item:all){
            if(saved.contains(item.id()))result.add(item);
            if(result.size()==LIMIT)break;
        }
        return result.isEmpty()?all.subList(0,4):result;
    }

    /** Direct, Quick and temporary assistance share an input channel without SAS. */
    static List<Shortcut> compatible(String platform){
        if("android".equalsIgnoreCase(platform))return java.util.Collections.emptyList();
        boolean mac="macos".equalsIgnoreCase(platform);
        if(!mac && !"windows".equalsIgnoreCase(platform)){
            List<Shortcut> navigation=new ArrayList<>();
            for(Shortcut item:keys())if(!"Delete".equals(item.code))navigation.add(item);
            return navigation;
        }
        List<Shortcut> items=choices(mac);
        // SessionInput.VirtualKey ignores MetaLeft. Sending Win+D would just type D.
        items.removeIf(item->item.secure || (!mac && (item.mods&META)!=0));
        return items;
    }

    static List<Shortcut> remote(String platform,java.util.Set<String> saved){
        List<Shortcut> all=compatible(platform);
        if(all.isEmpty())return all;
        List<Shortcut> result=new ArrayList<>();
        if(saved!=null)for(Shortcut item:all){
            if(saved.contains(item.id()))result.add(item);
            if(result.size()==LIMIT)break;
        }
        if(!result.isEmpty())return result;

        boolean mac="macos".equalsIgnoreCase(platform);
        if(!mac && !"windows".equalsIgnoreCase(platform))return all.subList(0,3);
        // Copy, paste, switch apps, Spotlight or Task Manager, Escape and Enter.
        Shortcut[] edit=editing(mac),special=system(mac),nav=keys();
        return java.util.Arrays.asList(edit[0],edit[1],special[1],special[2],nav[0],nav[2]);
    }

    private static ByteBuffer event(boolean down,int flags,String code){
        byte[] bytes=code.getBytes(StandardCharsets.US_ASCII);
        return ByteBuffer.allocate(4+bytes.length).put((byte)(down?5:6)).put((byte)flags)
            .put((byte)0).put((byte)bytes.length).put(bytes).flip();
    }
    static List<ByteBuffer> chord(String code,int mods){
        List<ByteBuffer> events=new ArrayList<>(8);
        int held=0;
        for(int i=0;i<MODIFIERS.length;i++)if((mods&(1<<i))!=0){
            held|=1<<i;
            events.add(event(true,held,MODIFIERS[i]));
        }
        events.add(event(true,held,code));
        events.add(event(false,held,code));
        for(int i=MODIFIERS.length-1;i>=0;i--)if((held&(1<<i))!=0){
            held&=~(1<<i);
            events.add(event(false,held,MODIFIERS[i]));
        }
        return events;
    }
}
