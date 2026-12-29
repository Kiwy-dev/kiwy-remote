#include <winsock2.h>
#include "../host/Exchange.h"
#include <thread>
#include <cstdio>

int main(){
    wchar_t temp[MAX_PATH]{},root[MAX_PATH]{};
    if(!GetTempPathW(MAX_PATH,temp) || !GetTempFileNameW(temp,L"kwe",0,root) ||
       !DeleteFileW(root) || !CreateDirectoryW(root,nullptr))return 1;
    SetEnvironmentVariableW(L"KIWY_EXCHANGE",root);
    tv::http::Server server;
    tv::host_detail::exchangeRoutes(server);
    int port=server.bind_to_any_port("127.0.0.1");
    if(port<=0)return 2;
    std::thread worker([&]{server.listen_after_bind();});
    auto request=[&](std::string route,bool post=false){
        SOCKET s=socket(AF_INET,SOCK_STREAM,IPPROTO_TCP);
        sockaddr_in addr{};addr.sin_family=AF_INET;addr.sin_addr.s_addr=htonl(INADDR_LOOPBACK);addr.sin_port=htons((u_short)port);
        std::string result;
        if(connect(s,(sockaddr*)&addr,sizeof addr)==0){
            std::string req=(post?"POST ":"GET ")+route+" HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n";
            req+=post?"Content-Length: 5\r\n\r\nhello":"\r\n";
            send(s,req.data(),int(req.size()),0);
            char data[4096];
            for(int n;(n=recv(s,data,sizeof data,0))>0;)result.append(data,n);
        }
        closesocket(s);return result;
    };
    auto file=std::string("/api/exchange/file?name=");
    auto path=tv::fs::join(root,L"test.txt");
    auto link=tv::fs::join(root,L"alias.txt");
    bool ok=request(file+"test.txt",true).starts_with("HTTP/1.1 200") &&
        request("/api/exchange").find("test.txt")!=std::string::npos &&
        request(file+"test.txt").ends_with("hello") &&
        request(file+"test.txt",true).starts_with("HTTP/1.1 409");
    for(auto bad:{"..%2Ftest.txt","..%5Ctest.txt","a%3Ab","NUL","%2Ehidden","C%3A%5Ctest.txt"}){
        ok=ok && request(file+bad,true).starts_with("HTTP/1.1 400");
    }
    ok=ok && CreateHardLinkW(link.c_str(),path.c_str(),nullptr) &&
        request(file+"alias.txt").starts_with("HTTP/1.1 404") &&
        request("/api/exchange").find("test.txt")==std::string::npos;
    server.stop();worker.join();
    DeleteFileW(link.c_str());DeleteFileW(path.c_str());RemoveDirectoryW(root);
    std::puts(ok?"Exchange checks passed":"Exchange checks failed");
    return ok?0:3;
}
