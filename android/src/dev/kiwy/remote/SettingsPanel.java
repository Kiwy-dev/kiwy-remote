package dev.kiwy.remote;

import android.app.AlertDialog;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.res.ColorStateList;
import android.graphics.*;
import android.graphics.drawable.GradientDrawable;
import android.text.InputType;
import android.text.TextUtils;
import android.view.*;
import android.view.inputmethod.EditorInfo;
import android.widget.*;
import java.util.function.Consumer;

/** Settings shared between Home and the private-network dashboard. */
final class SettingsPanel {
    private final MainActivity app;
    private final KiwyTheme theme;
    private final SharedPreferences prefs,quick;
    private final LinearLayout left,right;
    private final Runnable update;
    private final int green,soft;
    private boolean direct;
    private TextView gestures,trust;
    private Switch background;
    private String computer;

    SettingsPanel(MainActivity app,SharedPreferences prefs,SharedPreferences quick,Runnable update){
        this.app=app;this.prefs=prefs;this.quick=quick;this.update=update;
        theme=app.theme;
        green=theme.dark?theme.accent:0xff25710d;
        soft=theme.dark?0xff21351e:0xffecf7e7;
        left=app.stack(false);right=app.stack(false);
    }
    private int dp(int value){return app.dp(value);}
    private ImageView glyph(String name,int color,int size){
        ImageView icon=new ImageView(app);
        icon.setImageDrawable(new Glyph(name,color,dp(size)));
        icon.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        return icon;
    }
    private LinearLayout group(LinearLayout parent,String label){
        TextView title=app.text(label,15,theme.muted,true);
        title.setPadding(dp(4),0,0,0);title.setAccessibilityHeading(true);
        app.add(parent,title,parent.getChildCount()==0?0:18);
        LinearLayout box=app.stack(false);
        GradientDrawable bg=app.shape(theme.card,18);
        if(!theme.dark)bg.setStroke(dp(1),theme.border);
        box.setBackground(bg);box.setPadding(dp(1),dp(2),dp(1),dp(2));
        app.add(parent,box,7);
        return box;
    }
    private void divider(LinearLayout box){
        View rule=new View(app);rule.setBackgroundColor(theme.border);
        LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-1,Math.max(1,dp(1)/2));
        lp.leftMargin=dp(49);lp.rightMargin=dp(14);
        box.addView(rule,lp);
    }
    private LinearLayout line(LinearLayout box,String icon,String title){
        if(box.getChildCount()>0)divider(box);
        LinearLayout row=app.stack(true);
        row.setMinimumHeight(dp(55));row.setPadding(dp(14),dp(9),dp(12),dp(9));
        row.setBackground(app.ripple(0,16));
        row.addView(glyph(icon,theme.ink,21),dp(22),dp(22));
        TextView label=app.text(title,16,theme.ink,true);
        label.setPadding(dp(13),0,dp(6),0);app.fill(row,label);
        row.setFocusable(true);row.setScreenReaderFocusable(true);
        app.add(box,row,0);
        return row;
    }
    private TextView link(LinearLayout box,String icon,String title,String value,Consumer<TextView> action){
        LinearLayout row=line(box,icon,title);
        TextView current=app.text(value,14,theme.muted,false);
        current.setMaxWidth(dp(110));current.setGravity(Gravity.END);
        current.setMaxLines(2);current.setEllipsize(TextUtils.TruncateAt.END);
        current.setPadding(0,0,dp(6),0);
        android.content.res.Configuration config=app.getResources().getConfiguration();
        if(!value.isEmpty() && (config.screenWidthDp<360 || config.fontScale>1.15f)){
            TextView label=(TextView)row.getChildAt(1);
            row.removeView(label);
            LinearLayout stack=app.stack(false);
            stack.setPadding(dp(13),0,dp(6),0);label.setPadding(0,0,0,0);
            current.setGravity(Gravity.START);current.setMaxWidth(Integer.MAX_VALUE);
            app.add(stack,label,0);app.add(stack,current,2);
            row.addView(stack,1,new LinearLayout.LayoutParams(0,-2,1));
        }else row.addView(current);
        row.addView(glyph("next",theme.muted,17),dp(18),dp(18));
        row.setOnClickListener(v->action.accept(current));
        return current;
    }

    void connection(Runnable tailnet){
        direct=true;
        LinearLayout identity=app.stack(true);
        GradientDrawable bg=new GradientDrawable(GradientDrawable.Orientation.TL_BR,
            new int[]{0xff223728,0xff17251f,0xff14191b});
        bg.setCornerRadius(dp(19));bg.setStroke(dp(1),0xff324737);
        identity.setBackground(bg);identity.setForeground(app.ripple(0,19));
        identity.setPadding(dp(16),dp(17),dp(16),dp(17));
        identity.setFocusable(true);identity.setScreenReaderFocusable(true);
        ImageView device=glyph("phone",0xff84ff46,26);
        device.setBackground(app.shape(0xff304b30,15));device.setScaleType(ImageView.ScaleType.CENTER);
        identity.addView(device,dp(48),dp(48));
        LinearLayout description=app.stack(false);
        description.setPadding(dp(14),0,dp(8),0);app.fill(identity,description);
        app.add(description,app.text("Nombre visible",13,0xffc2d5c7,false),0);
        TextView alias=app.text(quick.getString("name","Android"),21,Color.WHITE,true);
        alias.setMaxLines(2);alias.setEllipsize(TextUtils.TruncateAt.END);
        app.add(description,alias,1);
        identity.addView(glyph("pencil",0xff87ff55,20),dp(23),dp(23));
        identity.setOnClickListener(v->edit(false,alias));
        app.add(left,identity,0);
        LinearLayout network=group(left,"Conexión");
        trust=link(network,"lock","Equipos de confianza",trustedCount(),v->trustedDevices());
        LinearLayout receive=line(network,"bell","Recibir solicitudes en segundo plano");
        background=toggle(receive,QuickReceiver.enabled());
        receive.setFilterTouchesWhenObscured(true);
        receive.setOnClickListener(v->app.toggleReceiver());
        gestures=link(network,"gestures","Gestos de asistencia",gestureState(),v->GestureGuide.show(app));
        link(network,"server","Servidor",serverName(),value->edit(true,value));
        link(network,"nodes","Más formas de conectar","",v->alternatives(tailnet));
    }
    private String gestureState(){return AttendedGestures.available()?"Activos":"Configurar";}
    void refresh(){
        if(gestures!=null)gestures.setText(gestureState());
        if(background!=null)background.setChecked(QuickReceiver.enabled());
        if(trust!=null)trust.setText(trustedCount());
    }
    private String trustedCount(){
        QuickStore store=new QuickStore(app,origin());
        int count=0;
        for(QuickProfile peer:store.list())if(store.enabled(peer))count++;
        return Integer.toString(count);
    }
    private void trustedDevices(){
        QuickStore store=new QuickStore(app,origin());
        SettingsSheet sheet=new SettingsSheet(app,"Equipos de confianza");
        app.add(sheet.content,app.text("Elige qué equipos pueden llamarte sin pedir confirmación en Kiwy. Android siempre pedirá permiso para compartir la pantalla.",15,theme.muted,false),4);
        LinearLayout list=app.stack(false);
        app.add(sheet.content,list,12);
        for(QuickProfile peer:store.list()){
            if(!peer.saved)continue;
            String status=store.waitOnLock(peer)?"Al desbloquear":store.enabled(peer)?"Automático":"Preguntar";
            link(list,"android".equals(peer.platform)?"phone":"screen",peer.title(),status,v->{
                sheet.dismiss();
                configureTrust(store,peer);
            });
        }
        if(list.getChildCount()==0){
            app.add(sheet.content,app.text("Aún no hay equipos guardados",17,theme.ink,true),8);
            app.add(sheet.content,app.text("Conecta tu Mac por código y toca Guardar equipo en este teléfono. Después vuelve aquí.",15,theme.muted,false),6);
        }
        sheet.show();
    }
    private void configureTrust(QuickStore store,QuickProfile peer){
        SettingsSheet sheet=new SettingsSheet(app,"Acceso de confianza");
        String binding=store.proofFor(peer),own=store.localFor(peer);
        String identity=peer.alias.isEmpty()?peer.name:peer.alias+" ("+peer.name+")";
        app.add(sheet.content,app.text(identity,18,theme.ink,true),4);
        app.add(sheet.content,app.text(QuickProfile.group(peer.id)+" · "+serverName(),15,theme.muted,false),3);
        boolean verified=own!=null && own.equals(store.knownNumber());
        if(verified){
            CheckBox allow=check("Aceptar llamadas automáticamente",store.enabled(peer));
            CheckBox wait=check("Esperar a que desbloquee el teléfono",store.waitOnLock(peer));
            app.add(sheet.content,allow,12);
            app.add(sheet.content,wait,0);
            wait.setEnabled(allow.isChecked());
            allow.setOnCheckedChangeListener((button,checked)->{
                if(!checked)wait.setChecked(false);
                wait.setEnabled(checked);
            });
            app.add(sheet.content,app.text("Con Recibir conexiones abierto, la solicitud puede esperar hasta 55 segundos y aceptarse al desbloquear. En segundo plano, toca el aviso para abrir Kiwy.",14,theme.muted,false),6);
            app.add(sheet.content,app.text("La pantalla, los gestos y los archivos requieren tu permiso.",14,theme.muted,false),8);
            Button save=app.button("Guardar",true,()->{
                if(!trust.isAttachedToWindow() || !sheet.isShowing())return;
                if(!allow.isChecked())store.revoke(peer);
                else if(!store.allow(peer,binding,wait.isChecked())){
                    app.status("La identidad cambió. Vuelve a verificar el equipo.");
                }
                sheet.dismiss();trust.setText(trustedCount());
            });
            save.setFilterTouchesWhenObscured(true);
            app.add(sheet.actions,save,12);
        }else{
            app.add(sheet.content,app.text("Confirma una llamada con este equipo para verificar su identidad antes de darle acceso.",15,theme.muted,false),12);
            if(store.enabled(peer))app.add(sheet.actions,app.button("Quitar confianza",false,()->{
                store.revoke(peer);sheet.dismiss();trust.setText(trustedCount());
            }),10);
        }
        sheet.show();
    }
    private CheckBox check(String title,boolean value){
        CheckBox box=new CheckBox(app);box.setMinHeight(dp(50));box.setTextSize(16);
        box.setPadding(dp(6),dp(6),0,dp(6));box.setText(title);box.setChecked(value);
        box.setSaveEnabled(false);box.setFilterTouchesWhenObscured(true);return box;
    }
    private String origin(){return quick.getString("origin",QuickLobby.DEFAULT_ORIGIN);}
    private String serverName(){
        if(origin().equals(QuickLobby.DEFAULT_ORIGIN))return "Kiwy";
        String authority=android.net.Uri.parse(origin()).getAuthority();
        return authority==null?"Revisar":authority;
    }
    private void edit(boolean server,TextView current){
        SettingsSheet sheet=new SettingsSheet(app,server?"Servidor HTTPS":"Nombre visible");
        EditText field=new EditText(app);
        field.setSingleLine();field.setMinHeight(dp(50));field.setTextSize(16);
        field.setInputType(InputType.TYPE_CLASS_TEXT|(server?InputType.TYPE_TEXT_VARIATION_URI:InputType.TYPE_TEXT_FLAG_CAP_WORDS));
        field.setImeOptions(EditorInfo.IME_ACTION_DONE|EditorInfo.IME_FLAG_NO_EXTRACT_UI);
        field.setSaveEnabled(false);
        field.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);
        field.setBackground(app.shape(theme.secondary,12));
        field.setPadding(dp(12),dp(8),dp(12),dp(8));field.setTextColor(theme.ink);
        field.setHint(server?"https://…":"Nombre del dispositivo");
        field.setContentDescription(server?"Dirección del servidor":"Nombre visible");
        field.setText(server?origin():quick.getString("name","Android"));
        field.setSelectAllOnFocus(true);
        app.add(sheet.content,field,5);
        app.add(sheet.content,app.text(server?"Cada servidor tiene su propio código y sus propios equipos guardados.":
            "Así te verán los demás equipos al conectarte.",14,theme.muted,false),10);
        if(server){
            Button reset=app.button("Usar servidor de Kiwy",false,()->{
                field.setText(QuickLobby.DEFAULT_ORIGIN);field.setError(null);
            });
            reset.setBackground(app.ripple(0,12));reset.setTextColor(green);
            app.add(sheet.content,reset,2);
        }
        Runnable save=()->{
            String input=field.getText().toString();
            try{
                if(server){
                    String next=QuickProfile.origin(input);
                    if(!next.equals(origin())){
                        QuickReceiver.disable(app);
                        quick.edit().putString("origin",next).putString("approvedOrigin","").apply();
                    }
                    current.setText(serverName());trust.setText(trustedCount());
                }else{
                    String alias=QuickProfile.clean(input);
                    quick.edit().putString("name",alias).apply();current.setText(alias);
                    QuickReceiver.rename();
                }
                sheet.dismiss();
            }catch(IllegalArgumentException invalid){
                field.requestFocus();field.setError(server?"Usa una dirección HTTPS sin ruta.":"Usa entre 1 y 48 caracteres.");
            }
        };
        field.setOnEditorActionListener((v,id,k)->{
            if(id!=EditorInfo.IME_ACTION_DONE)return false;
            save.run();return true;
        });
        app.add(sheet.actions,app.button("Guardar",true,save),10);
        sheet.show();
    }
    private void alternatives(Runnable tailnet){
        SettingsSheet sheet=new SettingsSheet(app,"Más formas de conectar");
        LinearLayout routes=app.stack(false);app.add(sheet.content,routes,0);
        link(routes,"qr","Usar QR","",v->{sheet.dismiss();app.startActivity(new Intent(app,DirectActivity.class));});
        link(routes,"lock","Red privada de Tailscale","",v->{sheet.dismiss();tailnet.run();});
        TextView title=app.text("Asistencia con servidor propio",14,theme.muted,true);
        title.setAccessibilityHeading(true);app.add(sheet.content,title,16);
        LinearLayout help=app.stack(false);app.add(sheet.content,help,4);
        link(help,"connect","Unirme a una invitación","",v->{sheet.dismiss();app.startActivity(new Intent(app,PairingActivity.class));});
        link(help,"phone","Compartir este Android","",v->{sheet.dismiss();app.startActivity(new Intent(app,ShareActivity.class));});
        sheet.show();
    }
    void help(Runnable showHelp){
        link(group(left,"Red privada"),"lock","Cómo dar acceso","",v->showHelp.run());
    }
    void account(String host,String path,String login,String tailnet,Runnable folder,Runnable logout){
        computer=host;
        LinearLayout files=group(left,"Archivos recibidos");
        link(files,"folder","Carpeta de recepción","",v->folder.run());
        TextView location=app.text(host+" · "+path,14,theme.muted,false);
        location.setPadding(dp(15),0,dp(15),dp(10));app.add(files,location,0);
        LinearLayout profile=group(left,"Cuenta de Tailscale");
        TextView account=app.text(login+" · "+tailnet,15,theme.ink,false);
        account.setPadding(dp(15),dp(12),dp(15),dp(12));app.add(profile,account,0);
        link(profile,"exit","Cerrar sesión","",v->new AlertDialog.Builder(app)
            .setTitle("¿Cerrar sesión en este equipo?").setMessage(host)
            .setNegativeButton("Cancelar",null).setPositiveButton("Cerrar sesión",(d,i)->logout.run()).show());
    }
    void attach(LinearLayout body,Quality selected,Consumer<Quality> save){
        String version="";
        try{version="v"+app.getPackageManager().getPackageInfo(app.getPackageName(),0).versionName;}
        catch(android.content.pm.PackageManager.NameNotFoundException ignored){}
        link(group(left,"Aplicación"),"refresh","Buscar actualizaciones",version,v->update.run());
        LinearLayout display=group(right,"Visor");
        link(display,"screen","Calidad de imagen",selected.label,current->quality(current,save));
        cursor(display);
        LinearLayout keys=group(right,"Panel de atajos");
        LinearLayout row=line(keys,"panel","Mantener abierto");
        Switch keep=toggle(row,app.keepPanelOpen());
        row.setOnClickListener(v->keep.toggle());
        keep.setOnCheckedChangeListener((v,checked)->{
            prefs.edit().putBoolean("panel.keep",checked).apply();row.setSelected(checked);
        });
        for(boolean mac:new boolean[]{true,false}){
            link(keys,mac?"command":"windows",mac?"macOS":"Windows",count(mac),
                current->SettingsShortcuts.open(app,mac,direct,()->current.setText(count(mac))));
        }
        app.add(body,app.adaptive(left,right,18,true),4);
    }
    private Switch toggle(LinearLayout row,boolean checked){
        Switch keep=new Switch(app);
        keep.setBackground(null);keep.setChecked(checked);
        keep.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        keep.setClickable(false);keep.setFocusable(false);
        int[][] states={{android.R.attr.state_checked},{}};
        keep.setThumbTintList(new ColorStateList(states,new int[]{green,theme.muted}));
        keep.setTrackTintList(new ColorStateList(states,new int[]{theme.dark?0xff3f6f30:0xffb0da9b,theme.border}));
        row.addView(keep);
        row.setAccessibilityDelegate(new View.AccessibilityDelegate(){
            @Override public void onInitializeAccessibilityNodeInfo(View host,android.view.accessibility.AccessibilityNodeInfo info){
                super.onInitializeAccessibilityNodeInfo(host,info);
                info.setClassName(Switch.class.getName());info.setCheckable(true);info.setChecked(keep.isChecked());
            }
        });
        return keep;
    }
    private String count(boolean mac){
        int n=SettingsShortcuts.count(app,mac,direct);
        return n+(n==1?" atajo":" atajos");
    }
    private void quality(TextView current,Consumer<Quality> save){
        SettingsSheet sheet=new SettingsSheet(app,"Calidad de imagen");
        String hint=computer==null?"Para conexiones nuevas por Tailscale.":"Se aplica al volver a conectar con "+computer+".";
        app.add(sheet.content,app.text(hint,14,theme.muted,false),0);
        for(Quality q:Quality.values()){
            String detail=q==Quality.HIGH?"Máximo detalle":q==Quality.BALANCED?"Uso diario":"Para redes lentas";
            LinearLayout option=app.stack(true);
            option.setPadding(dp(14),dp(11),dp(14),dp(11));
            boolean selected=q.label.contentEquals(current.getText());
            option.setSelected(selected);option.setFocusable(true);option.setScreenReaderFocusable(true);
            option.setBackground(app.ripple(selected?soft:theme.secondary,13));
            LinearLayout labels=app.stack(false);app.fill(option,labels);
            app.add(labels,app.text(q.label,16,selected?green:theme.ink,true),0);
            app.add(labels,app.text(detail+" · "+q.mbps+" Mbps",14,theme.muted,false),2);
            if(selected)option.addView(glyph("check",green,22),dp(24),dp(24));
            option.setOnClickListener(v->{save.accept(q);current.setText(q.label);sheet.dismiss();});
            app.add(sheet.content,option,9);
        }
        sheet.show();
    }
    private void cursor(LinearLayout display){
        divider(display);
        TextView title=app.text("Cursor",16,theme.ink,true);
        app.mark(title,"cursor",theme.ink);title.setCompoundDrawablePadding(dp(17));
        title.setPadding(dp(14),dp(11),0,dp(10));app.add(display,title,0);
        LinearLayout options=app.stack(true);
        options.setPadding(dp(12),0,dp(12),dp(12));
        app.add(display,options,0);
        for(int i=0;i<PointerDesign.LABELS.length;i++){
            int style=i;
            LinearLayout tile=app.stack(false);tile.setGravity(Gravity.CENTER);
            tile.setFocusable(true);
            tile.setPadding(dp(2),dp(3),dp(2),dp(8));
            tile.setContentDescription(PointerDesign.LABELS[i]+(style==2?", clic en el centro":", clic en la punta"));
            if(i>0)options.addView(new Space(app),dp(8),1);
            app.fill(options,tile);
            PointerLayer demo=new PointerLayer(app,style,true);
            tile.addView(demo,-1,dp(45));
            TextView label=app.text(PointerDesign.LABELS[i],14,theme.ink,true);label.setGravity(Gravity.CENTER);
            app.add(tile,label,0);
            tile.setOnClickListener(v->{
                prefs.edit().putInt("pointer.style",style).apply();
                highlightCursor(options);demo.click(false);
            });
        }
        highlightCursor(options);
    }
    private void highlightCursor(LinearLayout options){
        int current=app.cursorStyle();
        for(int i=0;i<PointerDesign.LABELS.length;i++){
            LinearLayout tile=(LinearLayout)options.getChildAt(i*2);
            boolean selected=i==current;
            tile.setSelected(selected);
            GradientDrawable bg=app.shape(selected?soft:theme.secondary,13);
            if(selected)bg.setStroke(dp(2),green);
            tile.setBackground(bg);tile.setForeground(app.ripple(0,13));
            ((TextView)tile.getChildAt(1)).setTextColor(selected?green:theme.ink);
        }
    }
}
