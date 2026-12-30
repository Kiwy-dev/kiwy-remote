package dev.kiwy.remote;

import android.content.Intent;
import android.media.projection.MediaProjection;
import android.os.Handler;
import android.os.Looper;
import android.util.DisplayMetrics;
import android.view.WindowManager;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.Collections;
import org.webrtc.*;
import org.json.JSONArray;

/** Send-only video. The one optional ordered channel carries attended gestures. */
final class ShareMedia implements PeerConnection.Observer,DataChannel.Observer {
    private final ShareSession owner;
    private final Handler main=new Handler(Looper.getMainLooper());
    private EglBase egl;
    private PeerConnectionFactory factory;
    private PeerConnection pc;
    private SurfaceTextureHelper texture;
    private ScreenCapturerAndroid capturer;
    private VideoSource source;
    private VideoTrack video;
    private DataChannel channel;
    private boolean local,offered,closing,granted;
    private int width,height,retries,previousWidth,previousHeight,frameChecks;
    private int captureWidth,captureHeight;
    private VideoProfile profile=VideoProfile.AUTO;
    ShareMedia(ShareSession owner){this.owner=owner;}
    private void ui(Runnable run){main.post(()->{if(!closing && ShareSession.current==owner)run.run();});}
    private void fail(){ui(()->owner.stop("La asistencia terminó. Vuelve a vincular los equipos."));}
    @SuppressWarnings("deprecation")
    void start(ShareProjection app,Intent permission,JSONArray servers,boolean input){
        DisplayMetrics metrics=new DisplayMetrics();
        app.getSystemService(WindowManager.class).getDefaultDisplay().getRealMetrics(metrics);
        width=metrics.widthPixels;height=metrics.heightPixels;
        PeerConnectionFactory.initialize(PeerConnectionFactory.InitializationOptions.builder(app.getApplicationContext()).createInitializationOptions());
        egl=EglBase.create();
        // libwebrtc constructs a receive stream even for a send-only transceiver.
        PeerConnectionFactory.Builder builder=PeerConnectionFactory.builder()
            .setVideoEncoderFactory(new DefaultVideoEncoderFactory(egl.getEglBaseContext(),true,true))
            .setVideoDecoderFactory(new DefaultVideoDecoderFactory(egl.getEglBaseContext()));
        String trials=VideoProfile.sendFieldTrials();
        if(!trials.isEmpty())builder.setFieldTrials(trials);
        factory=builder.createPeerConnectionFactory();
        PeerConnection.RTCConfiguration cfg=new PeerConnection.RTCConfiguration(PairingViewer.servers(servers));
        cfg.sdpSemantics=PeerConnection.SdpSemantics.UNIFIED_PLAN;
        pc=factory.createPeerConnection(cfg,this);
        if(pc==null){fail();return;}
        pc.setAudioPlayout(false);pc.setAudioRecording(false);
        capturer=new ScreenCapturerAndroid(permission,new MediaProjection.Callback(){
            public void onStop(){ui(()->owner.stop("Android detuvo la captura."));}
            public void onCapturedContentResize(int w,int h){
                ui(()->{
                    if(w!=width || h!=height)owner.revokeControl();
                    if(w>0 && h>0)resize(w,h,false);
                });
            }
            public void onCapturedContentVisibilityChanged(boolean visible){if(!visible)ui(owner::revokeControl);}
        });
        texture=SurfaceTextureHelper.create("KiwyScreen",egl.getEglBaseContext());
        source=factory.createVideoSource(true);
        capturer.initialize(texture,app,source.getCapturerObserver());
        resize(width,height,true);
        video=factory.createVideoTrack("screen",source);
        RtpTransceiver.RtpTransceiverInit options=new RtpTransceiver.RtpTransceiverInit(
            RtpTransceiver.RtpTransceiverDirection.SEND_ONLY,Collections.singletonList("kiwy-screen"));
        if(pc.addTransceiver(video,options)==null){fail();return;}
        if(input){
            DataChannel.Init init=new DataChannel.Init();init.ordered=true;
            channel=pc.createDataChannel("kiwy-input-v1",init);
            if(channel==null){fail();return;}
            channel.registerObserver(this);
        }
        pc.createOffer(new SDP(){
            public void onCreateSuccess(SessionDescription desc){
                ui(()->pc.setLocalDescription(new SDP(){
                    public void onSetSuccess(){ui(()->{
                        local=true;sendOffer();
                        if(owner.isDirect() && !closing && !offered)
                            DirectGather.watch(main,pc,()->!closing && !offered && ShareSession.current==owner,
                                               ()->sendOffer(true));
                    });}
                },desc));
            }
        },new MediaConstraints());
    }
    private void resize(int w,int h,boolean first){
        captureWidth=w;captureHeight=h;
        try{configure(profile,first);}catch(RuntimeException e){fail();}
    }
    boolean applyVideo(VideoProfile value){
        if(closing || source==null || capturer==null || value==null)return false;
        if(profile.wire().equals(value.wire()))return true;
        try{configure(value,false);profile=value;return true;}
        catch(RuntimeException e){
            try{configure(profile,false);}catch(RuntimeException failed){fail();}
            return false;
        }
    }
    private void configure(VideoProfile value,boolean first){
        int[] dimensions=value.fit(captureWidth,captureHeight);
        int x=dimensions[0],y=dimensions[1];
        // ScreenCapturerAndroid ignores the fps argument. Apply the cap before encoding too.
        source.adaptOutputFormat(x,y,value.fps());
        if(first)capturer.startCapture(x,y,value.fps());
        else if(previousWidth!=x || previousHeight!=y)capturer.changeCaptureFormat(x,y,value.fps());
        previousWidth=x;previousHeight=y;
    }
    private abstract class SDP implements SdpObserver {
        public void onSetSuccess(){}
        public void onCreateSuccess(SessionDescription d){}
        public void onCreateFailure(String error){fail();}
        public void onSetFailure(String error){fail();}
    }
    private void sendOffer(){sendOffer(false);}
    private void sendOffer(boolean snapshot){
        if(closing || !local || offered || (!snapshot && pc.iceGatheringState()!=PeerConnection.IceGatheringState.COMPLETE))return;
        String sdp=pc.getLocalDescription().description;
        if(!sdp.contains("a=candidate:") && retries++<6){
            main.postDelayed(this::sendOffer,250);return;
        }
        if(!PairingPolicy.videoOffer(sdp) || !sdp.contains("a=candidate:") || !sdp.contains("a=sendonly")){fail();return;}
        offered=true;owner.offer(sdp);
    }
    void answer(String sdp){
        if(!offered || !PairingPolicy.videoOffer(sdp) || !sdp.contains("a=recvonly") ||
           (channel==null && sdp.contains("m=application"))){fail();return;}
        pc.setRemoteDescription(new SDP(){},new SessionDescription(SessionDescription.Type.ANSWER,sdp));
    }
    public void onIceGatheringChange(PeerConnection.IceGatheringState state){
        if(state==PeerConnection.IceGatheringState.COMPLETE)ui(this::sendOffer);
    }
    public void onIceConnectionChange(PeerConnection.IceConnectionState state){
        switch(state){
            case CONNECTED: case COMPLETED:ui(()->{owner.connected();allow();});break;
            case FAILED: case CLOSED: case DISCONNECTED:fail();break;
            default:break;
        }
    }
    private void allow(){
        if(channel==null || !owner.connected || !owner.control || granted || channel.state()!=DataChannel.State.OPEN)return;
        if(!AttendedGestures.available()){owner.revokeControl();return;}
        if(capturer.getNumCapturedFrames()==0){
            if(frameChecks++<30)main.postDelayed(this::allow,100);
            else owner.revokeControl();
            return;
        }
        granted=notifyControl(true);
        if(!granted){owner.revokeControl();return;}
        // Peer observers can be registered one UI turn after channel open.
        for(int wait:new int[]{250,1100})main.postDelayed(()->{
            if(!closing && owner==ShareSession.current && owner.connected && owner.control && granted)notifyControl(true);
        },wait);
    }
    private boolean notifyControl(boolean enabled){
        if(channel==null || channel.state()!=DataChannel.State.OPEN)return false;
        String command=PairAPI.json("type","control","enabled",enabled).toString();
        return channel.send(new DataChannel.Buffer(ByteBuffer.wrap(command.getBytes(StandardCharsets.UTF_8)),false));
    }
    public void onStateChange(){
        ui(()->{
            if(channel==null)return;
            if(channel.state()==DataChannel.State.OPEN)allow();
            else if(channel.state()!=DataChannel.State.CONNECTING)owner.revokeControl();
        });
    }
    public void onMessage(DataChannel.Buffer message){
        int count=message.data.remaining();
        if(!message.binary || count<1 || count>15){ui(AttendedGestures::release);return;}
        byte[] value=new byte[count];message.data.get(value);
        ui(()->{if(granted)AttendedGestures.apply(owner,value,width,height);});
    }
    public void onBufferedAmountChange(long amount){}
    public void onSignalingChange(PeerConnection.SignalingState state){}
    public void onIceConnectionReceivingChange(boolean connected){}
    public void onIceCandidate(IceCandidate candidate){}
    public void onIceCandidatesRemoved(IceCandidate[] candidates){}
    public void onDataChannel(DataChannel other){fail();}
    public void onAddStream(MediaStream stream){}
    public void onRemoveStream(MediaStream stream){}
    public void onRenegotiationNeeded(){}
    void revoke(){
        granted=false;
        if(channel!=null){notifyControl(false);channel.unregisterObserver();channel.close();}
    }
    void close(){
        closing=true;main.removeCallbacksAndMessages(null);
        if(channel!=null){revoke();channel.dispose();channel=null;}
        if(capturer!=null){
            try{capturer.stopCapture();}catch(RuntimeException ignored){}
            capturer.dispose();
        }
        if(pc!=null)pc.dispose();
        if(video!=null)video.dispose();
        if(source!=null)source.dispose();
        if(texture!=null)texture.dispose();
        if(factory!=null)factory.dispose();
        if(egl!=null)egl.release();
    }
}
