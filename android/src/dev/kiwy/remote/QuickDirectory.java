package dev.kiwy.remote;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.res.ColorStateList;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.text.Editable;
import android.text.InputType;
import android.text.TextUtils;
import android.text.TextWatcher;
import android.view.Gravity;
import android.view.View;
import android.widget.*;
import java.util.List;
import java.util.Locale;
import java.util.function.Consumer;

/** Local address book. Only the inactive home and devices page can edit trust. */
final class QuickDirectory {
    private final Activity app;
    private final KiwyTheme theme;
    private final QuickStore store;
    private final Consumer<String> dial;
    private final Runnable refresh;
    private final LinearLayout body;
    private final List<QuickProfile> peers;
    private final Button[] filters=new Button[3];
    private EditText search;
    private LinearLayout rows;
    private TextView empty;
    private int filter;

    static void render(Activity app,LinearLayout body,QuickStore store,boolean full,
                       Consumer<String> dial,Runnable showAll,Runnable refresh){
        new QuickDirectory(app,body,store,dial,refresh).show(full,showAll);
    }
    private QuickDirectory(Activity app,LinearLayout body,QuickStore store,Consumer<String> dial,Runnable refresh){
        this.app=app;this.body=body;this.store=store;this.dial=dial;this.refresh=refresh;
        theme=new KiwyTheme(app);peers=store.list();
    }
    private int dp(int n){return Math.round(n*app.getResources().getDisplayMetrics().density);}
    private GradientDrawable shape(int color,int radius){
        GradientDrawable bg=new GradientDrawable();bg.setColor(color);bg.setCornerRadius(dp(radius));return bg;
    }
    private RippleDrawable ripple(int color){
        return new RippleDrawable(ColorStateList.valueOf(theme.dark?0x30ffffff:0x20000000),shape(color,14),shape(0xffffffff,14));
    }
    private LinearLayout group(boolean horizontal){
        LinearLayout v=new LinearLayout(app);v.setOrientation(horizontal?LinearLayout.HORIZONTAL:LinearLayout.VERTICAL);
        v.setGravity(Gravity.CENTER_VERTICAL);return v;
    }
    private void add(LinearLayout parent,View child,int top){
        LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(-1,-2);p.topMargin=dp(top);parent.addView(child,p);
    }
    private void fill(LinearLayout parent,View child){parent.addView(child,new LinearLayout.LayoutParams(0,-2,1));}
    private TextView text(String label,int size,boolean bold){
        TextView v=new TextView(app);v.setText(label);v.setTextSize(size);v.setTag(size);
        v.setTextColor(bold?theme.ink:theme.muted);
        if(bold)v.setTypeface(Typeface.create("sans-serif-medium",Typeface.NORMAL));
        return v;
    }
    private Button button(String label,Runnable action){
        Button b=new Button(app);b.setText(label);b.setAllCaps(false);b.setTextSize(14);b.setTag(14);
        b.setMinWidth(dp(48));b.setMinimumWidth(dp(48));b.setMinHeight(dp(48));b.setMinimumHeight(dp(48));
        b.setStateListAnimator(null);b.setElevation(0);b.setPadding(dp(12),dp(6),dp(12),dp(6));
        b.setBackground(ripple(0));b.setTextColor(theme.accent);b.setOnClickListener(v->action.run());return b;
    }
    private ImageButton more(String label,View.OnClickListener onClick){
        ImageButton b=new ImageButton(app);b.setContentDescription(label);b.setImageDrawable(new Glyph("more",theme.ink,dp(22)));
        b.setBackground(ripple(0));b.setPadding(0,0,0,0);b.setOnClickListener(onClick);return b;
    }
    private void show(boolean full,Runnable showAll){
        if(full){
            tools();
        }else{
            // QuickStore normally puts saved devices first. Home is strictly chronological.
            peers.sort((a,b)->Long.compare(b.time,a.time));
            LinearLayout title=group(true);
            TextView header=text("Recientes",20,true);header.setAccessibilityHeading(true);fill(title,header);
            if(refresh!=null && showAll!=null && !peers.isEmpty())title.addView(button("Ver todos",showAll));
            add(body,title,18);
        }
        empty=text(peers.isEmpty()?"Aquí aparecerán los equipos a los que te conectes.":"Ningún equipo coincide con tu búsqueda o filtro.",15,false);
        empty.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        empty.setVisibility(peers.isEmpty()?View.VISIBLE:View.GONE);add(body,empty,8);
        if(!full && peers.isEmpty())return;
        rows=group(false);add(body,rows,0);
        int count=full?peers.size():Math.min(5,peers.size());
        for(int i=0;i<count;i++)add(rows,row(peers.get(i)),8);
        if(full)filter();
    }
    private void tools(){
        LinearLayout bar=group(true);
        search=new EditText(app);search.setSingleLine();search.setMinHeight(dp(50));
        search.setHint("Nombre, apodo o código");search.setContentDescription("Buscar equipos por nombre, apodo o código");
        search.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        search.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);search.setSaveEnabled(false);
        search.setTextSize(15);search.setTextColor(theme.ink);search.setHintTextColor(theme.muted);
        search.setBackground(shape(theme.secondary,14));search.setPadding(dp(12),dp(8),dp(10),dp(8));
        search.setCompoundDrawables(new Glyph("search",theme.muted,dp(19)),null,null,null);
        search.setCompoundDrawablePadding(dp(8));fill(bar,search);
        if(refresh!=null && !peers.isEmpty())bar.addView(more("Opciones de equipos",anchor->{
            PopupMenu popup=new PopupMenu(app,anchor);
            popup.getMenu().add("Borrar historial y guardados").setOnMenuItemClickListener(item->{
                confirm("¿Borrar historial y guardados?","Se eliminarán los equipos, apodos, miniaturas y accesos de confianza de este servidor. Tu código se conserva.","Borrar",store::clear);
                return true;
            });
            popup.show();
        }),dp(48),dp(48));
        add(body,bar,14);
        HorizontalScrollView strip=new HorizontalScrollView(app);strip.setHorizontalScrollBarEnabled(false);
        LinearLayout choices=group(true);strip.addView(choices);add(body,strip,12);
        String[] names={"Todos","Guardados","De confianza"};
        for(int i=0;i<filters.length;i++){
            final int index=i;
            filters[i]=button(names[i],()->{filter=index;filter();});choices.addView(filters[i]);
        }
        search.addTextChangedListener(new TextWatcher(){
            public void onTextChanged(CharSequence s,int start,int before,int count){}
            public void beforeTextChanged(CharSequence s,int start,int count,int after){}
            public void afterTextChanged(Editable s){if(rows!=null)filter();}
        });
    }
    private void filter(){
        for(int i=0;i<filters.length;i++){
            Button b=filters[i];b.setSelected(i==filter);b.setBackground(ripple(i==filter?theme.accent:0));
            b.setTextColor(i==filter?theme.onAccent:theme.muted);
        }
        String query=search.getText().toString().trim().toLowerCase(Locale.ROOT);
        String code=query.replaceAll("[ \u00a0\u202f-]","");
        int count=0;
        for(int i=0;i<peers.size();i++){
            QuickProfile p=peers.get(i);
            boolean match=(filter==0 || (filter==1?p.saved:store.enabled(p))) &&
                (p.name.toLowerCase(Locale.ROOT).contains(query) || p.alias.toLowerCase(Locale.ROOT).contains(query) ||
                (!code.isEmpty() && p.id.contains(code)));
            rows.getChildAt(i).setVisibility(match?View.VISIBLE:View.GONE);
            if(match)count++;
        }
        empty.setVisibility(count==0?View.VISIBLE:View.GONE);
    }
    private String when(long time){
        long minutes=(System.currentTimeMillis()-time)/60000;
        if(time<=0)return "Sin fecha";
        if(minutes<1)return "ahora";
        if(minutes<60)return "hace "+minutes+" min";
        if(minutes<1440)return "hace "+minutes/60+" h";
        if(minutes<2880)return "ayer";
        return "hace "+minutes/1440+" días";
    }
    private LinearLayout row(QuickProfile p){
        LinearLayout tile=group(true);
        GradientDrawable bg=shape(theme.card,16);bg.setStroke(dp(1),theme.border);tile.setBackground(bg);
        LinearLayout connect=group(true);connect.setPadding(dp(12),dp(12),dp(8),dp(12));fill(tile,connect);
        connect.setBackground(ripple(0));connect.setFocusable(true);
        connect.setOnClickListener(v->dial.accept(p.id));
        ImageView icon=new ImageView(app);icon.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        icon.setBackground(shape(theme.secondary,12));icon.setClipToOutline(true);
        Bitmap photo=p.saved && store.image(p).isFile()?BitmapFactory.decodeFile(store.image(p).getPath()):null;
        if(photo!=null){
            icon.setScaleType(ImageView.ScaleType.CENTER_CROP);icon.setImageBitmap(photo);
        }else{
            icon.setScaleType(ImageView.ScaleType.CENTER);
            icon.setImageDrawable(new Glyph(p.platform.equals("android")?"phone":"screen",theme.accent,dp(23)));
        }
        connect.addView(icon,dp(44),dp(44));
        LinearLayout labels=group(false);labels.setPadding(dp(12),0,0,0);fill(connect,labels);
        boolean trusted=store.enabled(p);
        TextView title=text(p.title(),16,true);title.setSingleLine();title.setEllipsize(TextUtils.TruncateAt.END);
        if(p.saved){
            title.setCompoundDrawables(null,null,new Glyph(trusted?"lock":"saved",theme.accent,dp(16)),null);
            title.setCompoundDrawablePadding(dp(5));
        }
        add(labels,title,0);
        String platform=p.platform.equals("macos")?"macOS":p.platform.equals("windows")?"Windows":"Android";
        String detail=platform+" · "+when(p.time);
        add(labels,text(detail,13,false),3);
        connect.setContentDescription("Conectar a "+p.title()+", "+detail+(trusted?", de confianza":p.saved?", guardado":""));
        if(refresh!=null)tile.addView(more("Opciones de "+p.title(),anchor->options(anchor,p)),dp(48),dp(48));
        return tile;
    }
    private void options(View anchor,QuickProfile p){
        PopupMenu menu=new PopupMenu(app,anchor);
        menu.getMenu().add(p.saved?"Editar apodo":"Guardar equipo").setOnMenuItemClickListener(item->{edit(p);return true;});
        if(p.saved){
            boolean trusted=store.enabled(p);
            menu.getMenu().add(trusted?"Quitar confianza":"Aceptar llamadas automáticamente")
                .setOnMenuItemClickListener(item->{trust(p,!trusted);return true;});
        }
        menu.getMenu().add("Olvidar equipo").setOnMenuItemClickListener(item->{
            confirm("¿Olvidar este equipo?",p.title()+" · "+QuickProfile.group(p.id)+"\n\nSe eliminarán su apodo, miniatura y acceso de confianza.","Olvidar",()->store.forget(p));
            return true;
        });
        menu.show();
    }
    private boolean visible(){return body.isAttachedToWindow() && !app.isFinishing() && !app.isDestroyed();}
    private void confirm(String title,String message,String action,Runnable change){
        new AlertDialog.Builder(app).setTitle(title).setMessage(message).setNegativeButton("Cancelar",null)
            .setPositiveButton(action,(d,i)->{if(visible()){change.run();refresh.run();}}).show();
    }
    private void edit(QuickProfile p){
        EditText alias=new EditText(app);alias.setSingleLine(true);alias.setText(p.alias);alias.setHint("Apodo opcional");
        alias.setContentDescription("Apodo del equipo");alias.setSaveEnabled(false);alias.setMinHeight(dp(48));
        FrameLayout box=new FrameLayout(app);box.setPadding(dp(22),dp(6),dp(22),0);box.addView(alias,-1,-2);
        AlertDialog dialog=new AlertDialog.Builder(app).setTitle(p.saved?"Editar apodo":"Guardar equipo")
            .setMessage(p.name+" · "+QuickProfile.group(p.id)).setView(box)
            .setNegativeButton("Cancelar",null).setPositiveButton("Guardar",null).show();
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v->{
            if(!visible())return;
            try{
                String value=alias.getText().toString().trim();
                p.alias=value.isEmpty()?"":QuickProfile.clean(value);p.saved=true;
                store.remember(p);dialog.dismiss();refresh.run();
            }catch(IllegalArgumentException e){alias.setError("Usa un apodo de hasta 48 caracteres.");}
        });
    }
    private void trust(QuickProfile p,boolean allow){
        String peer=(p.alias.isEmpty()?p.name:p.alias+" ("+p.name+")")+" · "+QuickProfile.group(p.id);
        if(!allow){
            confirm("¿Quitar confianza?",peer+"\n\nVolverás a confirmar cada llamada de este equipo.","Quitar confianza",()->store.revoke(p));
            return;
        }
        String proof=store.proofFor(p),own=store.localFor(p),known=store.knownNumber();
        if(own==null || (known!=null && !known.equals(own))){
            new AlertDialog.Builder(app).setTitle("Verifica este equipo")
                .setMessage("Confirma una llamada con este equipo antes de activar la aceptación automática.")
                .setPositiveButton("Entendido",null).show();return;
        }
        String origin=store.prefs.getString("origin",QuickLobby.DEFAULT_ORIGIN);
        confirm("¿Aceptar llamadas automáticamente?",peer+"\n"+origin+"\n\nEste Android"+
            (store.prefs.getBoolean("hideFixed",false)?"":" ("+QuickProfile.group(own)+")")+
            " aceptará las llamadas de ese equipo mientras esté desbloqueado y tu código esté activo en primer plano. Compartir pantalla, dar control y recibir archivos seguirán pidiendo permiso.",
            "Activar",()->{
                if(!store.allow(p,proof))Toast.makeText(app,"La identidad cambió. Vuelve a verificar el equipo.",Toast.LENGTH_LONG).show();
            });
    }
}
