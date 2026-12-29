package dev.kiwy.remote;

import android.content.Context;
import android.content.res.Configuration;
import android.graphics.Color;

/** Keep UI colors separate from remote content, which must never be recolored. */
final class KiwyTheme {
    final boolean dark;
    final int page,card,ink,muted,accent,onAccent,secondary,border,highlight;
    KiwyTheme(Context context){
        int mode=context.getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK;
        dark=mode==Configuration.UI_MODE_NIGHT_YES;
        page=dark?0xff101114:Color.WHITE;
        card=dark?0xff191a1e:Color.WHITE;
        ink=dark?0xfffafafa:0xff101114;
        muted=dark?0xffc2c5cb:0xff50535a;
        accent=dark?0xff66ff00:Color.BLACK;
        onAccent=dark?Color.BLACK:Color.WHITE;
        secondary=dark?0xff292b30:0xffeeeff1;
        border=dark?0xff383b41:0xffdfe1e4;
        highlight=dark?0xff66ff00:Color.WHITE;
    }
}
