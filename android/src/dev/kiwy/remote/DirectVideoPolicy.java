package dev.kiwy.remote;

/** Pure video capability gating and quality negotiation state machine for Direct sessions. */
final class DirectVideoPolicy {
    static final class Capabilities {
        static final Capabilities NONE=new Capabilities(false,false,false);
        final boolean canRequest,canApply,extended;

        Capabilities(boolean canRequest,boolean canApply,boolean extended){
            this.canRequest=canRequest;
            this.canApply=canApply;
            this.extended=extended;
        }

        boolean videoSettings(){return canRequest || canApply;}

        int peerLimit(Object advertised){return VideoProfile.peerLimit(advertised,extended);}

        int hostLimit(int displayLimit){return extended?VideoProfile.displayLimit(displayLimit):60;}
    }

    interface Delegate {
        boolean canRequest();
        boolean sendConfig(int serial,VideoProfile profile);
        void scheduleTimeout();
        void cancelTimeout();
        void setFPSLimit(int limit);
        void showProfile(VideoProfile profile,boolean applying);
        void status(String message);
        void rememberPreference(VideoProfile preferred);
    }

    static Capabilities capabilities(boolean verified,boolean host,Object videoV,Object fpsV){
        if(!verified || !isOne(videoV))return Capabilities.NONE;
        return new Capabilities(!host,host,isOne(fpsV));
    }

    static boolean canApplyConfig(Capabilities caps,Object serial,VideoProfile value,int displayLimit){
        if(caps==null || !caps.canApply || !(serial instanceof Integer) || ((Integer)serial).intValue()<=0 || value==null)
            return false;
        return value.rate<=caps.hostLimit(displayLimit);
    }

    private static boolean isOne(Object value){
        return value instanceof Integer && ((Integer)value).intValue()==1;
    }

    private final Delegate delegate;
    private VideoProfile active=VideoProfile.AUTO;
    private VideoProfile preferred=VideoProfile.AUTO;
    private VideoProfile pendingVideo,pendingRequest,pendingPreference;
    private int serial,hostLimit=60,viewerLimit=60,pendingLimit=60;
    private boolean waiting,limitsChangedDuringRequest;

    DirectVideoPolicy(Delegate delegate){this.delegate=delegate;}

    VideoProfile activeProfile(){return active;}
    VideoProfile preferredProfile(){return preferred;}
    VideoProfile pendingProfile(){return pendingVideo;}
    VideoProfile pendingPreference(){return pendingPreference;}
    int serial(){return serial;}
    int fpsLimit(){return Math.min(viewerLimit,hostLimit);}
    boolean waiting(){return waiting;}

    void setActiveProfile(VideoProfile value){
        if(value!=null)active=value;
    }

    boolean onHostLimit(int limit){
        if(hostLimit==limit)return false;
        hostLimit=limit;
        return true;
    }

    boolean onViewerLimit(int limit){
        if(viewerLimit==limit)return false;
        viewerLimit=limit;
        return true;
    }

    void start(VideoProfile savedPreference,int initialViewerLimit){
        preferred=savedPreference==null?VideoProfile.AUTO:savedPreference;
        viewerLimit=initialViewerLimit;
        adapt();
    }

    void adapt(){
        if(!delegate.canRequest())return;
        int limit=fpsLimit();
        delegate.setFPSLimit(limit);
        if(waiting){
            if(limit!=pendingLimit)limitsChangedDuringRequest=true;
            return;
        }
        if(pendingVideo!=null){
            send(pendingRequest,pendingPreference);
        }else if(!preferred.limited(limit).wire().equals(active.wire())){
            send(preferred,null);
        }
    }

    void request(VideoProfile next,boolean editingSize){
        if(next==null)return;
        send(next,editingSize?preferred.withLines(next):next);
    }

    private boolean send(VideoProfile requested,VideoProfile remember){
        if(!delegate.canRequest())return false;
        int limit=fpsLimit();
        VideoProfile next=requested.limited(limit);
        int nextSerial=serial+1;
        if(!delegate.sendConfig(nextSerial,next))return false;
        serial=nextSerial;
        if(!delegate.canRequest())return false;
        delegate.cancelTimeout();
        waiting=true;
        limitsChangedDuringRequest=false;
        pendingLimit=limit;
        pendingRequest=requested;
        pendingPreference=remember;
        pendingVideo=next;
        delegate.showProfile(next,true);
        delegate.scheduleTimeout();
        return true;
    }

    void onTimeout(){
        if(!delegate.canRequest() || pendingVideo==null || !waiting)return;
        // Unlock the menu but accept a late reply until the next request supersedes it.
        waiting=false;
        delegate.showProfile(active,false);
        delegate.status("El equipo no confirmó la calidad. Puedes volver a intentarlo.");
        if(limitsChangedDuringRequest)adapt();
    }

    void onResult(Object replySerial,boolean applied,VideoProfile actual){
        if(!delegate.canRequest() || pendingVideo==null)return;
        if(!(replySerial instanceof Integer) || ((Integer)replySerial).intValue()!=serial)return;
        delegate.cancelTimeout();
        if(actual!=null)active=actual;
        if(applied && actual!=null && actual.wire().equals(pendingVideo.wire())){
            if(pendingPreference!=null){
                preferred=pendingPreference;
                delegate.rememberPreference(preferred);
            }
        }else{
            delegate.status("No se confirmó la calidad. Vuelve a intentarlo.");
        }
        waiting=false;
        pendingVideo=pendingRequest=pendingPreference=null;
        delegate.showProfile(active,false);
        if(limitsChangedDuringRequest){
            limitsChangedDuringRequest=false;
            adapt();
        }
    }

    void reset(){
        delegate.cancelTimeout();
        active=VideoProfile.AUTO;
        preferred=VideoProfile.AUTO;
        pendingVideo=pendingRequest=pendingPreference=null;
        hostLimit=viewerLimit=pendingLimit=60;
        waiting=limitsChangedDuringRequest=false;
    }
}
