using System.Diagnostics;
using System.Net;
using KiwyRemote;

// Runs the production .NET client and Node service with a test-only transport
// that can dial exactly one ephemeral IPv4 loopback endpoint.
internal static class PairingIntegration
{
    const string Origin="https://pair.example.org";

    sealed class Loopback(int port):DelegatingHandler(new HttpClientHandler{
        AllowAutoRedirect=false,UseCookies=false,UseProxy=false
    }){
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request,CancellationToken ct){
            if(request.RequestUri is not {} target || target.GetLeftPart(UriPartial.Authority)!=Origin ||
                !target.AbsolutePath.StartsWith("/v1/",StringComparison.Ordinal))
                throw new InvalidOperationException("Unexpected test server");
            request.RequestUri=new UriBuilder("http","127.0.0.1",port,target.AbsolutePath).Uri;
            return base.SendAsync(request,ct);
        }
    }

    public static async Task Run(){
        const string script="""
            import http from 'node:http';
            import { service } from './pairing/server.mjs';
            const handle=service();
            const server=http.createServer(handle);
            server.listen(0,'127.0.0.1',()=>console.log(server.address().port));
            process.stdin.on('end',()=>{
                handle.dispose();
                server.close();
                server.closeAllConnections();
            });
            process.stdin.resume();
            """;
        if(!File.Exists("pairing/server.mjs"))
            throw new InvalidOperationException("Run the integration check from the repository root.");
        var config=new ProcessStartInfo("node"){
            UseShellExecute=false,RedirectStandardInput=true,RedirectStandardOutput=true,
            ArgumentList={"--input-type=module","-e",script}
        };
        using var server=Process.Start(config) ?? throw new InvalidOperationException("Node is required.");
        using var deadline=new CancellationTokenSource(TimeSpan.FromSeconds(20));
        try{
            if(!int.TryParse(await server.StandardOutput.ReadLineAsync(deadline.Token),out int port) ||
               port is <1 or >65535)throw new InvalidOperationException("Missing loopback port");
            await Exercise(port,true,deadline.Token);
            await Exercise(port,false,deadline.Token);
        }finally{
            server.StandardInput.Close();
            if(!server.WaitForExit(2000))server.Kill(true);
        }
    }

    static async Task Exercise(int port,bool link,CancellationToken ct){
        using var host=new PairingClient(Origin,new Loopback(port));
        using var guest=new PairingClient(Origin,new Loopback(port));
        var invitation=await host.Begin("Equipo de prueba",null,ct) ?? throw new Exception("No invitation");
        if((await host.State(ct)).Status!="waiting")throw new Exception("Unexpected initial state");
        await guest.Begin("Invitado",link?invitation.Link:invitation.Code,ct);
        var a=await host.State(ct);
        var b=await guest.State(ct);
        if(a.Status!="verify" || b.Status!="verify" || a.Check!=b.Check ||
           a.Peer!="Invitado" || b.Platform!="windows" || !a.Control || !b.Control)throw new Exception("Inconsistent pairing state");
        await guest.Approve(ct);
        if((await host.State(ct)).Status!="verify")throw new Exception("Missing second approval");
        await host.Approve(ct);
        if((await guest.State(ct)).Status!="ready" || (await host.State(ct)).Status!="ready")
            throw new Exception("Room didn't reach ready");
        const string sdp="v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n";
        await host.Signal(true,sdp+"a=sendonly\r\n",ct);
        if((await guest.State(ct)).Sdp!=sdp+"a=sendonly\r\n")throw new Exception("Offer not received");
        await guest.Signal(false,sdp+"a=recvonly\r\n",ct);
        if((await host.State(ct)).Sdp!=sdp+"a=recvonly\r\n" || (await guest.State(ct,true)).Sdp.Length!=0)
            throw new Exception("Answer not received");
        await host.Close();
        try{await guest.State(ct);throw new Exception("Room was not closed");}
        catch(HttpRequestException error) when(error.StatusCode==HttpStatusCode.Unauthorized){}
        Console.WriteLine($"Windows pairing + Node on loopback: {(link?"QR payload":"numeric code")} passed.");
    }
}
