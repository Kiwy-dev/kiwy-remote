package dev.kiwy.remote;

/** Physical scan codes with extended keys preserved for the native client. */
final class RemoteKey {
    private static final int[] LETTERS={30,48,46,32,18,33,34,35,23,36,37,38,50,49,24,25,16,19,31,20,22,47,17,45,21,44};
    static int scan(String code){
        switch(code){
            case "Escape":return 1;
            case "Enter":return 28;
            case "Tab":return 15;
            case "Backspace":return 14;
            case "Delete":return 0xe053;
            case "Insert":return 0xe052;
            case "ArrowLeft":return 0xe04b;
            case "ArrowRight":return 0xe04d;
            case "ArrowUp":return 0xe048;
            case "ArrowDown":return 0xe050;
            case "Home":return 0xe047;
            case "End":return 0xe04f;
            case "PageUp":return 0xe049;
            case "PageDown":return 0xe051;
            case "F11":return 87;
            case "F12":return 88;
        }
        if(code.matches("Key[A-Z]"))return LETTERS[code.charAt(3)-'A'];
        if(code.matches("F([1-9]|10)"))return 58+Integer.parseInt(code.substring(1));
        return 0;
    }
    static int[] chord(String code,int mods){
        int scan=scan(code);
        if(scan==0)return new int[0];
        int[] result=new int[1+Integer.bitCount(mods&15)];
        int i=0;
        if((mods&1)!=0)result[i++]=42;
        if((mods&2)!=0)result[i++]=29;
        if((mods&4)!=0)result[i++]=56;
        if((mods&8)!=0)result[i++]=0xe05b;
        result[i]=scan;
        return result;
    }
}
