package dev.kiwy.remote;

import android.app.Activity;
import android.content.res.ColorStateList;
import android.graphics.*;
import android.graphics.drawable.*;
import android.text.InputType;
import android.view.*;
import android.view.inputmethod.EditorInfo;
import android.widget.*;
import java.util.function.Consumer;

/** Same controls before and after going online. A displayed number never enables incoming calls. */
final class QuickHome {
    private final Activity app;
    private final KiwyTheme theme;
    private final String number;
    private static final int MINT=0xff76ff26;

    QuickHome(Activity app,String number){
        this.app=app;this.number=number;theme=new KiwyTheme(app);
    }
    private int dp(int size){return Math.round(size*app.getResources().getDisplayMetrics().density);}
    private GradientDrawable surface(int color,int radius){
        GradientDrawable bg=new GradientDrawable();bg.setCornerRadius(dp(radius));bg.setColor(color);return bg;
    }
    private LinearLayout card(boolean dark){
        LinearLayout box=new LinearLayout(app);box.setOrientation(LinearLayout.VERTICAL);
        box.setPadding(dp(18),dp(16),dp(18),dp(16));
        GradientDrawable bg=surface(theme.card,20);
        if(dark){
            bg.setOrientation(GradientDrawable.Orientation.TL_BR);
            bg.setColors(new int[]{0xff223026,0xff161d1b,0xff15171a});
        }
        bg.setStroke(dp(1),dark?0xff344237:theme.border);box.setBackground(bg);return box;
    }
    private void add(LinearLayout box,View v,int margin){
        LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(-1,-2);p.topMargin=dp(margin);box.addView(v,p);
    }
    private TextView text(String value,int color,int size,boolean bold){
        TextView t=new TextView(app);t.setText(value);t.setTextColor(color);t.setTextSize(size);
        if(bold)t.setTypeface(Typeface.create("sans-serif-medium",Typeface.NORMAL));
        return t;
    }
    private Button action(String title,int bg,int color,Runnable click){
        Button b=new Button(app);b.setText(title);b.setAllCaps(false);b.setTextColor(color);
        b.setTypeface(Typeface.create("sans-serif-medium",Typeface.NORMAL));b.setTextSize(16);
        b.setMinHeight(dp(48));b.setMinimumHeight(dp(48));b.setPadding(dp(10),dp(8),dp(10),dp(8));
        b.setStateListAnimator(null);b.setElevation(0);
        b.setBackground(new RippleDrawable(ColorStateList.valueOf(color==Color.BLACK?0x28000000:0x33ffffff),
            surface(bg,14),surface(Color.WHITE,14)));
        b.setOnClickListener(v->click.run());return b;
    }
    LinearLayout local(boolean active,Runnable toggle){return local(active,false,toggle,null,null);}
    LinearLayout local(boolean active,boolean background,Runnable toggle,Runnable temporary,Runnable reveal){
        LinearLayout box=card(true);
        LinearLayout row=new LinearLayout(app);row.setGravity(Gravity.CENTER_VERTICAL);
        TextView title=text("Tu ID fijo",Color.WHITE,18,true);title.setAccessibilityHeading(true);
        title.setCompoundDrawables(new Glyph("phone",MINT,dp(21)),null,null,null);
        title.setCompoundDrawablePadding(dp(7));row.addView(title,new LinearLayout.LayoutParams(0,-2,1));
        TextView status=text(active?"Disponible":background?"Conectando…":"Inactivo",active?MINT:0xffcdd3d0,13,true);
        status.setBackground(surface(active?0xff254027:0x19ffffff,16));
        status.setPadding(dp(11),dp(4),dp(11),dp(4));row.addView(status);add(box,row,0);
        if(number!=null){
            TextView code=text(QuickProfile.group(number),Color.WHITE,30,true);
            code.setTextDirection(View.TEXT_DIRECTION_LTR);code.setMaxLines(1);
            code.setTypeface(Typeface.create("monospace",Typeface.BOLD));
            code.setAutoSizeTextTypeUniformWithConfiguration(14,30,1,android.util.TypedValue.COMPLEX_UNIT_SP);
            code.setContentDescription(number.replace(""," ").trim());code.setTextIsSelectable(true);
            add(box,code,10);
        }
        String help=reveal!=null?"Tu ID fijo está oculto.":background?"Recibirás las solicitudes por notificación.":active?"Deja esta pantalla abierta para recibir llamadas.":
            number==null?"Actívalo para recibir solicitudes en este Android.":"Actívalo para recibir llamadas.";
        add(box,text(help,0xffced6d2,14,false),number==null?10:4);
        if(reveal!=null)add(box,action("Mostrar ID fijo",0x20ffffff,Color.WHITE,reveal),12);
        if(reveal==null || background)add(box,action(background?"Detener recepción":active?"Desactivar ID fijo":"Activar ID fijo",
            active || background?0x20ffffff:MINT,active || background?Color.WHITE:Color.BLACK,toggle),14);
        if(temporary!=null)add(box,action("Crear ID temporal",0x20ffffff,Color.WHITE,temporary),8);
        return box;
    }
    LinearLayout remote(Consumer<String> connect){
        LinearLayout box=card(false);
        TextView title=text("Conectar a otro equipo",theme.ink,19,true);title.setAccessibilityHeading(true);
        add(box,title,0);
        EditText field=new EditText(app);field.setId(View.generateViewId());title.setLabelFor(field.getId());
        field.setSingleLine();field.setMinHeight(dp(52));field.setHint("Código de 12 dígitos");
        field.setTextSize(18);field.setTextColor(theme.ink);field.setHintTextColor(theme.muted);
        field.setBackground(surface(theme.secondary,13));field.setPadding(dp(14),dp(10),dp(10),dp(10));
        // Keep spaces when pasting a grouped code. Validate the entire input before dialing.
        field.setRawInputType(InputType.TYPE_CLASS_NUMBER);field.setTextDirection(View.TEXT_DIRECTION_LTR);
        field.setSaveEnabled(false);field.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);
        field.setImeOptions(EditorInfo.IME_ACTION_GO|EditorInfo.IME_FLAG_NO_EXTRACT_UI);
        add(box,field,12);
        Runnable call=()->{
            String dest;
            try{dest=QuickProfile.destination(field.getText().toString(),number);}
            catch(IllegalArgumentException invalid){field.requestFocus();field.setError(invalid.getMessage());return;}
            connect.accept(dest);
        };
        field.setOnEditorActionListener((v,id,key)->{
            if(id!=EditorInfo.IME_ACTION_GO && (key==null || key.getKeyCode()!=KeyEvent.KEYCODE_ENTER))return false;
            if(key==null || key.getAction()==KeyEvent.ACTION_DOWN && key.getRepeatCount()==0)call.run();
            return true;
        });
        add(box,action("Conectar",theme.accent,theme.onAccent,call),12);
        return box;
    }
}
