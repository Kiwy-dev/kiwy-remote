import AppKit
import MetalKit
import WebRTC

@main enum PairMediaChecks {
    @MainActor static func main() async throws {
        precondition(PairVideo.automatic.macFPS==24 && PairVideo("720@30")?.macFPS==30)
        for lines in PairVideo.resolutions {
            for rate in PairVideo.rates {
                let profile=PairVideo("\(lines)@\(rate)")!
                let wide=profile.fit(2560,1440),tall=profile.fit(1440,2560)
                precondition(wide.width==tall.height && tall.width==wide.height)
                precondition(wide.height==(lines==0 ? 1080:lines) && profile.fit(640,360).width==640)
            }
        }
        for bad in ["720@121","1080@0120","720@144","-1@15","720@024","1@2@3","1081@0","480.0@0","0@","@30"] {precondition(PairVideo(bad)==nil)}
        let cases = try String(contentsOfFile:"../tests/direct/video-profiles.txt",encoding:.utf8)
        for line in cases.split(separator:"\n") where !line.hasPrefix("#") {
            let fields=line.split(separator:" ").map(String.init)
            let host=PairVideo.peerLimit(Int(fields[2]),extended:fields[1]=="1")
            let limit=min(host,PairVideo.displayLimit(Double(fields[0])!))
            let requested=PairVideo(fields[3])!
            precondition(requested.limited(to:limit).wire==fields[4] && requested.wire==fields[3],String(line))
        }
        precondition(PairVideo.displayLimit(.nan)==60 && PairVideo.displayLimit(.infinity)==60)
        precondition(PairVideo.peerLimit(nil,extended:true)==60)
        print("PASS · contrato común de video con Android hasta 120 fps y compatibilidad a 60 fps")
        let sample = PairVideo.summary(fps:24,rtt:0.053,jitter:0.006,dropped:3)
        precondition(sample=="24 fps · Ida y vuelta 53 ms · Variación 6 ms · Descartados 3")
        precondition(PairVideo.summary(fps:nil,rtt:-1,jitter:NSNumber(value:Double.nan),dropped:nil)==nil)
        precondition(PairVideo.summary(fps:0,rtt:nil,jitter:nil,dropped:0)=="0 fps · Descartados 0")
        print("PASS · límites de captura y métricas parciales de recepción de video")
        let local="a=candidate:1 1 udp 1 192.0.2.1 61245 typ host\r\n"
        let mapped="a=candidate:2 1 UDP 1 198.51.100.1 61246 typ srflx raddr 192.0.2.1 rport 61245\r\n"
        let relay="a=candidate:3 1 udp 1 192.0.2.3 61247 typ relay\r\n"
        precondition(!KiwyICE.usableSnapshot(mapped,elapsed:.milliseconds(499)))
        precondition(KiwyICE.usableSnapshot(local+mapped,elapsed:.milliseconds(500)))
        precondition(!KiwyICE.usableSnapshot(local,elapsed:.seconds(4)))
        precondition(KiwyICE.usableSnapshot(local,elapsed:.seconds(5)))
        for invalid in ["",local+relay,mapped+relay,local.replacingOccurrences(of:"udp",with:"tcp"),
                        local.replacingOccurrences(of:"61245",with:"0"),"a=candidate:1"] {
            precondition(!KiwyICE.usableSnapshot(invalid,elapsed:.seconds(12)))
        }
        print("PASS · ICE con STUN parcial, solo red local y descarte de rutas inválidas")
        precondition(!Controls.forwardsPointer(1,touchOnly:true))
        for type:UInt8 in 1...4 {
            precondition(Controls.forwardsPointer(type,touchOnly:false))
            if type != 1 {precondition(Controls.forwardsPointer(type,touchOnly:true))}
        }
        print("PASS · Android conserva pulsar, soltar y desplazar sin enviar movimientos intermedios")
        let area=CGRect(x:0,y:34,width:640,height:320)
        let phone=PairRemoteSurface.fit(CGSize(width:1080,height:2160),inside:area)
        precondition(phone==CGRect(x:240,y:34,width:160,height:320))
        let desktop=PairRemoteSurface.fit(CGSize(width:2400,height:900),inside:area)
        precondition(desktop==CGRect(x:0,y:74,width:640,height:240))
        precondition(!phone.contains(CGPoint(x:64,y:77)))
        for server in ["stun:example.test:3478","turn:example.test:3478?transport=udp","turns:relay.example.test:443?transport=tcp","stun:[2001:db8::1]:3478"] {
            let auth=server.hasPrefix("turn")
            let settings=KiwyICE(url:server,username:auth ? "example":nil,credential:auth ? "example":nil)
            precondition((try? settings.validated()) != nil)
        }
        for invalid in ["https://example.test","stun:host:0","turns:bad:65536","stun://example.test","stun:a..b","stun:foo@bar","stun:example.test?transport=tcp","turn:example.test","stun:example.test/"] {
            precondition((try? KiwyICE(url:invalid,username:nil,credential:nil).validated()) == nil)
        }
        let video="v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\n"
        try KiwyPairMedia.validate(video)
        for invalid in ["",video+video,video+"m=audio 9 UDP/TLS/RTP/SAVPF 111\r\n",video+"m=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n"] {
            precondition((try? KiwyPairMedia.validate(invalid)) == nil)
        }
        print("PASS · validación ICE y asistencia exclusivamente de video")
        let host=KiwyPairMedia()
        let client=KiwyPairMedia()
        defer {host.stop();client.stop()}
        // Two peers in the same process. No signaling service or STUN/TURN.
        let offer=try await host.offer(ice:[])
        precondition(offer.contains("a=sendonly") && offer.contains("a=candidate:"))
        let answer=try await client.answer(sdp:offer,ice:[])
        precondition(answer.contains("a=recvonly") && answer.contains("a=candidate:"))
        try await host.finish(sdp:answer)
        precondition(host.sharedTarget == .display(77))
        try await host.switchTarget(.window(54))
        precondition(host.sharedTarget == .window(54) && !host.controlPaused)
        try await host.switchTarget(.display(77))
        for _ in 0..<30 {
            if !client.view.subviews.isEmpty {break}
            try await Task.sleep(nanoseconds:100_000_000)
        }
        precondition(client.view.subviews.count==1)
        let renderer=client.view.subviews[0].subviews.compactMap { $0 as? RTCMTLNSVideoView }.first
        if let metal=renderer?.subviews.compactMap({ $0 as? MTKView }).first {
            precondition(metal.preferredFramesPerSecond==60)
            client.renderLimit=120
            precondition(metal.preferredFramesPerSecond==120)
            client.renderLimit=60
            precondition(metal.preferredFramesPerSecond==60)
            print("PASS · ajuste del objetivo de dibujo en el visor Metal de WebRTC")
        } else {
            print("SKIP · visor Metal no disponible en este entorno")
        }
        if ProcessInfo.processInfo.environment["KIWY_VIDEO_PROBE"]=="1" {
            // Local throughput diagnostic, never an assertion about display hardware.
            KiwyShareSource.probe120=true
            try await Task.sleep(nanoseconds:2_000_000_000)
            for _ in 0..<8 {
                try await Task.sleep(nanoseconds:1_000_000_000)
                print("WebRTC 320×180 · "+(await client.viewerMetrics() ?? "sin datos"))
            }
            KiwyShareSource.probe120=false
        }
        _=await client.viewerMetrics()
        client.stop()
        let endedMetrics=await client.viewerMetrics()
        precondition(endedMetrics==nil)
        precondition(client.view.subviews.isEmpty)
        host.stop()
        precondition(host.sharedTarget==nil)
        do {_=try await host.offer(ice:[],control:true,target:.window(54));preconditionFailure("Control sobre una ventana")}
        catch is AlertMessage {}
        do {try await host.finish(sdp:answer);preconditionFailure("Unexpected late answer")}
        catch is CancellationError {}
        print("PASS · oferta y respuesta WebRTC locales y cancelación")
        var input=InputEnvelope()
        precondition(input.decode(Data([5,2,0,6,65]),binary:true)==nil)
        precondition(input.decode(Data(#"{"type":"clipboard","text":"demo"}"#.utf8),binary:false)==nil)
        precondition(input.decode(Data(#"{"type":"release"}"#.utf8),binary:false) == .release)
        let click=Data([2,0,0,180,13,33,7,0,0,0,0])
        precondition(input.decode(click,binary:true) == .pointer(click))
        let ctrl=Data([5,2,0,4])+Data("KeyC".utf8)
        precondition(input.decode(ctrl,binary:true) == .keys(ctrl))
        let message=Data(#"{"type":"text","text":"¡Hola!"}"#.utf8)
        guard case .keys = input.decode(message,binary:false) else{preconditionFailure("Expected text")}
        var hostOn=false,clientOn=false,releaseCount=0
        var grants=0
        var events=[Data]()
        KiwyPairInput.make={ display in
            precondition(display==77)
            return KiwyPairInput(receive:{events.append($0)},release:{releaseCount+=1})
        }
        host.controlChanged={hostOn=$0;if $0 {grants+=1}}
        client.controlChanged={clientOn=$0;if $0 {grants+=1}}
        KiwyShareSource.whenChoosing={host.revokeControl()}
        let withdrawn=try await host.offer(ice:[],control:true)
        KiwyShareSource.whenChoosing=nil
        precondition(!withdrawn.contains("m=application") && grants==0)
        host.stop()

        let early=try await host.offer(ice:[],control:true)
        precondition(early.contains("m=application"))
        host.revokeControl()
        let late=try await client.answer(sdp:early,ice:[])
        try await host.finish(sdp:late)
        try await Task.sleep(nanoseconds:1_500_000_000)
        precondition(grants==0 && releaseCount==0 && events.isEmpty)
        precondition(client.view.subviews.count==1)
        host.stop();client.stop()
        print("PASS · retirada durante selección y antes de ICE sin reactivar control")
        let interactive=try await host.offer(ice:[],control:true)
        precondition(interactive.contains("m=application"))
        precondition((try? KiwyPairMedia.validate(interactive))==nil)
        let allowed=try await client.answer(sdp:interactive,ice:[])
        try await host.finish(sdp:allowed)
        for _ in 0..<80 {
            if hostOn && clientOn {break}
            try await Task.sleep(nanoseconds:100_000_000)
        }
        guard hostOn && clientOn else{print("FAILED grant, host:",hostOn,"client:",clientOn);exit(2)}
        precondition(events.isEmpty)
        guard let surface=client.view.subviews.first as? PairRemoteSurface,
              let controls=surface.subviews.compactMap({$0 as? Controls}).first else{preconditionFailure("Missing receiver")}
        for _ in 0..<50 {
            if controls.inputReady {break}
            try await Task.sleep(nanoseconds:100_000_000)
        }
        guard controls.inputReady,let channel=controls.input else{print("FAILED synthetic image");exit(3)}
        controls.sendText("ñ")
        controls.sendKey(DesktopKey("KeyC",46),down:true,bits:2,repeating:false)
        channel.sendData(RTCDataBuffer(data:click,isBinary:true))
        channel.sendData(RTCDataBuffer(data:Data(#"{"type":"clipboard","text":"demo"}"#.utf8),isBinary:false))
        channel.sendData(RTCDataBuffer(data:Data(#"{"type":"release"}"#.utf8),isBinary:false))
        for _ in 0..<40 {
            if releaseCount>0 {break}
            try await Task.sleep(nanoseconds:50_000_000)
        }
        precondition(grants==2 && events.count==3 && events[1]==ctrl && events[2]==click && releaseCount==1)
        surface.updatePicture(now:ProcessInfo.processInfo.systemUptime+10)
        precondition(!controls.inputReady && controls.input==nil)
        controls.sendText("stale")
        surface.updatePicture()
        precondition(controls.inputReady && controls.input != nil)
        for _ in 0..<40 {
            if releaseCount>1 {break}
            try await Task.sleep(nanoseconds:50_000_000)
        }
        precondition(releaseCount==2 && events.count==3)
        let first=host.pauseForLocalPanel()
        let second=host.pauseForLocalPanel()
        precondition(host.controlPaused && !hostOn && releaseCount==3)
        first();first()
        precondition(host.controlPaused && !hostOn)
        controls.sendText("panel")
        try await Task.sleep(nanoseconds:150_000_000)
        second()
        precondition(hostOn && !host.controlPaused && events.count==3)
        try await host.switchTarget(.window(54))
        precondition(host.sharedTarget == .window(54) && !hostOn && host.controlPaused && releaseCount==4)
        controls.sendText("ventana")
        channel.sendData(RTCDataBuffer(data:click,isBinary:true))
        try await Task.sleep(nanoseconds:150_000_000)
        let nested=host.pauseForLocalPanel()
        try await host.switchTarget(.display(77))
        precondition(host.sharedTarget == .display(77) && !hostOn && host.controlPaused)
        nested()
        precondition(hostOn && !host.controlPaused && events.count==3)
        controls.sendText("de vuelta")
        for _ in 0..<40 {
            if events.count>3 {break}
            try await Task.sleep(nanoseconds:50_000_000)
        }
        precondition(events.count==4)
        print("PASS · pausa anidada, ventana sin control y regreso a la pantalla autorizada")
        let lateResume=host.pauseForLocalPanel()
        KiwyShareSource.whenSwitching={host.revokeControl()}
        try await host.switchTarget(.window(54))
        KiwyShareSource.whenSwitching=nil
        try await host.switchTarget(.display(77))
        lateResume()
        host.revokeControl()
        for _ in 0..<40 {
            if !clientOn {break}
            try await Task.sleep(nanoseconds:100_000_000)
        }
        precondition(!hostOn && !clientOn && !host.controlPaused && !controls.inputReady && releaseCount==5)
        precondition(client.view.subviews.count==1)
        host.revokeControl()
        controls.sendText("late")
        precondition(events.count==4 && controls.input==nil && releaseCount==5)
        print("PASS · canal de asistencia, validación de entrada, revocación sin perder video")
        host.stop();client.stop()
        let newOffer=try await host.offer(ice:[],control:true,target:.display(77))
        let newAnswer=try await client.answer(sdp:newOffer,ice:[])
        try await host.finish(sdp:newAnswer)
        for _ in 0..<80 {
            if hostOn && clientOn {break}
            try await Task.sleep(nanoseconds:100_000_000)
        }
        precondition(hostOn && clientOn)
        try await host.switchTarget(.display(78))
        precondition(!hostOn && !host.controlPaused && host.sharedTarget == .display(78))
        try await host.switchTarget(.display(77))
        precondition(!hostOn && !host.controlPaused)
        do {try await host.switchTarget(.window(999));preconditionFailure("Ventana inexistente")}
        catch is AlertMessage {}
        precondition(host.sharedTarget==nil && !hostOn)
        print("PASS · otro monitor retira el permiso y un destino inválido detiene la captura")
    }
}
