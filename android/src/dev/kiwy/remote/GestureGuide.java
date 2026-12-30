package dev.kiwy.remote;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.graphics.Typeface;
import android.provider.Settings;
import android.text.SpannableStringBuilder;
import android.text.Spanned;
import android.text.style.StyleSpan;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;

/** Use the same label that Android shows, even with multiple editions installed. */
final class GestureGuide {
    private GestureGuide(){}
    /** Inline so the user can still reach the local stop button while reading. */
    static final class Panel extends LinearLayout {
        private final TextView body;
        Panel(Activity app,KiwyTheme theme,boolean sharing){
            super(app);
            setOrientation(VERTICAL);
            float density=getResources().getDisplayMetrics().density;
            Button toggle=new Button(app);
            toggle.setText("Guía de gestos");toggle.setAllCaps(false);toggle.setTextSize(16);
            toggle.setTextColor(theme.ink);toggle.setMinHeight(Math.round(48*density));
            toggle.setBackgroundTintList(android.content.res.ColorStateList.valueOf(theme.secondary));
            toggle.setCompoundDrawables(new Glyph("gestures",theme.accent,Math.round(21*density)),null,null,null);
            toggle.setCompoundDrawablePadding(Math.round(6*density));
            addView(toggle,-1,-2);
            body=new TextView(app);
            body.setTextColor(theme.ink);body.setTextSize(15);body.setLineSpacing(2*density,1);
            int pad=Math.round(8*density);
            body.setPadding(pad,pad,pad,pad);
            body.setAccessibilityPaneTitle("Guía de gestos");
            body.setText(instructions(sharing));body.setVisibility(View.GONE);
            addView(body,-1,-2);
            toggle.setOnClickListener(v->{
                boolean show=!expanded();
                toggle.setText(show?"Ocultar guía":"Guía de gestos");
                body.setVisibility(show?View.VISIBLE:View.GONE);
            });
        }
        boolean expanded(){return body.getVisibility()==View.VISIBLE;}
    }
    private static void section(SpannableStringBuilder out,String title,String detail){
        if(out.length()>0)out.append("\n\n");
        out.append(title,new StyleSpan(Typeface.BOLD),Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        out.append('\n').append(detail);
    }
    private static CharSequence instructions(boolean sharing){
        SpannableStringBuilder out=new SpannableStringBuilder();
        if(sharing){
            section(out,"Desde una Mac",
                "• Clic izquierdo para tocar.\n• Mantén el clic un segundo y suelta para una pulsación larga.\n"+
                "• Arrastra y suelta para deslizar en línea recta.\n• Usa la rueda o desliza dos dedos en el trackpad para desplazar la lista bajo el puntero.");
        }
        section(out,sharing?"Desde otro Android":"Puntero y toques",
            "Mueve el cursor con un dedo y toca para pulsar ahí. Para deslizar, mantén el dedo quieto hasta iniciar el arrastre, mueve y suelta.");
        section(out,sharing?"Dos dedos en Android":"Con dos dedos",
            "Deslízalos juntos para desplazar la lista. Sepáralos o júntalos para cambiar el zoom solo en el visor de Android.");
        section(out,"Si no responde",
            "Suelta antes de tres segundos. Evita los bordes, Kiwy, Ajustes y los avisos de permisos. Android no admite clic derecho ni teclado remoto en esta sesión.");
        if(sharing)section(out,"Para terminar",
            "«Retirar control» conserva la imagen. Para cerrar la sesión, toca «Detener» en la notificación de Kiwy o apaga la pantalla.");
        return out;
    }
    static String label(Activity app){
        PackageManager pm=app.getPackageManager();
        try{
            return pm.getServiceInfo(new ComponentName(app,AttendedGestures.class),0).loadLabel(pm).toString();
        }catch(PackageManager.NameNotFoundException missing){
            return app.getApplicationInfo().loadLabel(pm)+" · Gestos de asistencia";
        }
    }
    static void show(Activity app){
        boolean enabled=AttendedGestures.available();
        String steps=enabled?"Ya está activo. Para desactivarlo, abre Accesibilidad y busca el servicio de Kiwy.":
            "1. En Accesibilidad, entra en Apps descargadas o Servicios instalados.\n\n"+
            "2. Toca «"+label(app)+"» y activa Usar el servicio.\n\n"+
            "3. Vuelve a Kiwy. Al compartir, elige Ver y controlar para esa sesión.";
        new AlertDialog.Builder(app)
            .setTitle(enabled?"Gestos de asistencia activos":"Activa los gestos de Kiwy")
            .setMessage(steps+"\n\nPermite toques y deslizamientos durante una sesión autorizada. Kiwy usa el nombre de la app activa para evitar los controles del sistema. No lee el texto de tus ventanas.\n\nSi Android restringe este permiso o solo necesitas mostrar la pantalla, elige Solo ver.")
            .setNegativeButton("Cerrar",null)
            .setPositiveButton("Abrir Accesibilidad",(d,i)->{
                try{app.startActivity(new Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS));}
                catch(android.content.ActivityNotFoundException|SecurityException missing){
                    Toast.makeText(app,"Abre Ajustes → Accesibilidad → "+label(app),Toast.LENGTH_LONG).show();
                }
            }).show();
    }
}
