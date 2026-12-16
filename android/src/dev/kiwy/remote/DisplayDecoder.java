package dev.kiwy.remote;

import android.media.MediaCodecInfo;
import android.media.MediaCodecInfo.CodecCapabilities;
import android.media.MediaCodecInfo.CodecProfileLevel;
import android.media.MediaCodecList;
import android.media.MediaFormat;
import android.os.Build;
import java.util.HashMap;
import java.util.Map;
import org.webrtc.*;

/** WebRTC normally advertises AVC 3.1. Only advertise more if hardware can decode it. */
final class DisplayDecoder implements VideoDecoderFactory {
    private final DefaultVideoDecoderFactory delegate;
    private final VideoCodecInfo[] codecs;
    final Quality.Size size;

    DisplayDecoder(EglBase.Context egl,Quality quality,int width,int height){
        delegate=new DefaultVideoDecoderFactory(egl);
        codecs=delegate.getSupportedCodecs();
        CodecCapabilities hardware=avc();
        size=quality.fit(width,height,(w,h,level)->supported(hardware,w,h,level));
        if(size.level<=31)return;
        for(int i=0;i<codecs.length;i++){
            VideoCodecInfo info=codecs[i];
            if(!"H264".equalsIgnoreCase(info.name))continue;
            String id=info.params.get("profile-level-id");
            String upgraded=Quality.profile(id,size.level);
            if(id==null || id.equals(upgraded))continue;
            boolean high=id.startsWith("64");
            if(!supportsProfile(hardware,size.level,high))continue;
            Map<String,String> params=new HashMap<>(info.params);
            params.put("profile-level-id",upgraded);
            codecs[i]=new VideoCodecInfo(info.name,params,info.scalabilityModes);
        }
    }
    private static CodecCapabilities avc(){
        if(Build.VERSION.SDK_INT<29)return null;
        try{
            for(MediaCodecInfo codec:new MediaCodecList(MediaCodecList.REGULAR_CODECS).getCodecInfos()){
                if(codec.isEncoder() || !codec.isHardwareAccelerated() || codec.isAlias())continue;
                for(String type:codec.getSupportedTypes())if(MediaFormat.MIMETYPE_VIDEO_AVC.equals(type))
                    return codec.getCapabilitiesForType(type);
            }
        }catch(RuntimeException ignored){}
        return null;
    }
    private static boolean supportsProfile(CodecCapabilities caps,int level,boolean high){
        if(caps==null)return false;
        int needed=level==51?CodecProfileLevel.AVCLevel51:level==50?CodecProfileLevel.AVCLevel5:
            level==42?CodecProfileLevel.AVCLevel42:level==40?CodecProfileLevel.AVCLevel4:CodecProfileLevel.AVCLevel32;
        for(CodecProfileLevel option:caps.profileLevels){
            boolean matches=high
                ? option.profile==CodecProfileLevel.AVCProfileHigh || option.profile==CodecProfileLevel.AVCProfileConstrainedHigh
                : option.profile==CodecProfileLevel.AVCProfileBaseline || option.profile==CodecProfileLevel.AVCProfileConstrainedBaseline;
            if(matches && option.level>=needed)return true;
        }
        return false;
    }
    private static boolean supported(CodecCapabilities caps,int w,int h,int level){
        try{
            if(!supportsProfile(caps,level,true) && !supportsProfile(caps,level,false))return false;
            MediaCodecInfo.VideoCapabilities video=caps.getVideoCapabilities();
            return video.areSizeAndRateSupported(w,h,Quality.FPS);
        }catch(RuntimeException e){return false;}
    }
    public VideoCodecInfo[] getSupportedCodecs(){return codecs.clone();}
    public VideoDecoder createDecoder(VideoCodecInfo info){return delegate.createDecoder(info);}
}
