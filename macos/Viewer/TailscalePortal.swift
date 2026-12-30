import Foundation

/// A reachability hint for the authenticated local directory, never an access grant.
enum TailscalePortal {
    static let limit=24
    static let parallelism=4
    static let byteLimit=4096

    static func desktop(_ os:String)->Bool {
        ["macos","windows","linux"].contains(os.lowercased())
    }

    // Both origins come from the local service. Never use a pasted link, a remote
    // directory, an IP range, or a URL supplied by a peer for discovery.
    static func address(_ raw:String,local:URL)->URL? {
        guard raw.hasPrefix("https://"),let origin=PrivateAddress.parse(raw),
              let path=URLComponents(string:raw)?.percentEncodedPath,path.isEmpty || path=="/",
              PrivateAddress.parse(local.absoluteString)==local,
              let localName=local.host,let peerName=origin.host,
              peerName != localName,
              peerName.split(separator:".").dropFirst().elementsEqual(localName.split(separator:".").dropFirst())
        else{return nil}
        return origin.appendingPathComponent("equipos")
    }

    static func matches(_ prefix:Data)->Bool {
        let page=String(decoding:prefix.prefix(byteLimit),as:UTF8.self)
        return page.contains("Kiwy Remote</title>") && page.contains("/equipos.js") && page.contains("/equipos.css")
    }

    private final class Guard:NSObject,URLSessionTaskDelegate {
        func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                        newRequest request:URLRequest,completionHandler:@escaping(URLRequest?)->Void) {
            completionHandler(nil)
        }
        func urlSession(_ session:URLSession,didReceive challenge:URLAuthenticationChallenge,
                        completionHandler:@escaping(URLSession.AuthChallengeDisposition,URLCredential?)->Void) {
            let tls=challenge.protectionSpace.authenticationMethod==NSURLAuthenticationMethodServerTrust
            completionHandler(tls ? .performDefaultHandling:.cancelAuthenticationChallenge,nil)
        }
        func urlSession(_ session:URLSession,task:URLSessionTask,didReceive challenge:URLAuthenticationChallenge,
                        completionHandler:@escaping(URLSession.AuthChallengeDisposition,URLCredential?)->Void) {
            urlSession(session,didReceive:challenge,completionHandler:completionHandler)
        }
    }

    private static func available(_ url:URL,session:URLSession) async -> Bool {
        do {
            try Task.checkCancellation()
            var request=URLRequest(url:url)
            request.httpShouldHandleCookies=false
            request.setValue("text/html",forHTTPHeaderField:"Accept")
            let (stream,response)=try await session.bytes(for:request)
            defer {stream.task.cancel()}
            guard let http=response as? HTTPURLResponse,http.statusCode==200,http.url==url,
                  http.mimeType?.lowercased()=="text/html" else{return false}
            var prefix=Data()
            for try await byte in stream.prefix(byteLimit) {
                prefix.append(byte)
                if prefix.count==512 && matches(prefix) {return true}
            }
            return matches(prefix)
        } catch {return false}
    }

    static func check(_ urls:[URL],report:@MainActor (URL,Bool)->Void) async {
        guard !urls.isEmpty,!Task.isCancelled else{return}
        let config=URLSessionConfiguration.ephemeral
        config.urlCache=nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpCookieStorage=nil
        config.httpShouldSetCookies=false
        config.httpCookieAcceptPolicy = .never
        config.urlCredentialStorage=nil
        config.connectionProxyDictionary=[:]
        config.timeoutIntervalForRequest=3
        config.timeoutIntervalForResource=4
        config.waitsForConnectivity=false
        let session=URLSession(configuration:config,delegate:Guard(),delegateQueue:nil)
        defer {session.invalidateAndCancel()}
        await withTaskGroup(of:(URL,Bool).self){ group in
            var remaining=urls.prefix(limit).makeIterator()
            for _ in 0..<parallelism {
                guard let url=remaining.next() else{break}
                group.addTask{(url,await available(url,session:session))}
            }
            while let (url,ok)=await group.next() {
                guard !Task.isCancelled else{group.cancelAll();return}
                await report(url,ok)
                if let next=remaining.next(){group.addTask{(next,await available(next,session:session))}}
            }
        }
    }
}
