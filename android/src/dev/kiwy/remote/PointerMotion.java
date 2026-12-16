package dev.kiwy.remote;

/** Gemini motion curves. Rows are milliseconds, X/Y scale, rotation in degrees, highlight. */
enum PointerMotion {
    TAP(new float[][]{
        {0.0f,1.0f,1.0f,0.0f,0.0f},
        {35.0f,0.88f,1.06f,-1.0f,0.75f},
        {85.0f,1.04f,0.96f,1.0f,0.3f},
        {130.0f,0.99f,1.01f,0.0f,0.05f},
        {165.0f,1.0f,1.0f,0.0f,0.0f},
    }),
    SECONDARY(new float[][]{
        {0.0f,1.0f,1.0f,0.0f,0.0f},
        {50.0f,0.86f,1.08f,5.0f,0.8f},
        {110.0f,1.03f,0.97f,-2.0f,0.25f},
        {160.0f,0.99f,1.01f,1.0f,0.05f},
        {200.0f,1.0f,1.0f,0.0f,0.0f},
    }),
    GRAB(new float[][]{
        {0.0f,1.0f,1.0f,0.0f,0.0f},
        {45.0f,0.84f,1.08f,-5.0f,0.85f},
        {110.0f,0.92f,1.03f,-3.0f,0.5f},
        {180.0f,0.9f,1.05f,-4.0f,0.4f},
    }),
    RELEASE(new float[][]{
        {0.0f,0.9f,1.05f,-4.0f,0.4f},
        {55.0f,1.06f,0.94f,2.0f,0.65f},
        {120.0f,0.98f,1.02f,-1.0f,0.15f},
        {170.0f,1.01f,0.99f,0.0f,0.02f},
        {210.0f,1.0f,1.0f,0.0f,0.0f},
    });

    private final float[][] frames;
    final int duration;
    PointerMotion(float[][] frames){
        this.frames=frames;duration=(int)frames[frames.length-1][0];
    }

    // Monotone cubic interpolation. Zero velocity at local extrema avoids extra rebounds.
    private float slope(int i,int j){
        if(i==0 || i==frames.length-1)return 0;
        float[] a=frames[i-1],b=frames[i],c=frames[i+1];
        float before=(b[j]-a[j])/(b[0]-a[0]), after=(c[j]-b[j])/(c[0]-b[0]);
        return before*after<=0?0:2*before*after/(before+after);
    }
    void sample(float ms,float[] result){
        int i=0;
        while(i<frames.length-2 && ms>frames[i+1][0])i++;
        float[] a=frames[i],b=frames[i+1];
        float span=b[0]-a[0],u=Math.min(1,Math.max(0,(ms-a[0])/span));
        float v=1-u,s=u*u*(3-2*u);
        for(int j=1;j<=4;j++)
            result[j-1]=(1-s)*a[j]+s*b[j]+span*u*v*(v*slope(i,j)-u*slope(i+1,j));
    }
}
