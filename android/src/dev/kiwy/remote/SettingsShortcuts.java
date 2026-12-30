package dev.kiwy.remote;

import android.content.SharedPreferences;
import android.content.res.ColorStateList;
import android.view.Gravity;
import android.view.View;
import android.widget.Button;
import android.widget.CheckBox;
import android.widget.LinearLayout;
import android.widget.Space;
import android.widget.TextView;
import android.widget.Toast;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/** Edit a local draft. Both connection modes share one preference per operating system. */
final class SettingsShortcuts {
    private final MainActivity app;
    private final SettingsSheet sheet;
    private final SharedPreferences prefs;
    private final String key;
    private final Set<String> selected=new HashSet<>();
    private final Map<String,CheckBox> boxes=new HashMap<>();
    private final TextView counter;
    private boolean useDefaults;

    static void open(MainActivity app,boolean mac,boolean direct,Runnable saved){
        new SettingsShortcuts(app,mac,direct,saved).sheet.show();
    }

    static int count(MainActivity app,boolean mac,boolean direct){
        return selection(app,mac,direct).size();
    }

    private static List<Shortcut> defaults(boolean mac,boolean direct){
        return direct?Shortcut.remote(mac?"macos":"windows",null):Shortcut.selected(mac,null);
    }

    private static List<Shortcut> selection(MainActivity app,boolean mac,boolean direct){
        // Filtering saved Windows choices through remote() would discard Tailscale-only keys.
        if(direct && !app.getSharedPreferences("kiwy",0).contains(Shortcut.preference(mac)))
            return defaults(mac,true);
        return app.selected(mac);
    }

    private SettingsShortcuts(MainActivity app,boolean mac,boolean direct,Runnable saved){
        this.app=app;
        prefs=app.getSharedPreferences("kiwy",0);
        key=Shortcut.preference(mac);
        useDefaults=!prefs.contains(key);
        sheet=new SettingsSheet(app,mac?"Atajos de macOS":"Atajos de Windows");
        counter=app.text("",14,app.theme.accent,true);
        counter.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        app.add(sheet.content,app.text("Elige de 1 a "+Shortcut.LIMIT+" atajos para el panel de controles.",
            14,app.theme.muted,false),0);

        Set<String> compatible=new HashSet<>(),system=new HashSet<>();
        for(Shortcut item:Shortcut.compatible(mac?"macos":"windows"))compatible.add(item.id());
        for(Shortcut item:Shortcut.system(mac))system.add(item.id());
        List<Shortcut> items=Shortcut.choices(mac);
        heading("Edición");
        for(Shortcut item:items)if(!system.contains(item.id()) && !item.combo.isEmpty())row(item);
        heading("Sistema");
        for(Shortcut item:items)if(system.contains(item.id()) && compatible.contains(item.id()))row(item);
        heading("Teclas de navegación");
        for(Shortcut item:items)if(item.combo.isEmpty())row(item);
        if(!mac){
            heading("Solo con Tailscale");
            app.add(sheet.content,app.text("Estos atajos cuentan para el límite y solo aparecen en el panel de Tailscale.",
                13,app.theme.muted,false),4);
            for(Shortcut item:items)if(!compatible.contains(item.id()))row(item);
        }
        load(selection(app,mac,direct));

        Button reset=app.button("Restablecer",false,()->{
            load(defaults(mac,direct));
            useDefaults=true;
        });
        reset.setPadding(app.dp(4),app.dp(8),app.dp(4),app.dp(8));
        Button save=app.button("Guardar",true,()->{
            SharedPreferences.Editor edit=prefs.edit();
            if(useDefaults)edit.remove(key);
            else edit.putStringSet(key,new HashSet<>(selected));
            edit.apply();
            sheet.dismiss();
            saved.run();
        });
        sheet.actions.setGravity(Gravity.CENTER_VERTICAL);
        sheet.actions.setPadding(0,app.dp(8),0,0);
        sheet.actions.addView(counter);
        sheet.actions.addView(new Space(app),app.dp(12),1);
        app.fill(sheet.actions,reset);
        sheet.actions.addView(new Space(app),app.dp(8),1);
        sheet.actions.addView(save);
    }

    private void heading(String title){
        TextView label=app.text(title,14,app.theme.accent,true);
        label.setAccessibilityHeading(true);
        app.add(sheet.content,label,16);
    }

    private void row(Shortcut item){
        LinearLayout line=app.stack(true);
        line.setBackground(app.ripple(0,12));
        CheckBox box=new CheckBox(app);
        box.setText(item.title);
        box.setTextColor(app.theme.ink);
        box.setTextSize(15);
        box.setMinHeight(app.dp(48));
        box.setPadding(app.dp(6),app.dp(5),app.dp(6),app.dp(5));
        box.setButtonTintList(new ColorStateList(new int[][]{{android.R.attr.state_checked},{}},
            new int[]{app.theme.accent,app.theme.muted}));
        box.setOnClickListener(v->toggle(item.id(),box));
        boxes.put(item.id(),box);
        app.fill(line,box);
        if(!item.combo.isEmpty()){
            TextView combo=app.text(item.combo,13,app.theme.muted,true);
            combo.setBackground(app.shape(app.theme.secondary,7));
            combo.setGravity(Gravity.CENTER);
            combo.setPadding(app.dp(8),app.dp(4),app.dp(8),app.dp(4));
            combo.setMaxWidth(app.dp(144));
            combo.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            line.addView(combo);
            box.setContentDescription(item.title+", "+item.combo);
            line.setOnClickListener(v->box.performClick());
            line.setFocusable(false);
            line.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        }
        app.add(sheet.content,line,2);
    }

    private void load(List<Shortcut> shortcuts){
        selected.clear();
        for(Shortcut item:shortcuts)selected.add(item.id());
        boxes.forEach((id,box)->box.setChecked(selected.contains(id)));
        updateCount();
    }

    private void toggle(String id,CheckBox box){
        boolean add=box.isChecked();
        if(add?selected.size()>=Shortcut.LIMIT:selected.size()<=1){
            box.setChecked(!add);
            Toast.makeText(app,add?"Desmarca un atajo para elegir otro.":"Deja al menos un atajo seleccionado.",
                Toast.LENGTH_SHORT).show();
            return;
        }
        if(add)selected.add(id);else selected.remove(id);
        useDefaults=false;
        updateCount();
    }

    private void updateCount(){
        counter.setText(selected.size()+" de "+Shortcut.LIMIT);
        counter.setContentDescription(counter.getText()+" atajos seleccionados");
    }
}
