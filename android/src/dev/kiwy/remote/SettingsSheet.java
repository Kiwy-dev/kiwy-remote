package dev.kiwy.remote;

import android.app.Dialog;
import android.graphics.Color;
import android.graphics.drawable.ColorDrawable;
import android.view.*;
import android.widget.*;

/** A short editor with a fixed title, scrollable choices and a reachable action bar. */
final class SettingsSheet extends Dialog {
    final LinearLayout content,actions;

    SettingsSheet(MainActivity app,String title){
        super(app);
        requestWindowFeature(Window.FEATURE_NO_TITLE);
        Window window=getWindow();
        window.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE);
        window.setGravity(Gravity.BOTTOM|Gravity.CENTER_HORIZONTAL);
        window.setDimAmount(.52f);
        setCanceledOnTouchOutside(true);

        LinearLayout panel=new LinearLayout(app){
            @Override protected void onMeasure(int width,int height){
                int w=Math.min(MeasureSpec.getSize(width),app.dp(540));
                super.onMeasure(MeasureSpec.makeMeasureSpec(w,MeasureSpec.EXACTLY),height);
            }
        };
        panel.setOrientation(LinearLayout.VERTICAL);
        panel.setBackground(app.shape(app.theme.card,22));
        panel.setPadding(app.dp(18),app.dp(8),app.dp(18),app.dp(14));
        panel.setAccessibilityPaneTitle(title);
        LinearLayout header=app.stack(true);
        TextView heading=app.text(title,20,app.theme.ink,true);
        heading.setAccessibilityHeading(true);
        app.fill(header,heading);
        header.addView(app.icon("close","Cerrar",app.theme.muted,this::dismiss));
        app.add(panel,header,0);
        ScrollView scroll=new ScrollView(app);
        scroll.setOverScrollMode(View.OVER_SCROLL_IF_CONTENT_SCROLLS);
        content=app.stack(false);scroll.addView(content);
        panel.addView(scroll,new LinearLayout.LayoutParams(-1,-2,1));
        actions=app.stack(true);
        app.add(panel,actions,0);
        FrameLayout frame=new FrameLayout(app);
        frame.setPadding(0,app.dp(8),0,0);
        frame.setOnClickListener(v->dismiss());
        frame.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        panel.setClickable(true);
        frame.addView(panel,new FrameLayout.LayoutParams(-1,-2,Gravity.CENTER_HORIZONTAL|Gravity.BOTTOM));
        setContentView(frame);
        window.setLayout(-1,-2);
    }
}
