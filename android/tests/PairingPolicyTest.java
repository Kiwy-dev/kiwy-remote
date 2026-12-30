package dev.kiwy.remote;

import java.util.Arrays;

final class PairingPolicyTest {
    public static void main(String[] args){
        assert PairingPolicy.autoView(true,true,false,"macos",true,true);
        assert !PairingPolicy.autoView(false,true,false,"macos",true,true);
        assert !PairingPolicy.autoView(true,false,false,"macos",true,true);
        assert !PairingPolicy.autoView(true,true,true,"macos",true,true);
        assert !PairingPolicy.autoView(true,true,false,"android",true,true);
        assert !PairingPolicy.autoView(true,true,false,"windows",true,true);
        assert !PairingPolicy.autoView(true,true,false,"macos",false,true);
        assert !PairingPolicy.autoView(true,true,false,"macos",true,"true");
        assert !PairingPolicy.autoView(true,true,false,"macos",true,null);
        PairingPolicy.FileGate gate=new PairingPolicy.FileGate();
        assert !gate.reply("000001");
        assert !gate.request(false,true,false);
        assert !gate.request(true,false,false);
        assert !gate.request(true,true,true);
        assert !gate.pending() && gate.request(true,true,false);
        assert !gate.request(true,true,false);
        for(String invalid:new String[]{"","12345","1234567890123","12 3456","00000a","12345\n","０１２３４５"}){
            assert !gate.reply(invalid) && gate.pending();
        }
        assert gate.reply("000001") && !gate.pending();
        assert !gate.reply("000001") && !gate.request(true,true,false);
        assert PairingPolicy.FileGate.validPin("012345678901");
        String unknown=PairingPolicy.FileGate.cancellation("");
        for(String reason:new String[]{"pinMissing","pinWrong","pinLocked","update"})
            assert !PairingPolicy.FileGate.cancellation(reason).equals(unknown);
        assert PairingPolicy.FileGate.cancellation("unexpected").equals(unknown);
        System.out.println("Outgoing Quick Mac auto-view and one-time file PIN policy passed");
        long now=1800000000L;
        MediaHealth health=new MediaHealth();
        assert health.audio(10,1d).equals("Audio con señal");
        assert health.audio(11,1d).equals("Silencio");
        assert health.audio(11,1d).equals("Audio interrumpido");
        for(int i=0;i<4;i++)assert !health.stalled(10,10);
        assert !health.stalled(20,10) && !health.stalled(30,10) && health.stalled(40,10);
        assert !health.stalled(60,15);
        String user=(now+1800)+":viewer_2";
        assert PairingPolicy.valid("stun:example.org:3478","","",now);
        assert PairingPolicy.valid("turns:example.org:5349?transport=tcp",user,"test",now);
        assert PairingPolicy.valid("turn:[2001:db8::1]:3478?transport=udp",user,"test",now);
        assert !PairingPolicy.valid("turn:example.org","viewer","test",now);
        assert !PairingPolicy.valid("turn:example.org",user,"",now);
        assert !PairingPolicy.valid("turns:example.org",user,"test",now+1801);
        assert !PairingPolicy.valid("stun:example.org",user,"test",now);
        assert !PairingPolicy.valid("https://example.org",user,"test",now);
        assert !PairingPolicy.valid("turn:example.org/path",user,"test",now);
        String sdp="v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\na=sendonly\r\n";
        assert PairingPolicy.videoOffer(sdp);
        String data="m=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n";
        assert PairingPolicy.videoOffer(sdp+data);
        assert !PairingPolicy.videoOffer(sdp+data+data);
        PairingPolicy.Permission permission=new PairingPolicy.Permission();
        for(int flags=0;flags<64;flags++){
            permission.advertised=(flags&1)!=0;
            permission.connected=(flags&2)!=0;
            permission.granted=(flags&4)!=0;
            permission.declined=(flags&8)!=0;
            boolean rendered=(flags&16)!=0,opened=(flags&32)!=0;
            assert permission.allowed(rendered,opened)==(flags==55);
        }
        assert !PairingPolicy.videoOffer(sdp+sdp);
        assert !PairingPolicy.videoOffer(sdp+"m=audio 9\r\n");
        assert !PairingPolicy.videoOffer(sdp+"m=application 9\r\n");
        String invite="https://example.org:7443/#kiwy=0123456789abcdef0123456789abcdef";
        assert Address.pairingQR(invite).equals(invite);
        assert Address.draft(invite).isEmpty();
        assert Address.draft("desktop.example.ts.net").equals("desktop.example.ts.net");
        for(String bad:new String[]{invite+"a",invite.replace("https","http"),invite.replace("example","x@example"),
                    invite.replace("7443","65536"),invite.replace("/#","/secret#"),invite.replace("/#","/?q=test#")}){
            try{Address.pairingQR(bad);throw new AssertionError();}catch(IllegalArgumentException expected){}
        }
        try{Address.fromQR(invite);throw new AssertionError();}catch(IllegalArgumentException expected){}
        assert Arrays.equals(RemoteKey.chord("KeyC",2),new int[]{29,46});
        assert Arrays.equals(RemoteKey.chord("F12",7),new int[]{42,29,56,88});
        assert RemoteKey.scan("ArrowUp")==0xe048 && RemoteKey.scan("ArrowDown")==0xe050;
        System.out.println("Native pairing QR, ICE expiry, single video and RDP key mapping passed");
    }
}
